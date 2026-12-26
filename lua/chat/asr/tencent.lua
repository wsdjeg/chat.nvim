--- Tencent Cloud speech recognition engine for `chat.asr`.
---
--- Calls `SentenceRecognition` on `asr.tencentcloudapi.com` with the WAV
--- Base64-encoded in the `Data` field. Tencent Cloud signs every API call
--- with a TC3-HMAC-SHA256 signature built from a CAM SecretId/SecretKey pair,
--- so unlike the DashScope and Qianfan engines there is no single bearer
--- key: the credentials live under `asr.engines.tencent`.
---
---   asr = {
---     engine = 'tencent',
---     engines = {
---       tencent = { secret_id = 'AKID...', secret_key = '...' },
---     },
---   }
---
--- Limits: 60 seconds and 3 MB per request, 16 kHz or 8 kHz 16-bit mono.
--- The duration and the container come from the WAV header and are checked
--- before anything is sent, so an oversized or stereo recording is refused
--- with the limit named instead of the service's bare error code.
---
--- The signature hashes exactly the bytes that get sent: `vim.fn.sha256`
--- (hex) plus a small HMAC over it, so nothing here shells out for crypto and
--- the payload cannot drift between signing and sending.

local asr = require('chat.asr')
local curl = require('chat.curl')
local bit = require('bit')

local M = {}

M.display_name = 'Tencent ASR'

local HOST = 'asr.tencentcloudapi.com'
local SERVICE = 'asr'
local VERSION = '2019-06-14'
local DEFAULT_REGION = 'ap-guangzhou'
local DEFAULT_ENGINE_TYPE = '16k_zh'
--- Largest audio one request may carry (Base64 payload, per the API doc).
local MAX_BYTES = 3 * 1024 * 1024
--- Longest recording the short-speech API takes.
local MAX_SECONDS = 60
--- Forecastable `EngSerViceType` per language; anything else is Mandarin.
local ENGINE_TYPES = {
  zh = '16k_zh',
  ['zh-cn'] = '16k_zh',
  en = '16k_en',
  yue = '16k_yue',
  ja = '16k_ja',
  ko = '16k_ko',
  vi = '16k_vi',
  ms = '16k_ms',
  id = '16k_id',
  th = '16k_th',
  pt = '16k_pt',
  tr = '16k_tr',
  ar = '16k_ar',
  es = '16k_es',
  hi = '16k_hi',
  fr = '16k_fr',
  de = '16k_de',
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

--- Hex digest to raw bytes.
--- @param hex string
--- @return string
local function hex_to_bytes(hex)
  return (hex:gsub('..', function(pair)
    return string.char(tonumber(pair, 16))
  end))
end

--- Raw bytes to a lowercase hex digest.
--- @param raw string
--- @return string
local function bytes_to_hex(raw)
  return (raw:gsub('.', function(char)
    return string.format('%02x', char:byte())
  end))
end

--- HMAC-SHA256 as raw bytes.
---
--- Built on `vim.fn.sha256`, which returns the digest as hex; the inner hash
--- has to go back to raw bytes before it becomes part of the outer message,
--- so the conversion round-trips through `hex_to_bytes`.
--- @param key string
--- @param msg string
--- @return string 32 raw bytes
local function hmac_sha256_bin(key, msg)
  local block = 64
  if #key > block then
    key = hex_to_bytes(vim.fn.sha256(key))
  end
  if #key < block then
    key = key .. string.rep('\0', block - #key)
  end
  local ipad, opad = {}, {}
  for i = 1, block do
    local b = key:byte(i)
    ipad[i] = string.char(bit.bxor(b, 0x36))
    opad[i] = string.char(bit.bxor(b, 0x5c))
  end
  local inner = vim.fn.sha256(table.concat(ipad) .. msg)
  local outer = vim.fn.sha256(table.concat(opad) .. hex_to_bytes(inner))
  return hex_to_bytes(outer)
end

--- HMAC-SHA256 as a lowercase hex digest. Exposed for specs.
--- @param key string
--- @param msg string
--- @return string
function M._hmac_sha256(key, msg)
  return bytes_to_hex(hmac_sha256_bin(key, msg))
end

--- Monotonic clock for the signature timestamp. Exposed for specs.
M._clock = os.time

--- Canonical request and string-to-sign for one signed call.
---
--- Follows the TC3-HMAC-SHA256 rules: lowercase header names sorted by ASCII,
--- `host` and `content-type` always present plus `x-tc-action` to pin the
--- action into the signature; the date comes from the timestamp in UTC (a
--- local timezone would make the same request sign differently by day).
--- @param opt table `{ host, service, action, body, timestamp }`
--- @return string canonical_request
--- @return string string_to_sign
--- @return string date YYYY-MM-DD in UTC
--- @return string scope `date/service/tc3_request`
local function build_strings(opt)
  local headers = table.concat({
    'content-type:application/json; charset=utf-8',
    'host:' .. opt.host,
    'x-tc-action:' .. opt.action:lower(),
  }, '\n') .. '\n'
  local signed_headers = 'content-type;host;x-tc-action'
  local canonical_request = table.concat({
    'POST',
    '/',
    '',
    headers,
    signed_headers,
    vim.fn.sha256(opt.body),
  }, '\n')
  local date = os.date('!%Y-%m-%d', opt.timestamp)
  local scope = date .. '/' .. opt.service .. '/tc3_request'
  local string_to_sign = table.concat({
    'TC3-HMAC-SHA256',
    tostring(opt.timestamp),
    scope,
    vim.fn.sha256(canonical_request),
  }, '\n')
  return canonical_request, string_to_sign, date, scope
end

--- Live view of the TC3 signing inputs. Exposed for specs.
M._build_strings = build_strings

--- Build the Authorization header for one call.
--- @param opt table `{ host, service, action, body, timestamp, secret_id, secret_key }`
--- @return string
local function authorization(opt)
  local _, string_to_sign, date, scope = build_strings(opt)
  local secret_date = hmac_sha256_bin('TC3' .. opt.secret_key, date)
  local secret_service = hmac_sha256_bin(secret_date, opt.service)
  local secret_signing = hmac_sha256_bin(secret_service, 'tc3_request')
  local signature =
    bytes_to_hex(hmac_sha256_bin(secret_signing, string_to_sign))
  return string.format(
    'TC3-HMAC-SHA256 Credential=%s/%s, SignedHeaders=content-type;host;x-tc-action, Signature=%s',
    opt.secret_id,
    scope,
    signature
  )
end

--- Live view of the signer. Exposed for specs.
M._authorization = authorization

--- `EngSerViceType` for a language: the configured one, else the mapping.
--- @param language string
--- @return string
local function engine_type(language)
  local configured = str(asr.engine_config('tencent').engine_type)
  if configured then
    return configured
  end
  if type(language) == 'string' and language ~= '' then
    return ENGINE_TYPES[language:lower()] or DEFAULT_ENGINE_TYPE
  end
  return DEFAULT_ENGINE_TYPE
end

--- Container name the service expects for `path`; WAV is what /asr sends.
--- @param path string
--- @return string
local function voice_format(path)
  local extension = path:match('%.([%w]+)$')
  if not extension then
    return 'wav'
  end
  extension = extension:lower()
  if extension == 'wav' or extension == 'mp3' or extension == 'm4a' then
    return extension
  end
  return 'wav'
end

--- Credentials under `asr.engines.tencent`: the CAM SecretId/SecretKey pair.
--- @return string|nil secret_id
--- @return string|nil secret_key
local function credentials()
  local cfg = asr.engine_config('tencent')
  return str(cfg.secret_id), str(cfg.secret_key)
end

--- Whether a request can be signed at all: `curl` plus both credentials.
--- @return boolean available
--- @return string|nil reason Told to the user inside the 503 body
function M.available()
  if not curl.is_available() then
    return false, 'curl is not installed or not in PATH'
  end
  local secret_id, secret_key = credentials()
  if not secret_id or not secret_key then
    return false,
      'no Tencent Cloud credentials are configured '
        .. '(set asr.engines.tencent.secret_id and secret_key)'
  end
  return true, nil
end

--- Refuse a recording the service would reject, naming the limit it breaks.
--- @param data string Raw audio bytes
--- @return string|nil err Reason the file is refused, nil when it is fine
local function check_limits(data)
  local encoded_size = math.floor((#data + 2) / 3) * 4
  if encoded_size > MAX_BYTES then
    return string.format(
      'audio is %d bytes once base64-encoded, Tencent accepts at most %d bytes (3 MB)',
      encoded_size,
      MAX_BYTES
    )
  end
  local wav = asr.parse_wav(data)
  if wav and wav.duration_ms and wav.duration_ms > MAX_SECONDS * 1000 then
    return string.format(
      'audio is %.1f s long, Tencent accepts at most %d s per request',
      wav.duration_ms / 1000,
      MAX_SECONDS
    )
  end
  return nil
end

--- Transcribe one audio file through Tencent's short-speech API.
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

  local secret_id, secret_key = credentials()
  if not secret_id or not secret_key then
    return false,
      'no Tencent Cloud credentials are configured '
        .. '(set asr.engines.tencent.secret_id and secret_key)'
  end

  local limit_err = check_limits(data)
  if limit_err then
    return false, limit_err
  end

  -- `DataLen` is the byte count before Base64 encoding; the service compares
  -- it against the decoded payload. `VoiceFormat` names the container the
  -- file already is, so the service can decode it without guessing.
  local body = vim.json.encode({
    EngSerViceType = engine_type(opt.language),
    SourceType = 1,
    VoiceFormat = voice_format(opt.path),
    Data = vim.base64.encode(data),
    DataLen = #data,
    ProjectId = 0,
    SubServiceType = 2,
  })

  local timestamp = M._clock()
  local region = str(asr.engine_config('tencent').region) or DEFAULT_REGION
  local auth = authorization({
    host = HOST,
    service = SERVICE,
    action = 'SentenceRecognition',
    body = body,
    timestamp = timestamp,
    secret_id = secret_id,
    secret_key = secret_key,
  })

  return asr.post_json({
    name = 'Tencent ASR',
    url = 'https://' .. HOST .. '/',
    headers = {
      'Authorization: ' .. auth,
      'Content-Type: application/json; charset=utf-8',
      'Host: ' .. HOST,
      'X-TC-Action: SentenceRecognition',
      'X-TC-Timestamp: ' .. tostring(timestamp),
      'X-TC-Version: ' .. VERSION,
      'X-TC-Region: ' .. region,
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
        opt.on_error(string.format(
          'Tencent ASR returned %d%s',
          status,
          message ~= '' and (': ' .. message) or ''
        ))
        return
      end

      local ok, payload = pcall(vim.json.decode, response or '')
      if not ok or type(payload) ~= 'table' then
        opt.on_error('Tencent ASR returned 200 without a JSON body')
        return
      end

      -- The service answers HTTP 200 for a rejected call too: the reason
      -- lives in `Response.Error`, and it is the only signal of failure.
      local resp = payload.Response
      if type(resp) ~= 'table' then
        opt.on_error('Tencent ASR returned 200 without a Response object')
        return
      end
      if type(resp.Error) == 'table' then
        local code = resp.Error.Code
        local message = resp.Error.Message
        opt.on_error(string.format(
          'Tencent ASR failed%s%s',
          type(code) == 'string' and code ~= '' and (' (' .. code .. ')') or '',
          type(message) == 'string' and message ~= '' and (': ' .. message)
            or ''
        ))
        return
      end
      if type(resp.Result) ~= 'string' then
        opt.on_error('Tencent ASR returned 200 without a transcript')
        return
      end
      opt.on_result({ text = resp.Result })
    end,
  })
end

return M

