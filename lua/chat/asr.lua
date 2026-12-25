--- Speech recognition (ASR): engine discovery, selection and result shape.
---
--- The layout mirrors `providers/`: one flat file per engine,
--- `lua/chat/asr/<name>.lua`, and that file name is what `asr.engine` takes.
--- An engine is handed the path of an audio file that is already on disk
--- (never a byte stream) and answers `{ text, language }` through a callback,
--- so the same engine serves an HTTP upload, a local file or an IM voice item.
---
--- Nothing here is reachable by the model: there is no ASR tool, and no
--- request parameter picks an engine or a command - `asr.engine` is the user's
--- own config decision. A request contributes an audio file and a language
--- tag, neither of which ever becomes a program name.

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
--- @return boolean ok
--- @return string name_or_message Engine name when ok, the message otherwise
function M.availability()
  local name = settings().engine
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
--- @param argv string[] Executable followed by its arguments
--- @param timeout integer|nil Seconds allowed
--- @param on_done fun(err: string|nil, stdout: string|nil) Called in a fast context
--- @return boolean started
--- @return string|nil err Why the process could not be started
function M.run_cli(argv, timeout, on_done)
  local seconds = tonumber(timeout) or DEFAULT_TIMEOUT
  local ok, err = pcall(vim.system, argv, {
    text = true,
    timeout = math.max(1, seconds) * 1000,
  }, function(res)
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

--- Transcribe an audio file that is already on disk.
---
--- The engine is `asr.engine` (or `opt.engine`, for a caller that knows
--- better); a request never chooses it. Results are delivered on the main
--- loop, so `on_done` may answer an HTTP request or touch a buffer safely.
---
--- @param opt table
---   path      string  Audio file path
---   language  string|nil  Request language, overrides `asr.language`
---   timeout   integer|nil Seconds, overrides `asr.timeout`
---   engine    string|nil  Engine name, overrides `asr.engine`
---   on_done   fun(err: string|nil, result: table|nil)  `result = { text, language }`
--- @return boolean started
--- @return string|nil err Why the engine did not start, when it did not
function M.transcribe(opt)
  opt = opt or {}
  local name = opt.engine or settings().engine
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
      finish(nil, M.normalize(raw, language))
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

