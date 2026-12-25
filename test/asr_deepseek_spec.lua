-- Coverage for lua/chat/asr/deepseek.lua (DeepSeek speech-to-text engine)
local lu = require('luaunit')
local config = require('chat.config')
local curl = require('chat.curl')
local tokens = require('chat.tokens')
local engine = require('chat.asr.deepseek')

--- Minimal 16 kHz / mono / 16-bit PCM WAV of a given duration.
--- @param seconds number
--- @return string
local function make_wav(seconds)
  local samples = math.floor(seconds * 16000)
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
    u32(16000),
    u32(32000), -- byte rate
    u16(2),
    u16(16),
    'data',
    u32(#data),
    data,
  })
end

TestAsrDeepseek = {}

function TestAsrDeepseek:setUp()
  self.saved_api_key = config.config.api_key
  self.saved_is_available = curl.is_available
  self.saved_system = vim.system
  self.saved_getfsize = vim.fn.getfsize
  config.config.api_key = { deepseek = 'sk-test' }
  curl.is_available = function()
    return true
  end
  tokens.reset()
  self.dir = vim.fn.tempname()
  vim.fn.mkdir(self.dir, 'p')
  self.wav = self.dir .. '/voice.wav'
  vim.fn.writefile({}, self.wav)
end

function TestAsrDeepseek:tearDown()
  config.config.api_key = self.saved_api_key
  curl.is_available = self.saved_is_available
  vim.system = self.saved_system
  vim.fn.getfsize = self.saved_getfsize
  tokens.reset()
  pcall(vim.fn.delete, self.dir, 'rf')
end

--- Write `content` to a temp audio file and return its path.
--- @param name string File name inside the test directory
--- @param content string
--- @return string
function TestAsrDeepseek:write_audio(name, content)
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
--- @return boolean started
--- @return string|nil err
--- @return table got `{ cmd, result, error }`
function TestAsrDeepseek:transcribe_with(path, stdout)
  local got = {}
  vim.system = function(cmd, _, cb)
    got.cmd = cmd
    cb({ code = 0, stdout = stdout, stderr = '' })
    return {}
  end
  local started, err = engine.transcribe({
    path = path,
    language = 'zh',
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

function TestAsrDeepseek:test_display_name()
  lu.assertEquals(engine.display_name, 'DeepSeek')
end

function TestAsrDeepseek:test_available_requires_curl()
  curl.is_available = function()
    return false
  end
  local ok, reason = engine.available()
  lu.assertFalse(ok)
  lu.assertStrContains(reason, 'curl')
end

function TestAsrDeepseek:test_available_requires_api_key()
  config.config.api_key = {}
  local ok, reason = engine.available()
  lu.assertFalse(ok)
  lu.assertStrContains(reason, 'api_key.deepseek')
end

function TestAsrDeepseek:test_available_with_curl_and_key()
  local ok, reason = engine.available()
  lu.assertTrue(ok)
  lu.assertNil(reason)
end

-------------------------------------------------------------------- request

function TestAsrDeepseek:test_transcribe_uploads_file_as_multipart()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"request_id":"r","text":"hello","duration_ms":1000}\n200'
  )
  lu.assertTrue(started)

  -- `-F file=@"<path>"`: curl's form parser splits on `,` and `;`, so the file
  -- name is quoted to keep it one value.
  local form_args = {}
  for i, arg in ipairs(got.cmd) do
    if arg == '-F' then
      table.insert(form_args, got.cmd[i + 1])
    end
  end
  lu.assertEquals(form_args, { 'file=@' .. '"' .. path .. '"' })

  lu.assertTrue(vim.tbl_contains(got.cmd, 'https://api.deepseek.com/v1/tools/asr'))
  lu.assertTrue(vim.tbl_contains(got.cmd, 'Authorization: Bearer sk-test'))
  -- the HTTP status must survive into stdout so a non-2xx body can be parsed
  lu.assertTrue(vim.tbl_contains(got.cmd, '\n%{http_code}'))
end

function TestAsrDeepseek:test_transcribe_quotes_commas_in_path()
  -- A recording named `voice, 2.wav` must stay one form value.
  local path = self:write_audio('voice, 2.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"text":"hi"}\n200'
  )
  lu.assertTrue(started)
  local form_value
  for i, arg in ipairs(got.cmd) do
    if arg == '-F' then
      form_value = got.cmd[i + 1]
    end
  end
  lu.assertStrContains(form_value, '"')
  lu.assertStrContains(form_value, 'voice, 2.wav')
end

---------------------------------------------------------------------- result

function TestAsrDeepseek:test_result_carries_text()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"request_id":"r","text":"你好世界","duration_ms":1000}\n200'
  )
  lu.assertTrue(started)
  lu.assertNil(got.error)
  lu.assertNotNil(got.result)
  lu.assertEquals(got.result.text, '你好世界')
end

function TestAsrDeepseek:test_silence_answers_empty_text()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"request_id":"r","text":"","duration_ms":1000}\n200'
  )
  lu.assertTrue(started)
  lu.assertEquals(got.result.text, '')
end

function TestAsrDeepseek:test_200_without_text_is_an_error()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(path, '{"request_id":"r"}\n200')
  lu.assertTrue(started)
  lu.assertNil(got.result)
  lu.assertStrContains(got.error, 'without a transcript')
end

function TestAsrDeepseek:test_missing_status_is_an_error()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(path, '{"text":"hello"}')
  lu.assertTrue(started)
  lu.assertNil(got.result)
  lu.assertStrContains(got.error, 'no HTTP status')
end

---------------------------------------------------------------------- errors

function TestAsrDeepseek:test_400_reports_status_and_message()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"error":{"message":"audio is not a supported container"}}\n400'
  )
  lu.assertTrue(started)
  lu.assertNil(got.result)
  lu.assertStrContains(got.error, '400')
  lu.assertStrContains(got.error, 'audio is not a supported container')
end

function TestAsrDeepseek:test_413_reports_status_without_body()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(path, '\n413')
  lu.assertTrue(started)
  lu.assertStrContains(got.error, '413')
end

function TestAsrDeepseek:test_non_json_error_body_is_kept()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(path, '<html>gateway</html>\n502')
  lu.assertTrue(started)
  lu.assertStrContains(got.error, '502')
  lu.assertStrContains(got.error, '<html>gateway</html>')
end

function TestAsrDeepseek:test_rate_limit_cools_the_key_down()
  config.config.api_key = { deepseek = { 'k1', 'k2' } }
  tokens.reset()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started, _, got = self:transcribe_with(
    path,
    '{"error":{"message":"too many requests in progress"}}\n429'
  )
  lu.assertTrue(started)
  lu.assertStrContains(got.error, '429')
  -- The failed key is put on cooldown, so the next request rotates to k2
  -- instead of going back to the same key.
  local key = tokens.next('deepseek')
  lu.assertEquals(key, 'k2')
end

function TestAsrDeepseek:test_bad_request_does_not_cool_the_key_down()
  config.config.api_key = { deepseek = { 'k1', 'k2' } }
  tokens.reset()
  local path = self:write_audio('voice.wav', make_wav(1))
  local started = self:transcribe_with(path, '{"error":"bad audio"}\n400')
  lu.assertTrue(started)
  -- A malformed request is the caller's problem: the key stays usable.
  local key = tokens.next('deepseek')
  lu.assertEquals(key, 'k2')
  lu.assertNotNil(config.config.api_key.deepseek)
end

function TestAsrDeepseek:test_curl_failure_is_reported()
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
  -- run_cli reports a bare exit code; the engine adds curl's own reason so
  -- the 503 body says what happened, not just "code 28".
  lu.assertStrContains(got.error, 'exited with code 28')
  lu.assertStrContains(got.error, 'timeout')
end

function TestAsrDeepseek:test_curl_failure_without_known_code()
  -- An exit code curl.lua has no mapping for stays a plain message: no
  -- bogus explanation is invented for it.
  local path = self:write_audio('voice.wav', make_wav(1))
  local got = {}
  vim.system = function(_, _, cb)
    cb({ code = 3, stdout = '', stderr = '' })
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
  lu.assertStrContains(got.error, 'exited with code 3')
end

---------------------------------------------------------------------- limits

function TestAsrDeepseek:test_over_byte_limit_is_refused_before_sending()
  local path = self:write_audio('voice.wav', make_wav(1))
  vim.fn.getfsize = function()
    return 9 * 1024 * 1024
  end
  local calls = 0
  vim.system = function()
    calls = calls + 1
    return {}
  end
  local started, err = engine.transcribe({ path = path, timeout = 30 })
  lu.assertFalse(started)
  lu.assertStrContains(err, '8 MiB')
  lu.assertEquals(calls, 0)
end

function TestAsrDeepseek:test_over_duration_limit_is_refused_before_sending()
  -- 130 s: over DeepSeek's 120 s ceiling, still well under the 8 MiB cap.
  local path = self:write_audio('long.wav', make_wav(130))
  local calls = 0
  vim.system = function()
    calls = calls + 1
    return {}
  end
  local started, err = engine.transcribe({ path = path, timeout = 30 })
  lu.assertFalse(started)
  lu.assertStrContains(err, '120')
  lu.assertEquals(calls, 0)
end

function TestAsrDeepseek:test_unreadable_file_is_refused()
  local started, err = engine.transcribe({
    path = self.dir .. '/missing.wav',
    timeout = 30,
  })
  lu.assertFalse(started)
  lu.assertStrContains(err, 'not readable')
end

function TestAsrDeepseek:test_non_wav_is_passed_through()
  -- Ogg Opus is accepted by the service and has no WAV container to read, so
  -- the duration check leaves that judgement to the service.
  local path = self:write_audio('voice.ogg', 'OggS' .. string.rep('\0', 64))
  local started, _, got = self:transcribe_with(path, '{"text":"hi"}\n200')
  lu.assertTrue(started)
  lu.assertEquals(got.result.text, 'hi')
end

return TestAsrDeepseek

