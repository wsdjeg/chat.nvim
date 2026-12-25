--- Unified curl wrapper: availability check, command building, error mapping
-- Replaces 3 duplicate `is_curl_available()` in tools and centralizes error tables
local M = {}

local available = nil

--- Curl exit code -> human readable message
M.ERRORS = {
  [6] = "Couldn't resolve host. Check your network connection.",
  [7] = 'Failed to connect to host. Check if the server is reachable.',
  [22] = 'HTTP request failed with error response (>= 400).',
  [28] = 'Operation timeout. The server took too long to respond.',
  [35] = 'SSL/TLS handshake failure. Check your certificates.',
  [52] = 'Empty reply from server. The server returned no data.',
  [56] = 'Failure with receiving network data. Connection interrupted.',
  [60] = 'SSL certificate problem. Verify the certificate or use --insecure for testing.',
  [92] = 'HTTP/2 stream error. The server reset the stream while sending the response.',
}

--- Retryable curl exit codes (connection failures, timeouts)
M.RETRYABLE_ERRORS = {
  [6] = true,
  [7] = true,
  [28] = true,
  [35] = true,
  [52] = true,
  [56] = true,
  -- Seen on SSE gateways behind a proxy: the h2 stream is reset mid-response
  -- even though the connection itself is healthy, so a retry usually succeeds.
  [92] = true,
}

--- Accepted `http_version` values -> curl flag
local HTTP_VERSION_FLAGS = {
  ['1.0'] = '--http1.0',
  ['1.1'] = '--http1.1',
  ['2'] = '--http2',
  ['2-prior-knowledge'] = '--http2-prior-knowledge',
  ['3'] = '--http3',
}

--- Check if curl is installed and in PATH
--- @return boolean
function M.is_available()
  if available == nil then
    available = vim.fn.executable('curl') == 1
  end
  return available
end

--- Get error message for a curl exit code
--- @param code integer Curl exit code
--- @return string|nil
function M.get_error_message(code)
  return M.ERRORS[code]
end

--- Check if a curl exit code is retryable
--- @param code integer Curl exit code
--- @return boolean
function M.is_retryable_error(code)
  return M.RETRYABLE_ERRORS[code] == true
end

--- Build a curl command array from options
--- @param opts table Request options
---   url              string   (required) target URL
---   method           string   HTTP method (GET, POST, DELETE, ...)
---   headers          string[] array of "Key: Value" strings
---   body             string   request body (inline, embedded in command via -d)
---   stdin_body       boolean  if true, read body from stdin (-d @-), caller sends via job.send()
---   body_binary      boolean  use --data-binary instead of -d
---   form             table    multipart/form-data fields as `{ name, value }`
---                             pairs (-F); `value` is passed through, so a file
---                             is `{ 'file', '@' .. path }`. Wins over `body`
---   silent           boolean  default true, add -s
---   show_error       boolean  add -S (keep error messages on stderr under -s)
---   no_buffer        boolean  add -N (disable output buffering for streaming)
---   tcp_nodelay      boolean  add --tcp-nodelay
---   http_version     string   pin the HTTP version: '1.0', '1.1', '2', '2-prior-knowledge', '3'
---   connect_timeout  integer  add --connect-timeout N
---   follow_redirects boolean  add -L
---   max_redirects    integer  add -L --max-redirs N
---   compressed       boolean  add --compressed
---   max_time         integer  add --max-time N
---   insecure         boolean  add -k
---   no_proxy         boolean  add --noproxy *
---   user_agent       string   add -A
---   include_headers  boolean  add -i (include response headers in output)
---   output           string   add -o file
---   write_out        string   add -w format
--- @return table cmd Command array for job.start()
function M.build_request(opts)
  if not M.is_available() then
    error('curl is not installed or not in PATH')
  end

  local cmd = { 'curl' }

  if opts.silent ~= false then
    table.insert(cmd, '-s')
    -- -s also suppresses error messages, which turns transport failures into
    -- empty stderr. -S keeps them, so callers can report a real cause.
    if opts.show_error then
      table.insert(cmd, '-S')
    end
  end

  if opts.no_buffer then
    table.insert(cmd, '-N')
  end

  if opts.tcp_nodelay then
    table.insert(cmd, '--tcp-nodelay')
  end

  -- Without this curl negotiates over ALPN and picks HTTP/2 whenever the
  -- server offers it. A streaming (SSE) response relayed by a proxy is then
  -- vulnerable to the h2 stream being reset mid-body, which curl reports as
  -- exit code 92 and the whole turn is lost - so a provider can pin 1.1.
  if opts.http_version then
    local flag = HTTP_VERSION_FLAGS[tostring(opts.http_version)]
    if not flag then
      error('unsupported http_version: ' .. tostring(opts.http_version))
    end
    table.insert(cmd, flag)
  end

  if opts.connect_timeout then
    table.insert(cmd, '--connect-timeout')
    table.insert(cmd, tostring(opts.connect_timeout))
  end

  if opts.include_headers then
    table.insert(cmd, '-i')
  end

  if opts.compressed then
    table.insert(cmd, '--compressed')
  end

  if opts.follow_redirects or opts.max_redirects then
    table.insert(cmd, '-L')
  end

  if opts.max_redirects then
    table.insert(cmd, '--max-redirs')
    table.insert(cmd, tostring(opts.max_redirects))
  end

  if opts.max_time then
    table.insert(cmd, '--max-time')
    table.insert(cmd, tostring(opts.max_time))
  end

  if opts.insecure then
    table.insert(cmd, '-k')
  end

  if opts.no_proxy then
    table.insert(cmd, '--noproxy')
    table.insert(cmd, '*')
  end

  if opts.user_agent then
    table.insert(cmd, '-A')
    table.insert(cmd, opts.user_agent)
  end

  if opts.method then
    table.insert(cmd, '-X')
    table.insert(cmd, opts.method)
  end

  for _, h in ipairs(opts.headers or {}) do
    table.insert(cmd, '-H')
    table.insert(cmd, h)
  end

  if opts.output then
    table.insert(cmd, '-o')
    table.insert(cmd, opts.output)
  end

  if opts.write_out then
    table.insert(cmd, '-w')
    table.insert(cmd, opts.write_out)
  end

  -- Body: multipart form (form=), inline (body=) or stdin (stdin_body=true).
  -- `form` replaces the body: curl cannot put -F and -d in one request, and a
  -- multipart upload has no separate payload here.
  if opts.form then
    for _, field in ipairs(opts.form) do
      table.insert(cmd, '-F')
      table.insert(cmd, field[1] .. '=' .. field[2])
    end
  elseif opts.body or opts.stdin_body then
    if opts.body_binary then
      table.insert(cmd, '--data-binary')
    else
      table.insert(cmd, '-d')
    end
    if opts.stdin_body then
      table.insert(cmd, '@-')
    else
      table.insert(cmd, opts.body)
    end
  end

  table.insert(cmd, opts.url)

  return cmd
end

return M

