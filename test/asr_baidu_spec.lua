-- Coverage for lua/chat/asr/baidu.lua (Baidu Qianfan short-speech engine)
local lu = require('luaunit')
local config = require('chat.config')
local curl = require('chat.curl')
local tokens = require('chat.tokens')
local engine = require('chat.asr.baidu')

--- Minimal mono / 16-bit PCM WAV of a given duration.
--- @param seconds number
--- @param rate integer|nil Sample rate (default 16000)
--- @param channels integer|nil Channel count (default 1)
--- @return string
local function make_wav(seconds, rate, channels)
  rate = rate or 16000
  channels = channels or 1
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
  local data = string.rep('\0', samples * 2 * channels)
  local byte_rate = rate * channels * 2
  return table.concat({
    'RIFF',
    u32(36 + #data),
    'WAVE',
    'fmt ',
    u32(16),
    u16(1), -- PCM
    u16(channels),
    u32(rate),
    u32(byte_rate),
    u16(channels * 2),
    u16(16),
    'data',
    u32(#data),
    data,
  })
end

TestAsrBaidu = {}

function TestAsrBaidu:setUp()
  self.saved_api_key = config.config.api_key
  self.saved_asr = config.config.asr
  self.saved_is_available = curl.is_available
  self.saved_system = vim.system
  config.config.api_key = { baidu = 'bce-key' }
  config.config.asr = vim.deepcopy(self.saved_asr)
  config.config.asr.engines = {}
  curl.is_available = function()
    return true
  end
  tokens.reset()
  self.dir = vim.fn.tempname()
  vim.fn.mkdir(self.dir, 'p')
end

function TestAsrBaidu:tearDown()
  config.config.api_key = self.saved_api_key
  config.config.asr = self.saved_asr
  curl.is_available = self.saved_is_available
  vim.system = self.saved_system
  tokens.reset()
  pcall(vim.fn.delete, self.dir, 'rf')
end

--- Write `content` to a temp audio file and return its path.
--- @param name string
--- @param content string
--- @return string
function TestAsrBaidu:write_audio(name, content)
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
function TestAsrBaidu:transcribe_with(path, stdout, language)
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

------------------------------------------------------------------- available

function TestAsrBaidu:test_display_name()
  lu.assertEquals(engine.display_name, 'Baidu ASR')
end

function TestAsrBaidu:test_available_requires_curl()
  curl.is_available = function()
    return false
  end
  local ok, reason = engine.available()
  lu.assertFalse(ok)
  lu.assertStrContains(reason, 'curl')
end

function TestAsrBaidu:test_available_requires_api_key()
  config.config.api_key = {}
  local ok, reason = engine.available()
  lu.assertFalse(ok)
  lu.assertStrContains(reason, 'api_key.baidu')
end

function TestAsrBaidu:test_available_with_curl_and_key()
  local ok, reason = engine.available()
  lu.assertTrue(ok)
  lu.assertNil(reason)
end

-------------------------------------------------------------------- request

function TestAsrBaidu:test_transcribe_posts_base64_speech()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"err_no":0,"err_msg":"success.","sn":"x","result":["北京天气"]}\n200',
    'zh'
  )
  lu.assertTrue(started)
  lu.assertNil(got.error)

  local cmd = got.cmd
  lu.assertTrue(vim.tbl_contains(cmd, 'https://vop.baidu.com/server_api'))
  lu.assertTrue(vim.tbl_contains(cmd, 'Authorization: Bearer bce-key'))
  lu.assertTrue(vim.tbl_contains(cmd, '@-'))
  lu.assertTrue(vim.tbl_contains(cmd, '\n%{http_code}'))

  -- The JSON body travels on stdin so the Base64 audio never shows up in
  -- argv.
  local body = vim.json.decode(got.opts.stdin)
  lu.assertEquals(body.format, 'wav')
  lu.assertEquals(body.rate, 16000)
  lu.assertEquals(body.channel, 1)
  lu.assertEquals(body.dev_pid, 1537)
  lu.assertEquals(body.len, #make_wav(1))
  lu.assertStrContains(body.speech, 'UklGR')
end

function TestAsrBaidu:test_dev_pid_follows_language()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"err_no":0,"result":["hello"]}\n200',
    'en'
  )
  lu.assertTrue(started)
  lu.assertEquals(vim.json.decode(got.opts.stdin).dev_pid, 1737)
end

function TestAsrBaidu:test_dev_pid_override_from_engine_config()
  config.config.asr.engines = { baidu = { dev_pid = 1837 } }
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"err_no":0,"result":["hi"]}\n200',
    'zh'
  )
  lu.assertTrue(started)
  lu.assertEquals(vim.json.decode(got.opts.stdin).dev_pid, 1837)
end

function TestAsrBaidu:test_rate_reflects_sample_rate()
  local path = self:write_audio('voice.wav', make_wav(1, 8000))
  local started, _, got = self:transcribe_with(
    path,
    '{"err_no":0,"result":["hi"]}\n200',
    'zh'
  )
  lu.assertTrue(started)
  lu.assertEquals(vim.json.decode(got.opts.stdin).rate, 8000)
end

--------------------------------------------------------------------- result

function TestAsrBaidu:test_result_joins_recognised_utterances()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"err_no":0,"err_msg":"success.","sn":"x","result":["今天天气不错","适合出门"]}\n200'
  )
  lu.assertTrue(started)
  lu.assertNil(got.error)
  lu.assertEquals(got.result.text, '今天天气不错适合出门')
end

function TestAsrBaidu:test_empty_result_answers_empty_text()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"err_no":0,"err_msg":"success.","result":[]}\n200'
  )
  lu.assertTrue(started)
  lu.assertEquals(got.result.text, '')
end

function TestAsrBaidu:test_200_with_err_no_is_an_error()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"err_no":3302,"err_msg":"Authentication failed.","sn":"x"}\n200'
  )
  lu.assertTrue(started)
  lu.assertNil(got.result)
  lu.assertStrContains(got.error, '3302')
  lu.assertStrContains(got.error, 'Authentication failed.')
end

function TestAsrBaidu:test_200_without_result_is_an_error()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"err_no":0,"err_msg":"success."}\n200'
  )
  lu.assertTrue(started)
  lu.assertNil(got.result)
  lu.assertStrContains(got.error, 'without a transcript')
end

function TestAsrBaidu:test_non_200_reports_status_and_message()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"error":{"message":"Invalid API Key"}}\n401'
  )
  lu.assertTrue(started)
  lu.assertStrContains(got.error, '401')
  lu.assertStrContains(got.error, 'Invalid API Key')
end

function TestAsrBaidu:test_missing_status_is_an_error()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(path, '{"err_no":0}')
  lu.assertTrue(started)
  lu.assertStrContains(got.error, 'no HTTP status')
end

---------------------------------------------------------------------- errors

function TestAsrBaidu:test_rate_limit_cools_the_key_down()
  config.config.api_key = { baidu = { 'k1', 'k2' } }
  tokens.reset()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started = self:transcribe_with(
    path,
    '{"err_no":3305,"err_msg":"Open api daily request limit reached"}\n200'
  )
  lu.assertTrue(started)
  local key = tokens.next('baidu')
  lu.assertEquals(key, 'k2')
end

function TestAsrBaidu:test_bad_input_does_not_cool_the_key_down()
  config.config.api_key = { baidu = { 'k1', 'k2' } }
  tokens.reset()
  local path = self:write_audio('voice.wav', make_wav(1))
  -- 3300 = invalid parameter: the caller's problem, not the key's.
  local started = self:transcribe_with(
    path,
    '{"err_no":3300,"err_msg":"Invalid parameter"}\n200'
  )
  lu.assertTrue(started)
  local key = tokens.next('baidu')
  lu.assertEquals(key, 'k2')
end

function TestAsrBaidu:test_curl_failure_is_reported()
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

function TestAsrBaidu:test_over_duration_limit_is_refused_before_sending()
  local path = self:write_audio('long.wav', make_wav(61))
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

function TestAsrBaidu:test_stereo_is_refused_before_sending()
  local path = self:write_audio('stereo.wav', make_wav(1, 16000, 2))
  local calls = 0
  vim.system = function()
    calls = calls + 1
    return {}
  end
  local started, err = engine.transcribe({ path = path, timeout = 30 })
  lu.assertFalse(started)
  lu.assertStrContains(err, 'mono')
  lu.assertEquals(calls, 0)
end

function TestAsrBaidu:test_unsupported_sample_rate_is_refused()
  local path = self:write_audio('cd.wav', make_wav(1, 44100))
  local started, err = engine.transcribe({ path = path, timeout = 30 })
  lu.assertFalse(started)
  lu.assertStrContains(err, '16000')
end

function TestAsrBaidu:test_non_wav_is_passed_through()
  local path = self:write_audio('voice.ogg', 'OggS' .. string.rep('\0', 64))
  local started, _, got = self:transcribe_with(
    path,
    '{"err_no":0,"result":["hi"]}\n200'
  )
  lu.assertTrue(started)
  lu.assertEquals(got.result.text, 'hi')
  -- No container to read: the request falls back to the service defaults.
  lu.assertEquals(vim.json.decode(got.opts.stdin).rate, 16000)
end

function TestAsrBaidu:test_unreadable_file_is_refused()
  local started, err = engine.transcribe({
    path = self.dir .. '/missing.wav',
    timeout = 30,
  })
  lu.assertFalse(started)
  lu.assertStrContains(err, 'not readable')
end

function TestAsrBaidu:test_missing_api_key_is_refused()
  config.config.api_key = {}
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, err = engine.transcribe({ path = path, timeout = 30 })
  lu.assertFalse(started)
  lu.assertStrContains(err, 'api_key.baidu')
end

return TestAsrBaidu

