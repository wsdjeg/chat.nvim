-- Coverage for lua/chat/asr/qwen.lua (Alibaba Cloud Bailian / DashScope engine)
local lu = require('luaunit')
local config = require('chat.config')
local curl = require('chat.curl')
local tokens = require('chat.tokens')
local asr = require('chat.asr')
local engine = require('chat.asr.qwen')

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

TestAsrQwen = {}

function TestAsrQwen:setUp()
  self.saved_api_key = config.config.api_key
  self.saved_asr = config.config.asr
  self.saved_is_available = curl.is_available
  self.saved_system = vim.system
  self.saved_read_audio = asr.read_audio
  config.config.api_key = { qwen = 'sk-test' }
  config.config.asr = vim.deepcopy(self.saved_asr)
  config.config.asr.engines = {}
  curl.is_available = function()
    return true
  end
  tokens.reset()
  self.dir = vim.fn.tempname()
  vim.fn.mkdir(self.dir, 'p')
end

function TestAsrQwen:tearDown()
  config.config.api_key = self.saved_api_key
  config.config.asr = self.saved_asr
  curl.is_available = self.saved_is_available
  vim.system = self.saved_system
  asr.read_audio = self.saved_read_audio
  tokens.reset()
  pcall(vim.fn.delete, self.dir, 'rf')
end

--- Write `content` to a temp audio file and return its path.
--- @param name string File name inside the test directory
--- @param content string
--- @return string
function TestAsrQwen:write_audio(name, content)
  local path = self.dir .. '/' .. name
  local fd = assert(io.open(path, 'wb'))
  fd:write(content)
  fd:close()
  return path
end

--- Run `transcribe` with `vim.system` answering `stdout` immediately.
---
--- The engine hands its answer to the main loop (`vim.schedule`), so the wait
--- below is what makes `got.result` / `got.error` visible to the test.
--- @param path string Audio file to hand the engine
--- @param stdout string What curl would print
--- @param language string|nil Language to pass
--- @return boolean started
--- @return string|nil err
--- @return table got `{ cmd, opts, result, error }`
function TestAsrQwen:transcribe_with(path, stdout, language)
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

function TestAsrQwen:test_display_name()
  lu.assertEquals(engine.display_name, 'Qwen ASR')
end

function TestAsrQwen:test_available_requires_curl()
  curl.is_available = function()
    return false
  end
  local ok, reason = engine.available()
  lu.assertFalse(ok)
  lu.assertStrContains(reason, 'curl')
end

function TestAsrQwen:test_available_requires_api_key()
  config.config.api_key = {}
  local ok, reason = engine.available()
  lu.assertFalse(ok)
  lu.assertStrContains(reason, 'api_key.qwen')
end

function TestAsrQwen:test_available_with_curl_and_key()
  local ok, reason = engine.available()
  lu.assertTrue(ok)
  lu.assertNil(reason)
end

function TestAsrQwen:test_available_with_aliyuncs_key()
  config.config.api_key = { aliyuncs = 'sk-bailian' }
  local ok = engine.available()
  lu.assertTrue(ok)
end

-------------------------------------------------------------------- request

function TestAsrQwen:test_transcribe_posts_input_audio_data_uri()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"choices":[{"message":{"content":"你好"}}]}\n200',
    'zh'
  )
  lu.assertTrue(started)
  lu.assertNil(got.error)

  local cmd = got.cmd
  lu.assertTrue(vim.tbl_contains(
    cmd,
    'https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions'
  ))
  lu.assertTrue(vim.tbl_contains(cmd, 'Authorization: Bearer sk-test'))
  lu.assertTrue(vim.tbl_contains(cmd, '-d'))
  lu.assertTrue(vim.tbl_contains(cmd, '@-'))
  lu.assertTrue(vim.tbl_contains(cmd, '\n%{http_code}'))

  -- The JSON body travels on stdin so the Base64 payload never shows up in
  -- argv; assert on what was handed to the process.
  local body = got.opts and got.opts.stdin
  lu.assertNotNil(body)
  local decoded = vim.json.decode(body)
  lu.assertEquals(decoded.model, 'qwen3-asr-flash')
  lu.assertEquals(decoded.stream, false)
  local block = decoded.messages[1].content[1]
  lu.assertEquals(block.type, 'input_audio')
  lu.assertStrContains(block.input_audio.data, 'data:audio/wav;base64,')
  lu.assertEquals(decoded.asr_options.language, 'zh')
  lu.assertEquals(decoded.asr_options.enable_itn, false)
end

function TestAsrQwen:test_transcribe_omits_language_when_absent()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"choices":[{"message":{"content":"hi"}}]}\n200'
  )
  lu.assertTrue(started)
  local body = vim.json.decode(got.opts.stdin)
  -- Leave the choice to the model when nothing was requested.
  lu.assertNil(body.asr_options.language)
end

function TestAsrQwen:test_model_override_from_engine_config()
  config.config.asr.engines = { qwen = { model = 'qwen3-asr-flash-latest' } }
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"choices":[{"message":{"content":"hi"}}]}\n200'
  )
  lu.assertTrue(started)
  lu.assertEquals(
    vim.json.decode(got.opts.stdin).model,
    'qwen3-asr-flash-latest'
  )
end

function TestAsrQwen:test_media_type_follows_extension()
  local path = self:write_audio('voice.ogg', 'OggS' .. string.rep('\0', 64))
  local started, _, got = self:transcribe_with(
    path,
    '{"choices":[{"message":{"content":"hi"}}]}\n200'
  )
  lu.assertTrue(started)
  local block = vim.json.decode(got.opts.stdin).messages[1].content[1]
  lu.assertStrContains(block.input_audio.data, 'data:audio/ogg;base64,')
end

--------------------------------------------------------------------- result

function TestAsrQwen:test_result_carries_text_and_language()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"choices":[{"message":{"content":"你好世界","annotations":[{"type":"audio_info","language":"zh","emotion":"neutral"}]}}]}\n200'
  )
  lu.assertTrue(started)
  lu.assertNil(got.error)
  lu.assertEquals(got.result.text, '你好世界')
  lu.assertEquals(got.result.language, 'zh')
end

function TestAsrQwen:test_silence_answers_empty_text()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"choices":[{"message":{"content":""}}]}\n200'
  )
  lu.assertTrue(started)
  lu.assertEquals(got.result.text, '')
end

function TestAsrQwen:test_200_without_content_is_an_error()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(path, '{"choices":[]}\n200')
  lu.assertTrue(started)
  lu.assertNil(got.result)
  lu.assertStrContains(got.error, 'without a transcript')
end

function TestAsrQwen:test_non_200_reports_status_and_message()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"error":{"message":"Invalid API key"}}\n401'
  )
  lu.assertTrue(started)
  lu.assertNil(got.result)
  lu.assertStrContains(got.error, '401')
  lu.assertStrContains(got.error, 'Invalid API key')
end

function TestAsrQwen:test_missing_status_is_an_error()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(path, '{"choices":[]}')
  lu.assertTrue(started)
  lu.assertStrContains(got.error, 'no HTTP status')
end

---------------------------------------------------------------------- errors

function TestAsrQwen:test_rate_limit_cools_the_key_down()
  config.config.api_key = { qwen = { 'k1', 'k2' } }
  tokens.reset()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started = self:transcribe_with(
    path,
    '{"error":{"message":"rate limit exceeded"}}\n429'
  )
  lu.assertTrue(started)
  local key = tokens.next('qwen')
  lu.assertEquals(key, 'k2')
end

function TestAsrQwen:test_bad_request_does_not_cool_the_key_down()
  config.config.api_key = { qwen = { 'k1', 'k2' } }
  tokens.reset()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started = self:transcribe_with(
    path,
    '{"error":{"message":"invalid audio"}}\n400'
  )
  lu.assertTrue(started)
  local key = tokens.next('qwen')
  lu.assertEquals(key, 'k2')
end

function TestAsrQwen:test_curl_failure_is_reported()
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

function TestAsrQwen:test_over_base64_limit_is_refused_before_sending()
  -- 8 MiB raw becomes ~10.7 MB encoded, past the 10 MB ceiling.
  asr.read_audio = function()
    return string.rep('\0', 8 * 1024 * 1024)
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
  lu.assertStrContains(err, '10 MB')
  lu.assertEquals(calls, 0)
end

function TestAsrQwen:test_over_duration_limit_is_refused_before_sending()
  -- 301 s at 8 kHz stays under the 10 MB byte cap, so the duration check is
  -- what refuses the file; 16 kHz would trip the byte limit first.
  local path = self:write_audio('long.wav', make_wav(301, 8000))
  local calls = 0
  vim.system = function()
    calls = calls + 1
    return {}
  end
  local started, err = engine.transcribe({ path = path, timeout = 30 })
  lu.assertFalse(started)
  lu.assertStrContains(err, '300')
  lu.assertEquals(calls, 0)
end

function TestAsrQwen:test_unreadable_file_is_refused()
  local started, err = engine.transcribe({
    path = self.dir .. '/missing.wav',
    timeout = 30,
  })
  lu.assertFalse(started)
  lu.assertStrContains(err, 'not readable')
end

function TestAsrQwen:test_missing_api_key_is_refused()
  config.config.api_key = {}
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, err = engine.transcribe({ path = path, timeout = 30 })
  lu.assertFalse(started)
  lu.assertStrContains(err, 'api_key.qwen')
end

return TestAsrQwen

