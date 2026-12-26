--- Baidu Qianfan short speech recognition engine for `chat.asr`.
---
--- Posts the recording to `https://vop.baidu.com/server_api` as JSON with the
--- audio Base64-encoded in `speech`, authenticated by an API Key in the
--- `Authorization: Bearer` header. The key is `api_key.baidu` (the same one
--- the Qianfan chat provider uses), so rotation and cooldown are shared.
---
---   asr = { engine = 'baidu' }
---
--- Limits: the service takes at most 60 seconds of 16 kHz or 8 kHz, 16-bit
--- mono audio. The duration comes from the WAV header and is checked before
--- anything is sent; a stereo or 44.1 kHz recording is refused with the
--- reason instead of the service's bare error code.

local asr = require('chat.asr')
local curl = require('chat.curl')

local M = {}

M.display_name = 'Baidu ASR'

local ENDPOINT = 'https://vop.baidu.com/server_api'
--- Longest recording the short-speech API takes.
local MAX_SECONDS = 60
--- Sample rates the service accepts (8 kHz only for the Mandarin model).
local SAMPLE_RATES = { [8000] = true, [16000] = true }
--- `dev_pid` per language: 1537 Mandarin, 1737 English, 1637 Cantonese,
--- 1837 Sichuanese. Anything else falls back to Mandarin.
local DEV_PIDS = {
  zh = 1537,
  en = 1737,
  yue = 1637,
  ['zh-cn'] = 1537,
  ['zh-hans'] = 1537,
}
local DEFAULT_DEV_PID = 1537

--- Non-empty string setting, trimmed; anything else becomes nil.
--- @param v any
--- @return string|nil
local function str(v)
  if type(v) ~= 'string' then
    return nil
  end
  local trimmed = vim.trim(v)
  return trimmed ~= '' and trimmed or nil
end

--- Request URL, overridable through `asr.engines.baidu.url`.
--- @return string
local function endpoint()
  return str(asr.engine_config('baidu').url) or ENDPOINT
end

--- Recognition model id: `asr.engines.baidu.dev_pid` (a number), else the
--- entry for the requested language, else Mandarin.
--- @param language string
--- @return integer
local function dev_pid(language)
  local configured = tonumber(asr.engine_config('baidu').dev_pid)
  if configured then
    return configured
  end
  if type(language) == 'string' and language ~= '' then
    local mapped = DEV_PIDS[language:lower()]
    if mapped then
      return mapped
    end
  end
  return DEFAULT_DEV_PID
end

--- Whether a request can be sent at all: `curl` plus a Qianfan key.
--- @return boolean available
--- @return string|nil reason Told to the user inside the 503 body
function M.available()
  if not curl.is_available() then
    return false, 'curl is not installed or not in PATH'
  end
  if not asr.has_api_key('baidu') then
    return false, 'no Baidu api key is configured (set api_key.baidu)'
  end
  return true, nil
end

--- Refuse a recording the service would reject, naming the limit it breaks.
---
--- The service only takes 16-bit mono audio at 16 kHz or 8 kHz and at most
--- 60 seconds. The container tells all three, so the user sees "the audio is
--- 75 s long, Baidu accepts 60" instead of a bare error code. A file with no
--- WAV container has nothing to read and is passed through with the
--- defaults, leaving that judgement to the service.
--- @param data string Raw audio bytes
--- @return table|nil wav Parsed container, nil when there is none
--- @return string|nil err Reason the file is refused, nil when it is fine
local function check_limits(data)
  local wav = asr.parse_wav(data)
  if not wav then
    return nil, nil
  end
  if wav.duration_ms and wav.duration_ms > MAX_SECONDS * 1000 then
    return wav, string.format(
      'audio is %.1f s long, Baidu accepts at most %d s per request',
      wav.duration_ms / 1000,
      MAX_SECONDS
    )
  end
  if wav.channels and wav.channels ~= 1 then
    return wav, string.format(
      'audio has %d channels, Baidu accepts mono audio only',
      wav.channels
    )
  end
  if wav.sample_rate and not SAMPLE_RATES[wav.sample_rate] then
    return wav, string.format(
      'audio is sampled at %d Hz, Baidu accepts 16000 or 8000 Hz',
      wav.sample_rate
    )
  end
  if wav.bits and wav.bits ~= 16 then
    return wav, string.format(
      'audio is %d-bit, Baidu accepts 16-bit PCM',
      wav.bits
    )
  end
  return wav, nil
end

--- Transcribe one audio file through the Baidu short-speech API.
--- @param opt table `{ path, language, timeout, on_result, on_error }`
--- @return boolean started
--- @return string|nil err
function M.transcribe(opt)
  if not curl.is_available() then
    return false, 'curl is not installed or not in PATH'
  end

  local data, read_err = asr.read_audio(opt.path)
  if not data then
    return false, read_err
  end

  local api_key, key_index =
    asr.api_key('baidu', { 'baidu' })
  if not api_key then
    return false, 'no Baidu api key is configured (set api_key.baidu)'
  end

  local wav, limit_err = check_limits(data)
  if limit_err then
    return false, limit_err
  end

  -- `len` is the byte count of the audio before encoding, which is what the
  -- service compares against the decoded `speech`; `cuid` only has to be a
  -- stable id the service can group calls by, so it names this client.
  local body = vim.json.encode({
    format = 'wav',
    rate = (wav and wav.sample_rate) or 16000,
    dev_pid = dev_pid(opt.language),
    channel = 1,
    cuid = 'chat.nvim',
    len = #data,
    speech = vim.base64.encode(data),
  })

  return asr.post_json({
    name = 'Baidu ASR',
    url = endpoint(),
    headers = {
      'Content-Type: application/json',
      'Authorization: Bearer ' .. api_key,
    },
    body = body,
    timeout = opt.timeout,
    on_done = function(err, status, response)
      if err then
        opt.on_error(err)
        return
      end
      if status ~= 200 then
        local message = asr.error_message(response)
        asr.cool_key('baidu', key_index, status, message)
        opt.on_error(string.format(
          'Baidu ASR returned %d%s',
          status,
          message ~= '' and (': ' .. message) or ''
        ))
        return
      end

      local ok, payload = pcall(vim.json.decode, response or '')
      if not ok or type(payload) ~= 'table' then
        opt.on_error('Baidu ASR returned 200 without a JSON body')
        return
      end

      -- The service answers 200 for a rejected request too: `err_no` carries
      -- the reason, and it is the only signal that the call did not work.
      local err_no = tonumber(payload.err_no)
      if err_no and err_no ~= 0 then
        local message = asr.error_message(response)
        -- A quota or rate-limit code is key-level trouble, so the key is
        -- cooled and the next request rotates to another one.
        asr.cool_key('baidu', key_index, err_no, message)
        opt.on_error(string.format(
          'Baidu ASR returned %d%s',
          err_no,
          message ~= '' and (': ' .. message) or ''
        ))
        return
      end

      local result = payload.result
      if type(result) ~= 'table' then
        local message = asr.error_message(response)
        opt.on_error(string.format(
          'Baidu ASR returned 200 without a transcript%s',
          message ~= '' and (': ' .. message) or ''
        ))
        return
      end

      -- `result` is a list of strings, one per recognised utterance; joining
      -- them without a separator keeps the word boundaries the service sent.
      local parts = {}
      for _, part in ipairs(result) do
        if type(part) == 'string' then
          parts[#parts + 1] = part
        end
      end
      opt.on_result({ text = table.concat(parts) })
    end,
  })
end

return M

