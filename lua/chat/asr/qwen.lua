--- Alibaba Cloud Bailian (DashScope) speech-to-text engine for `chat.asr`.
---
--- Calls the OpenAI-compatible chat endpoint with the `qwen3-asr-flash`
--- model: the audio travels as a `data:` URI inside an `input_audio` content
--- block and the transcript comes back in `choices[0].message.content`. The
--- key is `api_key.qwen` (else `api_key.aliyuncs`), the same credential the
--- DashScope chat providers use, so multi-key rotation and cooldown are
--- shared with them.
---
---   asr = { engine = 'qwen' }
---
--- Limits: five minutes of audio and a Base64 payload of at most 10 MB. Both
--- are checked before anything is sent, so an oversized recording is refused
--- with the limit named instead of the service's bare 400.

local asr = require('chat.asr')
local curl = require('chat.curl')

local M = {}

M.display_name = 'Qwen ASR'

local ENDPOINT = 'https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions'
local MODEL = 'qwen3-asr-flash'
--- Largest Base64 payload the model accepts.
local MAX_BYTES = 10 * 1024 * 1024
--- Longest recording one request may carry.
local MAX_SECONDS = 300

--- Media type announced in the `data:` URI, decided by the extension.
---
--- `POST /asr` only ever hands over a WAV file, but an engine is also the
--- recognizer for an IM voice item (an `.ogg` or `.mp3` recording), so the
--- extension picks the type and anything unlisted is announced as WAV.
local MEDIA_TYPES = {
  wav = 'audio/wav',
  mp3 = 'audio/mpeg',
  ogg = 'audio/ogg',
  opus = 'audio/ogg',
  m4a = 'audio/mp4',
  flac = 'audio/flac',
}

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

--- Request URL, overridable through `asr.engines.qwen.url`.
--- @return string
local function endpoint()
  return str(asr.engine_config('qwen').url) or ENDPOINT
end

--- Model name: `asr.engines.qwen.model`, else `asr.model`, else the default.
--- @return string
local function model()
  return str(asr.engine_config('qwen').model) or str(asr.model()) or MODEL
end

--- Media type for the `data:` URI of `path`.
--- @param path string
--- @return string
local function media_type(path)
  local extension = path:match('%.([%w]+)$')
  return extension and MEDIA_TYPES[extension:lower()] or 'audio/wav'
end

--- Whether a request can be sent at all: `curl` plus a DashScope key.
--- @return boolean available
--- @return string|nil reason Told to the user inside the 503 body
function M.available()
  if not curl.is_available() then
    return false, 'curl is not installed or not in PATH'
  end
  if not asr.has_api_key('qwen', { 'qwen', 'aliyuncs' }) then
    return false, 'no DashScope api key is configured (set api_key.qwen)'
  end
  return true, nil
end

--- Refuse a recording the model would reject, naming the limit it breaks.
---
--- The Base64 form grows the payload by a third, so the byte cap is measured
--- on the encoded size - that is the number the service compares against.
--- The estimate is computed before encoding, so an oversized file is never
--- encoded at all. The duration comes from the WAV header when there is one;
--- an Ogg or MP3 recording has no container to read and is passed through,
--- leaving that judgement to the service.
--- @param data string Raw audio bytes
--- @return string|nil err Reason the file is refused, nil when it is fine
local function check_limits(data)
  local encoded_size = math.floor((#data + 2) / 3) * 4
  if encoded_size > MAX_BYTES then
    return string.format(
      'audio is %d bytes once base64-encoded, Qwen ASR accepts at most %d bytes (10 MB)',
      encoded_size,
      MAX_BYTES
    )
  end
  local wav = asr.parse_wav(data)
  if wav and wav.duration_ms and wav.duration_ms > MAX_SECONDS * 1000 then
    return string.format(
      'audio is %.1f s long, Qwen ASR accepts at most %d s per request',
      wav.duration_ms / 1000,
      MAX_SECONDS
    )
  end
  return nil
end

--- Transcript and language reported for a 200 answer.
--- @param payload table Decoded JSON body
--- @return string|nil text
--- @return string|nil language
local function read_transcript(payload)
  local choices = type(payload) == 'table' and payload.choices
  local message = type(choices) == 'table'
      and type(choices[1]) == 'table'
      and choices[1].message
  if type(message) ~= 'table' or type(message.content) ~= 'string' then
    return nil, nil
  end
  local language
  for _, annotation in ipairs(
    type(message.annotations) == 'table' and message.annotations or {}
  ) do
    if
      type(annotation) == 'table'
      and annotation.type == 'audio_info'
      and type(annotation.language) == 'string'
      and annotation.language ~= ''
    then
      language = annotation.language
      break
    end
  end
  return message.content, language
end

--- Transcribe one audio file through the DashScope ASR model.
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

  local limit_err = check_limits(data)
  if limit_err then
    return false, limit_err
  end

  local api_key, key_index, provider =
    asr.api_key('qwen', { 'qwen', 'aliyuncs' })
  if not api_key then
    return false, 'no DashScope api key is configured (set api_key.qwen)'
  end

  local encoded = vim.base64.encode(data)

  -- `language` is a per-request hint: leaving it out lets the model detect
  -- the language, which is what the docs ask for when the speech may mix
  -- several languages. `enable_itn` stays off so the transcript keeps the
  -- words the speaker used instead of being rewritten into digits.
  local asr_options = { enable_itn = false }
  if type(opt.language) == 'string' and opt.language ~= '' then
    asr_options.language = opt.language
  end

  local body = vim.json.encode({
    model = model(),
    stream = false,
    asr_options = asr_options,
    messages = {
      {
        role = 'user',
        content = {
          {
            type = 'input_audio',
            input_audio = {
              data = string.format(
                'data:%s;base64,%s',
                media_type(opt.path),
                encoded
              ),
            },
          },
        },
      },
    },
  })

  return asr.post_json({
    name = 'Qwen ASR',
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
        asr.cool_key(provider, key_index, status, message)
        opt.on_error(string.format(
          'Qwen ASR returned %d%s',
          status,
          message ~= '' and (': ' .. message) or ''
        ))
        return
      end
      local ok, payload = pcall(vim.json.decode, response or '')
      if not ok or type(payload) ~= 'table' then
        opt.on_error('Qwen ASR returned 200 without a JSON body')
        return
      end
      local text, language = read_transcript(payload)
      if type(text) ~= 'string' then
        local message = asr.error_message(response)
        opt.on_error(string.format(
          'Qwen ASR returned 200 without a transcript%s',
          message ~= '' and (': ' .. message) or ''
        ))
        return
      end
      opt.on_result({ text = text, language = language })
    end,
  })
end

return M

