local uv = vim.loop
local log = require('chat.log')

local M = {}

--------------------------------------------------
-- Request correlation
--------------------------------------------------

-- Per-client request binding, keyed by the client handle.
-- Weak keys so entries vanish when a connection handle is GC'd.
local pending_requests = setmetatable({}, { __mode = 'k' })

--- Bind the request being dispatched to a client handle, so response
--- senders can log "METHOD /path -> status" for diagnostics.
--- Called by routes.handle_request before dispatching to a handler.
--- @param client table uv tcp handle
--- @param method string HTTP method
--- @param path string request path
function M.bind_request(client, method, path)
  pending_requests[client] = { method = method, path = path }
end

--- Log a completed response: "[http] METHOD /path -> 200 (123 bytes)"
local function log_completion(client, status, size)
  local req = pending_requests[client]
  if not req then
    return
  end
  pending_requests[client] = nil
  log.debug(string.format('[http] %s %s -> %d (%d bytes)', req.method, req.path, status, size))
end

--- HTTP status text mapping
local status_texts = {
  [200] = 'OK',
  [204] = 'No Content',
  [400] = 'Bad Request',
  [401] = 'Unauthorized',
  [403] = 'Forbidden',
  [404] = 'Not Found',
  [409] = 'Conflict',
  [413] = 'Payload Too Large',
  [415] = 'Unsupported Media Type',
  [500] = 'Internal Server Error',
  [503] = 'Service Unavailable',
}

--- Get status text for a given status code
--- @param status number HTTP status code
--- @return string status text
local function status_text(status)
  return status_texts[status] or 'Unknown'
end

--- Parse HTTP headers from raw string
function M.parse_headers(raw)
  local headers = {}
  for line in raw:gmatch('([^\r\n]+)') do
    local k, v = line:match('^([^:]+):%s*(.+)$')
    if k then
      headers[k:lower()] = v
    end
  end
  return headers
end

--- URL decode helper
function M.url_decode(str)
  return str:gsub('%%(%x%x)', function(h)
    return string.char(tonumber(h, 16))
  end)
end

--- Safely close a uv handle, checking is_closing first
local function safe_close(client)
  if client and not client:is_closing() then
    client:close()
  end
end

--- Write data then close client after write completes
--- If write fails (e.g. client already closing), close immediately
--- Always sends Connection: close to prevent client keep-alive on closed socket
local function write_and_close(client, resp)
  if not client or client:is_closing() then
    return
  end
  local ok = pcall(client.write, client, resp, function()
    safe_close(client)
  end)
  if not ok then
    safe_close(client)
  end
end

--- Write data without closing the connection (streaming responses).
--- @param client table uv tcp handle
--- @param resp string raw bytes
--- @return boolean ok
local function write_only(client, resp)
  if not client or client:is_closing() then
    return false
  end
  local ok = pcall(client.write, client, resp)
  if not ok then
    safe_close(client)
    return false
  end
  return true
end

--- Send raw response with given content type
--- @param client table uv tcp handle
--- @param status number HTTP status code
--- @param content_type string Content-Type header value
--- @param data string response body
--- @param headers table|nil Extra headers as `{ name, value }` pairs, in the
---   order they should be written (e.g. `{ { 'ETag', '"1-2"' } }`)
function M.send_raw(client, status, content_type, data, headers)
  if M.is_streaming(client) then
    log.debug('[http] send_raw skipped: response is already a stream')
    return
  end
  local extra = ''
  if type(headers) == 'table' then
    for _, header in ipairs(headers) do
      extra = extra .. string.format('%s: %s\r\n', header[1], header[2])
    end
  end
  local resp = string.format(
    'HTTP/1.1 %d %s\r\nContent-Type: %s\r\nContent-Length: %d\r\n%sConnection: close\r\n\r\n%s',
    status,
    status_text(status),
    content_type,
    #data,
    extra,
    data
  )
  log_completion(client, status, #data)
  write_and_close(client, resp)
end

--- Send JSON response
--- @param client table uv tcp handle
--- @param status number HTTP status code
--- @param data table|string response data (table will be JSON-encoded)
function M.send_json(client, status, data)
  if M.is_streaming(client) then
    log.debug('[http] send_json skipped: response is already a stream')
    return
  end
  local json_data = vim.json.encode(data)
  local resp = string.format(
    'HTTP/1.1 %d %s\r\nContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s',
    status,
    status_text(status),
    #json_data,
    json_data
  )
  log_completion(client, status, #json_data)
  write_and_close(client, resp)
end

--- Send error response
--- @param client table uv tcp handle
--- @param status number HTTP status code
--- @param message string error message
function M.send_error(client, status, message)
  if M.is_streaming(client) then
    log.debug('[http] send_error skipped: response is already a stream')
    return
  end
  local body = vim.json.encode({ error = message })
  local resp = string.format(
    'HTTP/1.1 %d %s\r\nContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s',
    status,
    status_text(status),
    #body,
    body
  )
  log_completion(client, status, #body)
  write_and_close(client, resp)
end

--- Send simple response (no body)
--- @param client table uv tcp handle
--- @param status number HTTP status code
--- @param message string|nil status text (optional, defaults to standard text)
function M.send_response(client, status, message)
  if M.is_streaming(client) then
    log.debug('[http] send_response skipped: response is already a stream')
    return
  end
  local resp = string.format(
    'HTTP/1.1 %d %s\r\nContent-Length: 0\r\nConnection: close\r\n\r\n',
    status,
    message or status_text(status)
  )
  log_completion(client, status, 0)
  write_and_close(client, resp)
end

--------------------------------------------------
-- Streaming (chunked) responses
--------------------------------------------------

-- Clients whose response already switched to a chunked body, keyed weakly by
-- handle. Once a stream started, the status line and the framing are fixed:
-- writing a normal `send_json` afterwards would append JSON bytes outside any
-- chunk and corrupt the stream the client is parsing. Every regular sender
-- therefore refuses to write to these handles.
local streaming_clients = setmetatable({}, { __mode = 'k' })

--- Whether a response for this client is already an open chunked stream.
--- @param client table uv tcp handle
--- @return boolean
function M.is_streaming(client)
  return streaming_clients[client] == true
end

--- Start a streaming response: send the headers only and keep the connection
--- open. The body is written later, one HTTP/1.1 chunk at a time, by the
--- caller (see `chat.http.sse`).
---
--- `Transfer-Encoding: chunked` replaces `Content-Length`, because the total
--- size of a live event stream is unknown up front. `Cache-Control: no-cache`
--- and `X-Accel-Buffering: no` keep intermediaries from buffering the stream.
--- @param client table uv tcp handle
--- @param content_type string|nil Content-Type (default: text/event-stream)
--- @return boolean ok True when the headers were written
function M.start_stream(client, content_type)
  local resp = string.format(
    'HTTP/1.1 200 OK\r\n'
      .. 'Content-Type: %s\r\n'
      .. 'Cache-Control: no-cache\r\n'
      .. 'Connection: keep-alive\r\n'
      .. 'Transfer-Encoding: chunked\r\n'
      .. 'X-Accel-Buffering: no\r\n'
      .. '\r\n',
    content_type or 'text/event-stream; charset=utf-8'
  )
  streaming_clients[client] = true
  log_completion(client, 200, 0)
  return write_only(client, resp)
end

--- Terminate a chunked response body and close the connection.
--- Used when a streaming handler fails after the headers were already sent: a
--- JSON error can no longer be returned, but a clean EOF still tells the
--- client the stream is over.
--- @param client table uv tcp handle
function M.end_stream(client)
  streaming_clients[client] = nil
  if not client or client:is_closing() then
    return
  end
  write_and_close(client, '0\r\n\r\n')
end

return M

