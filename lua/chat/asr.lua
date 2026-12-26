--- Speech recognition (ASR): engine discovery, selection and result shape.
---
--- The layout mirrors `providers/`: one flat file per engine,
--- `lua/chat/asr/<name>.lua`, and that file name is what `asr.engine` takes.
--- An engine is handed the path of an audio file that is already on disk
--- (never a byte stream) and answers `{ text, language }` through a callback,
--- so the same engine serves an HTTP upload, a local file or an IM voice item.
---
--- Nothing here is reachable by the model: there is no ASR tool. A request may
--- name one engine with `?engine=` (`chat.http.routes`), matched against
--- `M.list()` - the file names of the engines already installed - and used as
--- nothing but a table key: it never becomes a path or a program name.
--- `asr.engine` stays the default, the user's own config decision. A request
--- contributes an audio file, a language tag and that whitelisted name.

local M = {}

--- Largest audio accepted when `asr.max_bytes` is unset: 25 MB, the same
--- order as the OpenAI transcription limit.
local DEFAULT_MAX_BYTES = 25 * 1024 * 1024
--- Seconds one transcription may run when `asr.timeout` is unset.
local DEFAULT_TIMEOUT = 120
--- Engine names are flat module names: a name with a dot or a slash would
--- turn `require('chat.asr.' .. name)` into an arbitrary module lookup.
local NAME_PATTERN = '^[%w_%-]+$'

--- Injected engines for tests: `{ name = module }`. A name present here skips
--- `require('chat.asr.<name>')`, so a spec can drive the loader without a real
--- recognizer on the machine.
M._engines = nil

--- Read a string setting, trimmed; anything else becomes `''`.
--- @param v any
--- @return string
local function str(v)
  if type(v) ~= 'string' then
    return ''
  end
  return vim.trim(v)
end

--- Effective ASR settings (config values with defaults applied).
--- @return table
local function settings()
  local ok, config = pcall(require, 'chat.config')
  local c = ok and type(config.config) == 'table' and config.config.asr or nil
  if type(c) ~= 'table' then
    c = {}
  end
  return {
    engine = str(c.engine),
    language = str(c.language),
    model = str(c.model),
    max_bytes = tonumber(c.max_bytes) or DEFAULT_MAX_BYTES,
    timeout = tonumber(c.timeout) or DEFAULT_TIMEOUT,
    engines = type(c.engines) == 'table' and c.engines or {},
  }
end

--- Largest accepted audio, in bytes (`asr.max_bytes`).
--- @return integer
function M.max_bytes()
  return settings().max_bytes
end

--- Seconds a transcription may run (`asr.timeout`).
--- @return integer
function M.timeout()
  return settings().timeout
end

--- Name of the engine configured in `asr.engine`, `''` when none is set.
---
--- What `GET /asr` reports as `default` and what `POST /asr` falls back to
--- when the request carries no `?engine=`.
--- @return string
function M.engine()
  return settings().engine
end

--- Model for the configured engine (`asr.model`).
---
--- Read by the engines rather than interpreted here: a ggml `.bin` path for
--- whisper.cpp. `available()` has no request context to receive it from, so
--- config is the one place both paths read.
--- @return string
function M.model()
  return settings().model
end

--- Language to hand an engine: the request value, else `asr.language`, else
--- `''` (which leaves the choice to the engine - `auto` for whisper.cpp).
--- @param requested string|nil
--- @return string
function M.language(requested)
  if type(requested) == 'string' and requested ~= '' then
    return requested
  end
  return settings().language
end

--- Config table of one engine (`asr.engines.<name>`), or `{}`.
--- @param name string
--- @return table
function M.engine_config(name)
  local engines = settings().engines
  local c = engines[name]
  if type(c) ~= 'table' then
    return {}
  end
  return c
end

--- Resolve the API key an engine should use.
---
--- `asr.engines.<name>.api_key` (a string) wins; otherwise each provider
--- name in `providers` is tried in order, so the engine shares multi-key
--- rotation and cooldown with the chat provider of the same name. That is
--- what lets a cloud ASR engine reuse an already configured key while still
--- allowing a key that only the ASR service accepts.
---
--- @param name string Engine name (`asr.engines.<name>`, and the first provider tried)
--- @param providers? string[] Provider names to try, defaults to `{ name }`
--- @return string|nil key
--- @return integer|nil key_index 1-based index of the provider key, nil for an override
--- @return string|nil provider Name the key came from, nil for an override
function M.api_key(name, providers)
  local configured = M.engine_config(name).api_key
  if type(configured) == 'string' then
    configured = vim.trim(configured)
    if configured ~= '' then
      return configured, nil, nil
    end
  end
  local ok, tokens = pcall(require, 'chat.tokens')
  if not ok then
    return nil, nil, nil
  end
  for _, provider in ipairs(providers or { name }) do
    local key, index = tokens.next(provider)
    if key then
      return key, index, provider
    end
  end
  return nil, nil, nil
end

--- Whether an engine can resolve an API key (override or provider key).
--- @param name string Engine name
--- @param providers? string[] Provider names to try, defaults to `{ name }`
--- @return boolean
function M.has_api_key(name, providers)
  local configured = M.engine_config(name).api_key
  if type(configured) == 'string' and vim.trim(configured) ~= '' then
    return true
  end
  local ok, tokens = pcall(require, 'chat.tokens')
  if not ok then
    return false
  end
  for _, provider in ipairs(providers or { name }) do
    local keys = tokens.normalize(provider)
    if keys and #keys > 0 then
      return true
    end
  end
  return false
end

--- Cool down the provider key an engine used after a key-level error.
---
--- Only a provider key has a rotation slot (`tokens.fail`); an engine-specific
--- `asr.engines.<name>.api_key` override is not in the table and is left
--- alone. Anything `tokens.classify_error` does not read as a rate limit,
--- quota or server error leaves the key usable, so a malformed request does
--- not rotate a good key away.
--- @param provider string|nil Provider the key came from
--- @param key_index integer|nil 1-based provider key index, nil for an override
--- @param code integer|string|nil HTTP status or service error code
--- @param msg string|nil Response message
function M.cool_key(provider, key_index, code, msg)
  if not provider or not key_index then
    return
  end
  local ok, tokens = pcall(require, 'chat.tokens')
  if not ok then
    return
  end
  local class = tokens.classify_error(code, msg)
  if class then
    tokens.fail(provider, key_index, class)
  end
end

--- Read an audio file into a byte string.
---
--- The HTTP engines that send the audio Base64 (`qwen`, `baidu`, `tencent`)
--- need the bytes in memory anyway, so the read happens once and the same
--- buffer serves the size check and the request body.
--- @param path string
--- @return string|nil data
--- @return string|nil err Reason the file could not be read
function M.read_audio(path)
  local fd = io.open(path, 'rb')
  if not fd then
    return nil, string.format('audio file is not readable: %s', path)
  end
  local data = fd:read('*a')
  fd:close()
  if type(data) ~= 'string' or data == '' then
    return nil, string.format('audio file is empty: %s', path)
  end
  return data
end

--- List every engine name found on the runtime path, sorted.
---
--- `lua/chat/asr/*.lua` covers the bundled engines and a user's own files
--- (they are the plugin's plugin mechanism); injected test engines are added
--- on top. Duplicates, i.e. the same module shipped by two plugin dirs, are
--- collapsed.
--- @return string[] Sorted engine names
function M.list()
  local files = vim.api.nvim_get_runtime_file('lua/chat/asr/*.lua', true)
  local names, seen = {}, {}
  for _, file in ipairs(files) do
    local name = vim.fn.fnamemodify(file, ':t:r')
    if name ~= '' and not seen[name] then
      seen[name] = true
      names[#names + 1] = name
    end
  end
  for name in pairs(M._engines or {}) do
    if not seen[name] then
      seen[name] = true
      names[#names + 1] = name
    end
  end
  table.sort(names)
  return names
end

--- Engine module for `name`, or nil when there is none.
--- @param name string|nil
--- @return table|nil
local function engine_module(name)
  if type(name) ~= 'string' or name == '' or not name:match(NAME_PATTERN) then
    return nil
  end
  if M._engines and type(M._engines[name]) == 'table' then
    return M._engines[name]
  end
  local ok, mod = pcall(require, 'chat.asr.' .. name)
  if ok and type(mod) == 'table' then
    return mod
  end
  return nil
end

--- True when `name` resolves to a loadable engine module.
--- @param name string|nil
--- @return boolean
function M.exists(name)
  return engine_module(name) ~= nil
end

--- One entry per engine with its availability: what a status view
--- (`/asr status`) and the "available: ..." hint of the 503 body read.
--- @return table[] `{ name, display_name, available, reason, is_default }`
function M.engines()
  local configured = settings().engine
  local out = {}
  for _, name in ipairs(M.list()) do
    local mod = engine_module(name)
    local available, reason = mod ~= nil, nil
    if not mod then
      reason = 'module could not be loaded'
    elseif type(mod.available) == 'function' then
      local ok, res, why = pcall(mod.available)
      if ok then
        available, reason = res == true, why
      else
        available, reason = false, tostring(res)
      end
    end
    out[#out + 1] = {
      name = name,
      display_name = (mod and type(mod.display_name) == 'string' and mod.display_name)
        or name,
      available = available,
      reason = (not available) and reason or nil,
      is_default = name == configured,
    }
  end
  return out
end

--- Whether a transcription can be served right now.
---
--- This is the single source of the 503 text. A client shows it to the user
--- verbatim, so it names the setting to fix instead of saying "unavailable":
---
---   Speech recognition is not available: no ASR engine is configured (...)
---   Speech recognition is not available: unknown ASR engine 'x' (available: ...)
---   Speech recognition is not available: engine 'cli' is not ready: ...
---
--- @param name string|nil Engine name, defaults to `asr.engine` when omitted
---   or empty. `POST /asr?engine=` passes the requested name here so the 503
---   body speaks about the engine the caller actually asked for.
--- @return boolean ok
--- @return string name_or_message Engine name when ok, the message otherwise
function M.availability(name)
  name = str(name)
  if name == '' then
    name = settings().engine
  end
  if name == '' then
    return false,
      'Speech recognition is not available: no ASR engine is configured '
        .. '(set asr.engine in your chat.nvim config)'
  end
  local mod = engine_module(name)
  if not mod then
    local known = table.concat(M.list(), ', ')
    return false, string.format(
      "Speech recognition is not available: unknown ASR engine '%s'%s",
      name,
      known ~= '' and (' (available: ' .. known .. ')') or ''
    )
  end
  if type(mod.available) == 'function' then
    local ok, res, reason = pcall(mod.available)
    if not ok then
      return false, string.format(
        "Speech recognition is not available: engine '%s' could not be checked: %s",
        name,
        tostring(res)
      )
    end
    if not res then
      return false, string.format(
        "Speech recognition is not available: engine '%s' is not ready: %s",
        name,
        (type(reason) == 'string' and reason ~= '') and reason
          or 'no reason reported'
      )
    end
  end
  return true, name
end

--- Little-endian 16-bit read out of a byte string.
--- @param s string
--- @param pos integer 1-indexed first byte
--- @return integer|nil
local function u16(s, pos)
  local a, b = s:byte(pos, pos + 1)
  if not a or not b then
    return nil
  end
  return a + b * 256
end

--- Little-endian 32-bit read out of a byte string.
--- @param s string
--- @param pos integer 1-indexed first byte
--- @return integer|nil
local function u32(s, pos)
  local a, b, c, d = s:byte(pos, pos + 3)
  if not a or not b or not c or not d then
    return nil
  end
  return a + b * 256 + c * 65536 + d * 16777216
end

--- Read the RIFF/WAVE container of an audio buffer.
---
--- Only the container is inspected, never the samples: a 16 kHz / mono /
--- 16-bit PCM WAV (the canonical 44-byte header) is what `POST /asr`
--- promises, but any PCM or float WAV parses here and the engine decides
--- whether it can decode it. That makes this cheap enough for the request
--- path, where it runs before a temp file is written: a buffer that is not a
--- WAV file is answered 400 instead of being handed to an engine that would
--- only fail on it.
---
--- Chunk walking (not a fixed 44-byte offset) keeps a WAV with an extra chunk
--- - `LIST`/`fact` from a recorder - working, and a `data` size larger than
--- the buffer (a streaming writer leaves 0xFFFFFFFF there) is clamped to what
--- actually arrived.
---
--- @param data string Raw request body
--- @return table|nil info `{ format, channels, sample_rate, bits, data_bytes,
---   duration_ms }`, nil when the buffer is not a RIFF/WAVE file
function M.parse_wav(data)
  if type(data) ~= 'string' or #data < 12 then
    return nil
  end
  if data:sub(1, 4) ~= 'RIFF' or data:sub(9, 12) ~= 'WAVE' then
    return nil
  end

  local pos = 13
  local fmt, data_bytes = nil, nil
  while pos + 7 <= #data do
    local id = data:sub(pos, pos + 3)
    local size = u32(data, pos + 4)
    local body = pos + 8
    if not size then
      break
    end
    if id == 'fmt ' then
      fmt = {
        format = u16(data, body),
        channels = u16(data, body + 2),
        sample_rate = u32(data, body + 4),
        byte_rate = u32(data, body + 8),
        bits = u16(data, body + 14),
      }
    elseif id == 'data' then
      local available = #data - body + 1
      data_bytes = size > available and available or size
      break
    end
    -- Chunks are word aligned: an odd payload is followed by one pad byte.
    pos = body + size + (size % 2)
  end

  if not fmt or not data_bytes then
    return nil
  end

  local byte_rate = fmt.byte_rate
  if not byte_rate or byte_rate == 0 then
    byte_rate = (fmt.sample_rate or 0) * (fmt.channels or 0) * ((fmt.bits or 0) / 8)
  end
  local duration_ms = 0
  if byte_rate and byte_rate > 0 then
    duration_ms = math.floor(data_bytes * 1000 / byte_rate + 0.5)
  end

  return {
    format = fmt.format,
    channels = fmt.channels,
    sample_rate = fmt.sample_rate,
    bits = fmt.bits,
    data_bytes = data_bytes,
    duration_ms = duration_ms,
  }
end

--- Normalize what an engine reported into the shape the endpoint answers.
---
--- Lenient on purpose: an engine may return a bare string, a table without a
--- language, or a table with `text = nil` when it heard nothing. Every one of
--- those collapses to a string `text` (`''` for silence) and the language the
--- request asked for when the engine did not name one.
---
--- @param raw string|table|nil Engine result
--- @param language string Language resolved for the request
--- @return table `{ text = string, language = string }`
function M.normalize(raw, language)
  local text, lang = nil, nil
  if type(raw) == 'string' then
    text = raw
  elseif type(raw) == 'table' then
    text = raw.text
    lang = raw.language
  end
  return {
    text = type(text) == 'string' and vim.trim(text) or '',
    language = (type(lang) == 'string' and lang ~= '' and lang)
      or (type(language) == 'string' and language)
      or '',
  }
end

--- Message out of an engine's error body, whatever shape it came in.
---
--- Each service reports a failure differently: OpenAI compatible answers
--- (`error.message`), a bare `message`, Baidu's `err_msg`, Tencent's
--- `Response.Error.Code`/`Message`. Trying them in turn lets the 503 body carry
--- the service's own words instead of a bare status code, and a non-JSON body
--- (an HTML gateway page) is truncated and kept.
---
--- @param body string|nil Response body
--- @return string `''` when there was no body to read
function M.error_message(body)
  local text = vim.trim(body or '')
  if text == '' then
    return ''
  end
  local ok, payload = pcall(vim.json.decode, text)
  if ok and type(payload) == 'table' then
    local err = payload.error
    if type(err) == 'table' and type(err.message) == 'string' then
      return err.message
    end
    if type(err) == 'string' and err ~= '' then
      return err
    end
    if type(payload.message) == 'string' and payload.message ~= '' then
      return payload.message
    end
    if type(payload.err_msg) == 'string' and payload.err_msg ~= '' then
      return payload.err_msg
    end
    local resp = payload.Response
    if type(resp) == 'table' and type(resp.Error) == 'table' then
      local code, msg = resp.Error.Code, resp.Error.Message
      if type(msg) == 'string' and msg ~= '' then
        if type(code) == 'string' and code ~= '' then
          return code .. ': ' .. msg
        end
        return msg
      end
      if type(code) == 'string' and code ~= '' then
        return code
      end
    end
  end
  if #text > 200 then
    text = text:sub(1, 200) .. '...'
  end
  return text
end

--- Describe why a CLI run produced no transcript.
---
--- Names the executable, the exit code and the last stderr line: a 503 body
--- saying "engine failed" leaves the user nothing to act on.
--- @param exe string Executable (argv[1])
--- @param res table vim.system result
--- @param timeout integer Seconds the run was allowed
--- @return string
local function cli_failure(exe, res, timeout)
  if res.code == 124 or (res.signal and res.signal ~= 0) then
    return string.format('%s timed out after %ds', exe, timeout)
  end
  local last = ''
  for line in (res.stderr or ''):gmatch('[^\r\n]+') do
    line = vim.trim(line)
    if line ~= '' then
      last = line
    end
  end
  if #last > 200 then
    last = last:sub(1, 200) .. '...'
  end
  if last == '' then
    return string.format('%s exited with code %s', exe, tostring(res.code))
  end
  return string.format('%s exited with code %s: %s', exe, tostring(res.code), last)
end

--- Run a local recognizer CLI and collect its stdout.
---
--- Shared by the CLI engines: they build the argv from their own config and
--- get the transcript back. Nothing is shelled out - `vim.system` takes an
--- argv array, so a path with a space or a quote stays one argument - and the
--- process is killed after `timeout` seconds.
---
--- `stdin` feeds a request body too large for argv (a Base64 recording):
--- `vim.system` writes the string and closes the pipe itself, so a
--- multi-megabyte payload never shows up in the process table the way a `-d`
--- argument would.
---
--- @param argv string[] Executable followed by its arguments
--- @param timeout integer|nil Seconds allowed
--- @param on_done fun(err: string|nil, stdout: string|nil) Called in a fast context
--- @param stdin string|nil Body written to the process' stdin before it closes
--- @return boolean started
--- @return string|nil err Why the process could not be started
function M.run_cli(argv, timeout, on_done, stdin)
  local seconds = tonumber(timeout) or DEFAULT_TIMEOUT
  local opts = {
    text = true,
    timeout = math.max(1, seconds) * 1000,
  }
  if type(stdin) == 'string' then
    opts.stdin = stdin
  end
  local ok, err = pcall(vim.system, argv, opts, function(res)
    if res.code ~= 0 then
      on_done(cli_failure(argv[1] or 'engine', res, seconds), nil)
      return
    end
    on_done(nil, res.stdout or '')
  end)
  if not ok then
    return false, tostring(err)
  end
  return true
end

--- Add curl's own explanation to a `run_cli` failure.
---
--- `run_cli` is shared with the local recognizers, so it reports a bare exit
--- code. For the HTTP engines that code carries a reason the wrapper already
--- knows (`curl.get_error_message`): "exited with code 28" is a timeout, and
--- spelling it out is what makes the 503 body actionable.
--- @param err string Failure reported by `run_cli`
--- @return string
function M.describe_cli_error(err)
  local ok, curl = pcall(require, 'chat.curl')
  if not ok or type(curl.get_error_message) ~= 'function' then
    return err
  end
  local code = tonumber(tostring(err):match('exited with code (%d+)'))
  local hint = code and curl.get_error_message(code)
  if not hint then
    return err
  end
  return string.format('%s (%s)', err, hint)
end

--- POST a JSON body through curl and hand status + body back on the main loop.
---
--- Shared by the HTTP engines: the body (a Base64 recording) travels on
--- stdin, so a multi-megabyte payload never lands in argv, and the HTTP
--- status is appended to stdout so a non-2xx answer can still be parsed
--- instead of being lost with the body.
---
--- @param opt table
---   name     string  Engine label for the "no status" message
---   url      string  Request URL
---   headers  string[] Header lines ("Name: value")
---   body     string  JSON request body
---   timeout  integer|nil Seconds allowed
---   on_done  fun(err: string|nil, status: integer|nil, body: string|nil)
--- @return boolean started
--- @return string|nil err Why curl could not be started
function M.post_json(opt)
  local ok, curl = pcall(require, 'chat.curl')
  if not ok or not curl.is_available() then
    return false, 'curl is not installed or not in PATH'
  end
  local cmd = curl.build_request({
    url = opt.url,
    method = 'POST',
    headers = opt.headers,
    stdin_body = true,
    write_out = '\n%{http_code}',
    show_error = true,
  })
  return M.run_cli(cmd, opt.timeout, function(cli_err, stdout)
    if cli_err then
      local message = M.describe_cli_error(cli_err)
      vim.schedule(function()
        opt.on_done(message, nil, nil)
      end)
      return
    end
    local body, status = (stdout or ''):match('^(.-)\n(%d+)%s*$')
    if not status then
      vim.schedule(function()
        opt.on_done(
          string.format('%s returned no HTTP status', opt.name or 'engine'),
          nil,
          nil
        )
      end)
      return
    end
    vim.schedule(function()
      opt.on_done(nil, tonumber(status) or 0, body)
    end)
  end, opt.body)
end

--- Transcribe an audio file that is already on disk.
---
--- The engine is `opt.engine` when given (a name already matched against
--- `M.list()` by the caller - `POST /asr?engine=` and the per-session
--- `asr_engine` attribute), else `asr.engine`. The name is only ever a table
--- key into the installed engines: it never becomes a path or a program name.
--- Results are delivered on the main loop, so `on_done` may answer an HTTP
--- request or touch a buffer safely.
---
--- @param opt table
---   path      string  Audio file path
---   language  string|nil  Request language, overrides `asr.language`
---   timeout   integer|nil Seconds, overrides `asr.timeout`
---   engine    string|nil  Engine name, overrides `asr.engine`
---   on_done   fun(err: string|nil, result: table|nil)  `result = { text, language, engine }`
--- @return boolean started
--- @return string|nil err Why the engine did not start, when it did not
function M.transcribe(opt)
  opt = opt or {}
  local name = str(opt.engine)
  if name == '' then
    name = settings().engine
  end
  local mod = engine_module(name)
  if not mod or type(mod.transcribe) ~= 'function' then
    return false, string.format("unknown ASR engine '%s'", tostring(name))
  end

  local language = M.language(opt.language)
  local done = opt.on_done or function() end
  local finished = false
  --- Answer the caller once: an engine may report a result and then an exit,
  --- and a doubled answer would write two HTTP responses to one connection.
  local function finish(err, result)
    if finished then
      return
    end
    finished = true
    vim.schedule(function()
      done(err, result)
    end)
  end

  local started, start_err = mod.transcribe({
    path = opt.path,
    language = language,
    timeout = tonumber(opt.timeout) or settings().timeout,
    on_result = function(raw)
      local result = M.normalize(raw, language)
      -- The name the request was served with: `POST /asr` echoes it back so a
      -- client that offered a picker knows which engine answered.
      result.engine = name
      finish(nil, result)
    end,
    on_error = function(err)
      finish(
        (type(err) == 'string' and err ~= '') and err
          or 'the engine failed without a message'
      )
    end,
  })
  if started == false then
    -- An engine that answers through a callback and then reports "not
    -- started" (or the reverse) must not make the caller answer twice: once
    -- `finish` ran, the answer is already on its way to the main loop.
    if finished then
      return true
    end
    return false, start_err or 'the engine did not start'
  end
  return true
end

return M

