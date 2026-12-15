-- lua/chat/http/sse.lua
-- Server-Sent Events for chat.nvim's own HTTP server.
--
-- This is *not* the provider stream. It publishes chat.nvim's own state: the
-- assistant output of every session that is currently generating, i.e. the
-- text sitting in the progress buffers (and in a pending auto-continuation
-- fragment) that has not been finalized in the session history yet. A remote
-- client (Nova) subscribes once and mirrors live replies instead of polling
-- `GET /sessions`.
--
-- Wire format (the body is HTTP/1.1 chunked, the connection stays open):
--
--   retry: 3000\n\n                      advertised reconnect delay
--   event: snapshot {"sessions":[{...}]} full partial state on subscribe
--                   carries the accumulated tool calls of a running tool
--                   round, so a client that connects mid round gets the
--                   arguments already streamed (see M.describe)
--   event: delta    {"session":..,"content":"..."}
--                   {"session":..,"reasoning_content":"..."}
--                   append the fragment to the client-side buffer
--   event: tool_call {"session":..,"index":N,"name":..,
--                     "arguments_delta":"..."}
--   event: partial  {"session":..,"finish_reason":"length",...}
--                   the fragment ended because of max_tokens, a continuation
--                   request resumes it; deltas keep accumulating, clients
--                   that replace state on every event use `content_length`
--   event: done     {"session":..,"complete":true|false,...}
--                   the unfinished message ended: persisted (complete=true)
--                   or aborted (complete=false); clear the local buffer
--   : keep-alive\n\n                     SSE comment; a write is the only
--                   way to notice a subscriber that vanished while idle
--                   (the HTTP layer stops reading handled requests)

local M = {}

local uv = vim.uv or vim.loop
local log = require('chat.log')

--- Reconnect delay advertised to SSE clients (milliseconds)
M.RETRY_MS = 3000
--- Default keep-alive comment interval (milliseconds)
M.KEEPALIVE_MS = 15000
--- Default hard cap on concurrent subscribers (fd safety)
M.MAX_SUBSCRIBERS = 32

local subscribers = {} ---@type table<integer, table>
local next_id = 0

--- `http.sse` configuration, tolerant of a partially initialised config.
local function sse_config()
  local ok, config = pcall(require, 'chat.config')
  if not ok or not config.config then
    return {}
  end
  local http = config.config.http
  return (http and http.sse) or {}
end

--- Wrap a payload in HTTP/1.1 chunked framing.
--- @param data string raw bytes
--- @return string chunk
local function chunk(data)
  return string.format('%x\r\n%s\r\n', #data, data)
end

--- Exposed for tests: chunk framing is the one part clients depend on.
M._chunk = chunk

local remove ---@type function forward declaration, used by write_chunk

--- Stop and close a subscriber's keep-alive timer.
local function stop_timer(sub)
  if sub.timer and not sub.timer:is_closing() then
    sub.timer:stop()
    sub.timer:close()
  end
  sub.timer = nil
end

--- Queue one framed chunk. Returns false when the socket is already gone.
local function write_chunk(sub, text)
  local client = sub.client
  if not client or client:is_closing() then
    return false
  end
  local ok = pcall(client.write, client, chunk(text), function(err)
    if err then
      remove(sub.id, 'write failed: ' .. tostring(err), false)
    end
  end)
  if not ok then
    remove(sub.id, 'write raised', false)
    return false
  end
  return true
end

--- Remove a subscriber. `graceful` terminates the chunked body first, so a
--- well-behaved client sees a clean EOF instead of a truncated stream.
remove = function(id, reason, graceful)
  local sub = subscribers[id]
  if not sub then
    return
  end
  subscribers[id] = nil
  stop_timer(sub)

  local client = sub.client
  if reason then
    log.debug(string.format('[sse] subscriber %d removed (%s)', id, reason))
  end
  if not client or client:is_closing() then
    return
  end
  if graceful then
    local ok = pcall(client.write, client, '0\r\n\r\n', function()
      if not client:is_closing() then
        client:close()
      end
    end)
    if not ok then
      client:close()
    end
  else
    client:close()
  end
end

--- Format one named SSE frame. Table payloads are JSON encoded; JSON escapes
--- newlines, so a payload never breaks the single `data:` line.
--- @param event string event name
--- @param data table|string payload
--- @return string frame
function M.format_event(event, data)
  local payload
  if type(data) == 'string' then
    payload = data
  else
    local ok, encoded = pcall(vim.json.encode, data or {})
    if not ok then
      -- Invalid UTF-8 in streamed text would otherwise abort the whole
      -- event; the client still needs to know that something happened.
      payload = vim.json.encode({
        error = 'failed to encode payload',
      })
    else
      payload = encoded
    end
  end
  return string.format('event: %s\ndata: %s\n\n', event, payload)
end

--- True when at least one client is subscribed. Callers skip all work
--- (including payload construction) when no one is listening.
--- @return boolean
function M.has_subscribers()
  return next(subscribers) ~= nil
end

--- Number of live subscribers.
--- @return integer
function M.subscriber_count()
  local count = 0
  for _ in pairs(subscribers) do
    count = count + 1
  end
  return count
end

--- Whether one more subscriber fits. Checked *before* the response headers
--- are sent, so a rejection can still be a normal JSON 503.
--- @return boolean ok
--- @return string|nil err
function M.can_subscribe()
  local cfg = sse_config()

  if cfg.enable == false then
    return false, 'SSE streaming is disabled (http.sse.enable = false)'
  end

  local max = tonumber(cfg.max_subscribers) or M.MAX_SUBSCRIBERS
  local count = M.subscriber_count()
  if count >= max then
    return false, string.format('too many SSE subscribers (%d/%d)', count, max)
  end

  return true
end

--- Describe the in-flight assistant output of one session.
---
--- Content is the *whole* partial text: the pending fragment of an
--- auto-continuation chain plus the buffer of the request currently running,
--- so a client can replace its local copy with the snapshot verbatim.
---
--- `tool_calls` is the accumulated state of a tool round in progress. The
--- `tool_call` events are incremental by nature, so a client that subscribes
--- in the middle of a round cannot rebuild the `arguments` already streamed;
--- this is where it gets them. Entries keep the provider's own `index`
--- (OpenAI starts at 0, Anthropic at 1), so they line up with the deltas that
--- follow. `arguments` is a raw JSON fragment and may still be incomplete --
--- exactly like the deltas it was assembled from. Empty when no tool round is
--- running.
--- @param session_id string
--- @return table|nil
function M.describe(session_id)
  local progress = require('chat.sessions.progress')
  local storage = require('chat.sessions.storage')
  local continue = require('chat.sessions.continue')
  local sess_tools = require('chat.sessions.tools')

  local data = storage.sessions[session_id]
  if not data then
    return nil
  end

  local pending = continue.get_pending(session_id)
  local content = (pending and pending.content or '')
    .. (progress.get_progress_message(session_id) or '')
  local reasoning_content = (pending and pending.reasoning_content or '')
    .. (progress.get_progress_reasoning_content(session_id) or '')

  -- Only a live job has accumulated tool-call fragments.
  local jobid = progress.get_session_jobid(session_id)
  local tool_calls = {}
  if jobid then
    local ok, entries = pcall(sess_tools.get_job_tool_calls, jobid)
    if ok and type(entries) == 'table' then
      tool_calls = entries
    end
  end

  return {
    session = session_id,
    provider = data.provider,
    model = data.model,
    reasoning_effort = data.reasoning_effort,
    cwd = data.cwd,
    content = content,
    reasoning_content = reasoning_content,
    tool_calls = tool_calls,
    in_progress = progress.is_in_progress(session_id),
  }
end

--- Full partial state of every generating session.
--- @param session string|nil single-session filter
--- @return table[] entries sorted by session id
function M.snapshot(session)
  local sessions = require('chat.sessions')

  local entries = {}
  for id in pairs(sessions.get()) do
    if session == nil or session == id then
      local entry = M.describe(id)
      -- A session with a pending continuation fragment is interesting even
      -- between two requests: `is_in_progress` is false for that instant,
      -- but the reply is still unfinished.
      if
        entry
        and (
          entry.in_progress
          or entry.content ~= ''
          or entry.reasoning_content ~= ''
          or (entry.tool_calls and #entry.tool_calls > 0)
        )
      then
        table.insert(entries, entry)
      end
    end
  end
  table.sort(entries, function(a, b)
    return a.session < b.session
  end)
  return entries
end

--- Register a client. The caller must have sent the response headers first
--- (see `chat.http.response.start_stream`).
--- @param client table uv tcp handle
--- @param opts? { session?: string } single-session filter
--- @return table|nil sub
--- @return string|nil err
function M.subscribe(client, opts)
  opts = opts or {}

  local ok, err = M.can_subscribe()
  if not ok then
    return nil, err
  end

  next_id = next_id + 1
  local sub = {
    id = next_id,
    client = client,
    session = opts.session,
  }
  subscribers[sub.id] = sub

  local cfg = sse_config()
  local keepalive = tonumber(cfg.keepalive)
  if keepalive == nil then
    keepalive = M.KEEPALIVE_MS
  end
  if keepalive > 0 then
    local timer = uv.new_timer()
    if timer then
      sub.timer = timer
      timer:start(keepalive, keepalive, function()
        if not write_chunk(sub, ': keep-alive\n\n') then
          remove(sub.id, 'keep-alive write failed', false)
        end
      end)
    end
  end

  return sub
end

--- Close a subscriber gracefully (chunked body terminated, then the socket).
--- @param sub table
function M.close(sub)
  if sub then
    remove(sub.id, nil, true)
  end
end

--- Send the reconnect delay and the initial snapshot to a new subscriber.
--- A client that subscribes mid-generation renders the full partial text
--- immediately instead of waiting for the next delta.
--- @param sub table
function M.hello(sub)
  if not sub then
    return
  end
  write_chunk(sub, 'retry: ' .. tostring(M.RETRY_MS) .. '\n\n')
  write_chunk(sub, M.format_event('snapshot', {
    sessions = M.snapshot(sub.session),
  }))
end

--- Close every subscriber (server stop). Graceful, so clients reconnect.
function M.shutdown()
  local ids = {}
  for id in pairs(subscribers) do
    table.insert(ids, id)
  end
  for _, id in ipairs(ids) do
    remove(id, 'server stopping', true)
  end
end

--- Broadcast one event to every matching subscriber.
--- @param event string event name
--- @param data table payload (JSON encoded)
--- @param session string|nil owning session; session-scoped subscribers
---   ignore events of other sessions
function M.broadcast(event, data, session)
  if next(subscribers) == nil then
    return
  end

  -- Provider callbacks may run in the libuv fast context, where writing to a
  -- handle and some vim API calls are not allowed. Deferring keeps FIFO
  -- order (vim.schedule drains in the same order events were queued).
  if vim.in_fast_event() then
    vim.schedule(function()
      M.broadcast(event, data, session)
    end)
    return
  end

  local frame = M.format_event(event, data)
  local dead = nil
  for id, sub in pairs(subscribers) do
    local matches = sub.session == nil
      or (session ~= nil and sub.session == session)
    if matches and not write_chunk(sub, frame) then
      dead = dead or {}
      dead[id] = true
    end
  end
  for id in pairs(dead or {}) do
    remove(id, 'socket closed', false)
  end
end

--- Publish one text chunk of the unfinished assistant message.
--- @param session_id string
--- @param field 'content'|'reasoning_content' message field it belongs to
--- @param text string delta chunk
function M.publish_delta(session_id, field, text)
  if not session_id or type(text) ~= 'string' or text == '' then
    return
  end
  if not M.has_subscribers() then
    return
  end
  local data = { session = session_id }
  data[field] = text
  M.broadcast('delta', data, session_id)
end

--- Publish one tool-call delta of a tool round in progress.
--- @param session_id string
--- @param detail table { index, name?, arguments_delta? }
function M.publish_tool_call(session_id, detail)
  if not session_id or not detail or not M.has_subscribers() then
    return
  end
  local data = {
    session = session_id,
    index = detail.index,
  }
  if detail.name then
    data.name = detail.name
  end
  if detail.arguments_delta then
    data.arguments_delta = detail.arguments_delta
  end
  M.broadcast('tool_call', data, session_id)
end

local function publish(event, data)
  if not data or not data.session or not M.has_subscribers() then
    return
  end
  M.broadcast(event, data, data.session)
end

--- Publish "this fragment ended because of max_tokens; a continuation
--- request resumes it", so the client keeps its buffer.
--- @param data table
function M.publish_partial(data)
  publish('partial', data)
end

--- Publish "the unfinished message ended".
--- @param data table { session, complete, aborted?, tool_calls?, ... }
function M.publish_done(data)
  publish('done', data)
end

return M

