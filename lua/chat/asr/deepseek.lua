--- DeepSeek speech-to-text engine for `chat.asr`.
---
--- Uploads the audio file to `POST https://api.deepseek.com/v1/tools/asr` as
--- `multipart/form-data` and hands back the transcript the service answers.
--- Nothing runs locally and no program is chosen from a request: the only
--- requirements are `curl` and a key under `api_key.deepseek` - the same key
--- the DeepSeek chat provider uses, so rotation and cooldown are shared.
---
---   asr = { engine = 'deepseek' }
---
--- The service detects the language from the audio and takes no language
--- parameter, so `language` is only carried through to the answer.

local asr = require('chat.asr')
local curl = require('chat.curl')
local tokens = require('chat.tokens')

local M = {}

M.display_name = 'DeepSeek'

local ENDPOINT = 'https://api.deepseek.com/v1/tools/asr'

--- DeepSeek's own ceiling for one request: 8 MiB of audio and 120 seconds of
--- speech. Checked before anything is sent so an oversized recording is
--- refused with a reason that names the limit, instead of the service's bare
--- 413/400 (the HTTP endpoint only reports "the engine failed").
local MAX_BYTES = 8 * 1024 * 1024
local MAX_SECONDS = 120

--- `-F` value for a file, quoted.
---
--- curl's form parser splits on `;` and `,` and reads `<` as "read from
--- file", so a path is wrapped in double quotes to keep it one value; a
--- quote inside it is escaped. Without this a recording named `voice, 2.wav`
--- would be sent as two fields.
--- @param path string
--- @return string
local function form_file(path)
  return '@"' .. path:gsub('"', '\\"') .. '"'
end

--- Message out of a DeepSeek error body, whatever shape it came in.
---
--- The ASR page documents the status codes but not the body, so this tries
--- the shapes the chat API uses (`{ error = { message } }`, `error` as a
--- string, `message`) and falls back to the raw text, truncated: a failure
--- that only says "400" leaves the user nothing to act on.
--- @param body string|nil
--- @return string `''` when there was no body to read
local function error_message(body)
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
    if type(err) == 'string' then
      return err
    end
    if type(payload.message) == 'string' then
      return payload.message
    end
  end
  if #text > 200 then
    text = text:sub(1, 200) .. '...'
  end
  return text
end

--- Add curl's own explanation to a `run_cli` failure.
---
--- `asr.run_cli` is shared with the local recognizers, so it reports a bare
--- exit code. For curl that code carries a reason the wrapper already knows
--- (`curl.get_error_message`): "exited with code 28" is a timeout, and
--- spelling it out is what makes the 503 body actionable.
--- @param err string Failure reported by `asr.run_cli`
--- @return string
local function describe_cli_error(err)
  local code = tonumber(err:match('exited with code (%d+)'))
  local hint = code and curl.get_error_message(code)
  if not hint then
    return err
  end
  return string.format('%s (%s)', err, hint)
end

--- Whether a request can be sent at all: `curl` plus a DeepSeek key.
---
--- `asr.engine = 'deepseek'` is the user's own config decision, so the reason
--- names the setting to add rather than saying the engine is unavailable.
--- @return boolean available
--- @return string|nil reason Told to the user inside the 503 body
function M.available()
  if not curl.is_available() then
    return false, 'curl is not installed or not in PATH'
  end
  local keys = tokens.normalize('deepseek')
  if not keys or #keys == 0 then
    return false, 'no DeepSeek api key is configured (set api_key.deepseek)'
  end
  return true, nil
end

--- Refuse an audio file DeepSeek would reject, naming the limit it breaks.
---
--- The byte cap is cheap (`getfsize`) and the duration one only needs the
--- file read once - the container tells it, so the user sees "the audio is
--- 130 s long, the service accepts 120" instead of a bare 400. An Ogg Opus
--- recording has no WAV container to parse and is passed through, leaving
--- that judgement to the service.
--- @param path string Audio file path
--- @return string|nil err Reason the file is refused, nil when it is fine
local function check_limits(path)
  local size = vim.fn.getfsize(path)
  if size < 0 then
    return string.format('audio file is not readable: %s', path)
  end
  if size > MAX_BYTES then
    return string.format(
      'audio file is %d bytes, DeepSeek accepts at most %d bytes (8 MiB)',
      size,
      MAX_BYTES
    )
  end
  local fd = io.open(path, 'rb')
  if not fd then
    return string.format('audio file is not readable: %s', path)
  end
  local data = fd:read('*a')
  fd:close()
  local wav = asr.parse_wav(data)
  if wav and wav.duration_ms and wav.duration_ms > MAX_SECONDS * 1000 then
    return string.format(
      'audio is %.1f s long, DeepSeek accepts at most %d s per request',
      wav.duration_ms / 1000,
      MAX_SECONDS
    )
  end
  return nil
end

--- Transcribe one audio file through the DeepSeek ASR endpoint.
--- @param opt table `{ path, language, timeout, on_result, on_error }`
--- @return boolean started
--- @return string|nil err
function M.transcribe(opt)
  if not curl.is_available() then
    return false, 'curl is not installed or not in PATH'
  end

  local limit_err = check_limits(opt.path)
  if limit_err then
    return false, limit_err
  end

  local api_key, key_index = tokens.next('deepseek')
  if not api_key then
    return false, 'no DeepSeek api key is configured (set api_key.deepseek)'
  end

  -- The service reads the container from the file content, so no media type
  -- is asserted here; `write_out` appends the status after the body so a
  -- non-2xx answer can still be parsed instead of being lost with the body.
  local cmd = curl.build_request({
    url = ENDPOINT,
    method = 'POST',
    headers = { 'Authorization: Bearer ' .. api_key },
    form = { { 'file', form_file(opt.path) } },
    write_out = '\n%{http_code}',
    show_error = true,
  })

  local started, err = asr.run_cli(cmd, opt.timeout, function(cli_err, stdout)
    -- `vim.system` calls back in a fast event context; the token table and
    -- the log belong to the main loop, so the whole answer is handed there.
    vim.schedule(function()
      if cli_err then
        opt.on_error(describe_cli_error(cli_err))
        return
      end

      local body, status = (stdout or ''):match('^(.-)\n(%d+)%s*$')
      if not status then
        opt.on_error('DeepSeek ASR returned no HTTP status')
        return
      end
      local code = tonumber(status) or 0

      if code ~= 200 then
        local msg = error_message(body)
        -- A rate limit or a busy service is key-level trouble: cool this key
        -- down so the next request rotates to another one instead of going
        -- back to the same key.
        local class = tokens.classify_error(code, msg)
        if class then
          tokens.fail('deepseek', key_index, class)
        end
        opt.on_error(string.format(
          'DeepSeek ASR returned %d%s',
          code,
          msg ~= '' and (': ' .. msg) or ''
        ))
        return
      end

      local ok, payload = pcall(vim.json.decode, body or '')
      if ok and type(payload) == 'table' and type(payload.text) == 'string' then
        -- No `language` in the answer: the service detects it and reports
        -- nothing, so the loader keeps the language the request asked for.
        opt.on_result({ text = payload.text })
        return
      end
      opt.on_error('DeepSeek ASR returned 200 without a transcript')
    end)
  end)

  if not started then
    -- Not started is reported through the return value only: answering
    -- through `on_error` as well would let the caller send two responses for
    -- one request (the request never began, so there is nothing to report
    -- twice).
    return false, err or 'the DeepSeek ASR request could not be started'
  end
  return true
end

return M

