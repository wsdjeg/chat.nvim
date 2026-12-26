-- Coverage for lua/chat/asr/tencent.lua (Tencent Cloud speech recognition)
local lu = require('luaunit')
local config = require('chat.config')
local curl = require('chat.curl')
local tokens = require('chat.tokens')
local asr = require('chat.asr')
local engine = require('chat.asr.tencent')

--- Minimal mono / 16-bit PCM WAV of a given duration.
--- @param seconds number
--- @param rate integer|nil Sample rate (default 16000)
--- @return string
local function make_wav(seconds, rate)
  rate = rate or 16000
  local samples = math.floor(seconds * rate)
  local function u16(n)
    return string.char(n % 256, math.floor(n / 256) % 256)
  end
  local function u32(n)
    return string.char(
      n % 256,
      math.floor(n / 256) % 256,
      math.floor(n / 65536) % 256,
      math.floor(n / 16777216) % 256
    )
  end
  local data = string.rep('\0', samples * 2)
  return table.concat({
    'RIFF',
    u32(36 + #data),
    'WAVE',
    'fmt ',
    u32(16),
    u16(1), -- PCM
    u16(1), -- mono
    u32(rate),
    u32(rate * 2), -- byte rate
    u16(2),
    u16(16),
    'data',
    u32(#data),
    data,
  })
end

TestAsrTencent = {}

function TestAsrTencent:setUp()
  self.saved_api_key = config.config.api_key
  self.saved_asr = config.config.asr
  self.saved_is_available = curl.is_available
  self.saved_system = vim.system
  self.saved_read_audio = asr.read_audio
  config.config.api_key = {}
  config.config.asr = vim.deepcopy(self.saved_asr)
  config.config.asr.engines = {
    tencent = { secret_id = 'AKIDtest', secret_key = 'secret-test' },
  }
  curl.is_available = function()
    return true
  end
  tokens.reset()
  self.dir = vim.fn.tempname()
  vim.fn.mkdir(self.dir, 'p')
end

function TestAsrTencent:tearDown()
  config.config.api_key = self.saved_api_key
  config.config.asr = self.saved_asr
  curl.is_available = self.saved_is_available
  vim.system = self.saved_system
  asr.read_audio = self.saved_read_audio
  tokens.reset()
  pcall(vim.fn.delete, self.dir, 'rf')
end

--- Write `content` to a temp audio file and return its path.
--- @param name string
--- @param content string
--- @return string
function TestAsrTencent:write_audio(name, content)
  local path = self.dir .. '/' .. name
  local fd = assert(io.open(path, 'wb'))
  fd:write(content)
  fd:close()
  return path
end

--- Run `transcribe` with `vim.system` answering `stdout` immediately.
--- @param path string
--- @param stdout string
--- @param language string|nil
--- @return boolean started
--- @return string|nil err
--- @return table got `{ cmd, opts, result, error }`
function TestAsrTencent:transcribe_with(path, stdout, language)
  local got = {}
  vim.system = function(cmd, opts, cb)
    got.cmd = cmd
    got.opts = opts
    cb({ code = 0, stdout = stdout, stderr = '' })
    return {}
  end
  local started, err = engine.transcribe({
    path = path,
    language = language,
    timeout = 30,
    on_result = function(res)
      got.result = res
    end,
    on_error = function(e)
      got.error = e
    end,
  })
  if started then
    vim.wait(2000, function()
      return got.result ~= nil or got.error ~= nil
    end, 10)
  end
  return started, err, got
end

--- Value of one `Name: value` header inside a curl argv.
--- @param cmd string[]
--- @param name string
--- @return string|nil
function TestAsrTencent:header(cmd, name)
  for i, arg in ipairs(cmd) do
    if arg == '-H' then
      local value = cmd[i + 1]
      if value and value:sub(1, #name + 2) == name .. ': ' then
        return value:sub(#name + 3)
      end
    end
  end
  return nil
end

------------------------------------------------------------------- available

function TestAsrTencent:test_display_name()
  lu.assertEquals(engine.display_name, 'Tencent ASR')
end

function TestAsrTencent:test_available_requires_curl()
  curl.is_available = function()
    return false
  end
  local ok, reason = engine.available()
  lu.assertFalse(ok)
  lu.assertStrContains(reason, 'curl')
end

function TestAsrTencent:test_available_requires_credentials()
  config.config.asr.engines = {}
  local ok, reason = engine.available()
  lu.assertFalse(ok)
  lu.assertStrContains(reason, 'secret_id')
end

function TestAsrTencent:test_available_requires_both_credentials()
  config.config.asr.engines = { tencent = { secret_id = 'AKIDonly' } }
  local ok, reason = engine.available()
  lu.assertFalse(ok)
  lu.assertStrContains(reason, 'secret_key')
end

function TestAsrTencent:test_available_with_credentials()
  local ok, reason = engine.available()
  lu.assertTrue(ok)
  lu.assertNil(reason)
end

---------------------------------------------------------------------- crypto

function TestAsrTencent:test_hmac_sha256_matches_rfc4231()
  -- RFC 4231, Test Case 2
  lu.assertEquals(
    engine._hmac_sha256('Jefe', 'what do ya want for nothing?'),
    '5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843'
  )
  -- RFC 4231, Test Case 1: a 20-byte key of 0x0b
  lu.assertEquals(
    engine._hmac_sha256(string.rep('\11', 20), 'Hi There'),
    'b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7'
  )
end

function TestAsrTencent:test_hmac_sha256_long_key()
  -- A key longer than the 64-byte block is hashed first (RFC 4231 Case 6).
  local key = string.rep('\170', 131)
  lu.assertEquals(
    engine._hmac_sha256(
      key,
      'Test Using Larger Than Block-Size Key - Hash Key First'
    ),
    '60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54'
  )
end

function TestAsrTencent:test_canonical_request_matches_tencent_docs()
  -- The published TC3 example: the canonical request and the string to sign
  -- must match byte for byte, otherwise every request would sign a different
  -- payload than the one that gets sent.
  local payload = '{"Limit": 1, "Filters": [{"Values": ["\\u672a\\u547d\\u540d"], "Name": "instance-name"}]}'
  local canonical, string_to_sign, date, scope = engine._build_strings({
    host = 'cvm.tencentcloudapi.com',
    service = 'cvm',
    action = 'DescribeInstances',
    body = payload,
    timestamp = 1551113065,
  })
  lu.assertEquals(
    vim.fn.sha256(payload),
    '35e9c5b0e3ae67532d3c9f17ead6c90222632e5b1ff7f6e89887f1398934f064'
  )
  lu.assertEquals(
    canonical,
    table.concat({
      'POST',
      '/',
      '',
      'content-type:application/json; charset=utf-8',
      'host:cvm.tencentcloudapi.com',
      'x-tc-action:describeinstances',
      '',
      'content-type;host;x-tc-action',
      '35e9c5b0e3ae67532d3c9f17ead6c90222632e5b1ff7f6e89887f1398934f064',
    }, '\n')
  )
  lu.assertEquals(date, '2019-02-25')
  lu.assertEquals(scope, '2019-02-25/cvm/tc3_request')
  lu.assertEquals(
    string_to_sign,
    table.concat({
      'TC3-HMAC-SHA256',
      '1551113065',
      '2019-02-25/cvm/tc3_request',
      '7019a55be8395899b900fb5564e4200d984910f34794a27cb3fb7d10ff6a1e84',
    }, '\n')
  )
end

function TestAsrTencent:test_authorization_header_shape()
  local auth = engine._authorization({
    host = 'asr.tencentcloudapi.com',
    service = 'asr',
    action = 'SentenceRecognition',
    body = '{}',
    timestamp = 1551113065,
    secret_id = 'AKIDtest',
    secret_key = 'secret-test',
  })
  lu.assertStrContains(
    auth,
    'TC3-HMAC-SHA256 Credential=AKIDtest/2019-02-25/asr/tc3_request'
  )
  lu.assertStrContains(auth, 'SignedHeaders=content-type;host;x-tc-action')
  lu.assertStrContains(auth, 'Signature=')
  -- A 32-byte HMAC in lowercase hex.
  local signature = auth:match('Signature=(%x+)$')
  lu.assertNotNil(signature)
  lu.assertEquals(#signature, 64)
end

-------------------------------------------------------------------- request

function TestAsrTencent:test_transcribe_posts_signed_json()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"Response":{"Result":"你好","RequestId":"r-1"}}\n200',
    'zh'
  )
  lu.assertTrue(started)
  lu.assertNil(got.error)

  local cmd = got.cmd
  lu.assertEquals(cmd[#cmd], 'https://asr.tencentcloudapi.com/')
  lu.assertStrContains(
    self:header(cmd, 'Authorization'),
    'TC3-HMAC-SHA256 Credential=AKIDtest/'
  )
  lu.assertEquals(
    self:header(cmd, 'Content-Type'),
    'application/json; charset=utf-8'
  )
  lu.assertEquals(self:header(cmd, 'Host'), 'asr.tencentcloudapi.com')
  lu.assertEquals(self:header(cmd, 'X-TC-Action'), 'SentenceRecognition')
  lu.assertEquals(self:header(cmd, 'X-TC-Version'), '2019-06-14')
  lu.assertEquals(self:header(cmd, 'X-TC-Region'), 'ap-guangzhou')
  lu.assertNotNil(self:header(cmd, 'X-TC-Timestamp'))
  lu.assertTrue(vim.tbl_contains(cmd, '@-'))

  local body = vim.json.decode(got.opts.stdin)
  lu.assertEquals(body.EngSerViceType, '16k_zh')
  lu.assertEquals(body.SourceType, 1)
  lu.assertEquals(body.VoiceFormat, 'wav')
  lu.assertEquals(body.DataLen, #make_wav(1))
  lu.assertStrContains(body.Data, 'UklGR')
end

function TestAsrTencent:test_engine_type_follows_language()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"Response":{"Result":"hello","RequestId":"r-1"}}\n200',
    'en'
  )
  lu.assertTrue(started)
  lu.assertEquals(vim.json.decode(got.opts.stdin).EngSerViceType, '16k_en')
end

function TestAsrTencent:test_engine_type_override_from_config()
  config.config.asr.engines.tencent.engine_type = '16k_zh_dialect'
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"Response":{"Result":"ni","RequestId":"r-1"}}\n200',
    'zh'
  )
  lu.assertTrue(started)
  lu.assertEquals(
    vim.json.decode(got.opts.stdin).EngSerViceType,
    '16k_zh_dialect'
  )
end

function TestAsrTencent:test_region_override_from_config()
  config.config.asr.engines.tencent.region = 'ap-shanghai'
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"Response":{"Result":"hi","RequestId":"r-1"}}\n200'
  )
  lu.assertTrue(started)
  lu.assertEquals(self:header(got.cmd, 'X-TC-Region'), 'ap-shanghai')
end

--------------------------------------------------------------------- result

function TestAsrTencent:test_result_carries_text()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"Response":{"Result":"今天天气不错","RequestId":"r-1"}}\n200'
  )
  lu.assertTrue(started)
  lu.assertNil(got.error)
  lu.assertEquals(got.result.text, '今天天气不错')
end

function TestAsrTencent:test_empty_result_answers_empty_text()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"Response":{"Result":"","RequestId":"r-1"}}\n200'
  )
  lu.assertTrue(started)
  lu.assertEquals(got.result.text, '')
end

function TestAsrTencent:test_response_error_is_reported()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"Response":{"Error":{"Code":"AuthFailure.SignatureFailure","Message":"The provided credentials could not be validated."}}}\n200'
  )
  lu.assertTrue(started)
  lu.assertNil(got.result)
  lu.assertStrContains(got.error, 'AuthFailure.SignatureFailure')
  lu.assertStrContains(got.error, 'could not be validated')
end

function TestAsrTencent:test_200_without_result_is_an_error()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"Response":{"RequestId":"r-1"}}\n200'
  )
  lu.assertTrue(started)
  lu.assertNil(got.result)
  lu.assertStrContains(got.error, 'without a transcript')
end

function TestAsrTencent:test_200_without_response_object_is_an_error()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(path, '{}\n200')
  lu.assertTrue(started)
  lu.assertNil(got.result)
  lu.assertStrContains(got.error, 'Response')
end

function TestAsrTencent:test_non_200_reports_status_and_message()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"Response":{"Error":{"Code":"RequestLimitExceeded","Message":"too many requests"}}}\n429'
  )
  lu.assertTrue(started)
  lu.assertStrContains(got.error, '429')
  lu.assertStrContains(got.error, 'too many requests')
end

function TestAsrTencent:test_missing_status_is_an_error()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(path, '{"Response":{}}')
  lu.assertTrue(started)
  lu.assertStrContains(got.error, 'no HTTP status')
end

function TestAsrTencent:test_curl_failure_is_reported()
  local path = self:write_audio('voice.wav', make_wav(1))
  local got = {}
  vim.system = function(_, _, cb)
    cb({ code = 28, stdout = '', stderr = '' })
    return {}
  end
  local started = engine.transcribe({
    path = path,
    timeout = 30,
    on_error = function(e)
      got.error = e
    end,
  })
  lu.assertTrue(started)
  vim.wait(2000, function()
    return got.error ~= nil
  end, 10)
  lu.assertStrContains(got.error, 'exited with code 28')
  lu.assertStrContains(got.error, 'timeout')
end

---------------------------------------------------------------------- limits

function TestAsrTencent:test_over_base64_limit_is_refused_before_sending()
  -- 2.4 MiB raw becomes ~3.2 MB encoded, past the 3 MB ceiling.
  asr.read_audio = function()
    return string.rep('\0', 2400 * 1024)
  end
  local calls = 0
  vim.system = function()
    calls = calls + 1
    return {}
  end
  local started, err = engine.transcribe({
    path = self.dir .. '/big.wav',
    timeout = 30,
  })
  lu.assertFalse(started)
  lu.assertStrContains(err, '3 MB')
  lu.assertEquals(calls, 0)
end

function TestAsrTencent:test_over_duration_limit_is_refused_before_sending()
  -- 61 s at 8 kHz stays under the byte cap, so the duration check refuses it.
  local path = self:write_audio('long.wav', make_wav(61, 8000))
  local calls = 0
  vim.system = function()
    calls = calls + 1
    return {}
  end
  local started, err = engine.transcribe({ path = path, timeout = 30 })
  lu.assertFalse(started)
  lu.assertStrContains(err, '60')
  lu.assertEquals(calls, 0)
end

function TestAsrTencent:test_unreadable_file_is_refused()
  local started, err = engine.transcribe({
    path = self.dir .. '/missing.wav',
    timeout = 30,
  })
  lu.assertFalse(started)
  lu.assertStrContains(err, 'not readable')
end

function TestAsrTencent:test_missing_credentials_is_refused()
  config.config.asr.engines = {}
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, err = engine.transcribe({ path = path, timeout = 30 })
  lu.assertFalse(started)
  lu.assertStrContains(err, 'secret_id')
end

return TestAsrTencent

