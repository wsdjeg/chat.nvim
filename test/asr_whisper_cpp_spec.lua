-- Coverage for lua/chat/asr/whisper_cpp.lua (local whisper.cpp CLI engine)
local lu = require('luaunit')
local config = require('chat.config')
local asr = require('chat.asr')
local engine = require('chat.asr.whisper_cpp')

TestAsrWhisperCpp = {}

function TestAsrWhisperCpp:setUp()
  self.saved_asr = config.config.asr
  self.saved_system = vim.system
  self.saved_exepath = vim.fn.exepath
  self.saved_expand = vim.fn.expand
  self.saved_filereadable = vim.fn.filereadable
  config.config.asr = vim.deepcopy(self.saved_asr)
  config.config.asr.engine = 'whisper_cpp'
  config.config.asr.model = ''
  config.config.asr.engines = { whisper_cpp = { bin = 'whisper-cli' } }
  self.dir = vim.fn.tempname()
  vim.fn.mkdir(self.dir, 'p')
  self.model_path = self.dir .. '/ggml-base.bin'
  vim.fn.writefile({ 'model' }, self.model_path)
end

function TestAsrWhisperCpp:tearDown()
  config.config.asr = self.saved_asr
  vim.system = self.saved_system
  vim.fn.exepath = self.saved_exepath
  vim.fn.expand = self.saved_expand
  vim.fn.filereadable = self.saved_filereadable
  pcall(vim.fn.delete, self.dir, 'rf')
end

--- Point `asr.model` at the temp model file and pretend the binary is there.
function TestAsrWhisperCpp:ready()
  config.config.asr.model = self.model_path
  vim.fn.exepath = function(name)
    return name == 'whisper-cli' and '/usr/bin/whisper-cli' or ''
  end
end

--- Compare two paths after separator normalization: `expand()` rewrites `/`
--- to `\` on Windows, so the argv carries native separators there.
--- @param expected string
--- @param actual string
function TestAsrWhisperCpp:assertSamePath(expected, actual)
  lu.assertEquals(vim.fs.normalize(actual), vim.fs.normalize(expected))
end

--- Transcribe with `vim.system` answering `stdout` once.
--- @param path string Audio file handed to the engine
--- @param stdout string What the binary prints
--- @param language string|nil Language the request asked for
--- @param code integer|nil Exit code (default 0)
--- @return boolean started
--- @return string|nil err
--- @return table got `{ cmd, result, error }`
function TestAsrWhisperCpp:transcribe_with(path, stdout, language, code)
  local got = {}
  vim.system = function(cmd, opts, cb)
    got.cmd = cmd
    got.opts = opts
    cb({ code = code or 0, stdout = stdout, stderr = '' })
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

function TestAsrWhisperCpp:test_display_name()
  lu.assertEquals(engine.display_name, 'whisper.cpp')
end

function TestAsrWhisperCpp:test_available_with_binary_and_model()
  self:ready()
  local ok, reason = engine.available()
  lu.assertTrue(ok)
  lu.assertNil(reason)
end

function TestAsrWhisperCpp:test_available_requires_binary()
  self:ready()
  vim.fn.exepath = function()
    return ''
  end
  local ok, reason = engine.available()
  lu.assertFalse(ok)
  lu.assertStrContains(reason, 'whisper-cli')
  lu.assertStrContains(reason, 'PATH')
end

function TestAsrWhisperCpp:test_available_requires_model_configured()
  self:ready()
  config.config.asr.model = ''
  local ok, reason = engine.available()
  lu.assertFalse(ok)
  lu.assertStrContains(reason, 'asr.model')
end

function TestAsrWhisperCpp:test_available_requires_model_readable()
  self:ready()
  config.config.asr.model = self.dir .. '/missing.bin'
  local ok, reason = engine.available()
  lu.assertFalse(ok)
  lu.assertStrContains(reason, 'missing.bin')
end

function TestAsrWhisperCpp:test_bin_override_from_engine_config()
  self:ready()
  config.config.asr.engines = { whisper_cpp = { bin = '/opt/bin/whisper-cli' } }
  local asked
  vim.fn.exepath = function(name)
    asked = name
    return '/opt/bin/whisper-cli'
  end
  local ok = engine.available()
  lu.assertTrue(ok)
  lu.assertEquals(asked, '/opt/bin/whisper-cli')
end

function TestAsrWhisperCpp:test_model_override_from_engine_config()
  self:ready()
  local override = self.dir .. '/ggml-small.bin'
  vim.fn.writefile({ 'model' }, override)
  config.config.asr.engines = {
    whisper_cpp = { bin = 'whisper-cli', model = override },
  }
  local ok = engine.available()
  lu.assertTrue(ok)
  self:assertSamePath(override, engine.build_command({ path = 'a.wav' })[3])
end

---------------------------------------------------------------- build_command

function TestAsrWhisperCpp:test_build_command_shape()
  self:ready()
  local argv = engine.build_command({ path = '/tmp/a.wav', language = 'zh' })
  lu.assertEquals(argv[1], 'whisper-cli')
  lu.assertEquals(argv[2], '-m')
  self:assertSamePath(self.model_path, argv[3])
  lu.assertEquals(argv[4], '-f')
  lu.assertEquals(argv[5], '/tmp/a.wav')
  lu.assertEquals(argv[6], '-l')
  lu.assertEquals(argv[7], 'zh')
  lu.assertTrue(vim.tbl_contains(argv, '-nt'))
  lu.assertTrue(vim.tbl_contains(argv, '-np'))
end

function TestAsrWhisperCpp:test_build_command_defaults_language_to_auto()
  self:ready()
  local argv = engine.build_command({ path = '/tmp/a.wav' })
  lu.assertEquals(argv[7], 'auto')
  argv = engine.build_command({ path = '/tmp/a.wav', language = '' })
  lu.assertEquals(argv[7], 'auto')
end

-------------------------------------------------------------------- transcribe

function TestAsrWhisperCpp:test_transcribe_joins_stdout_lines()
  self:ready()
  local started, _, got = self:transcribe_with(
    self.dir .. '/a.wav',
    'hello world\n\n  second line  \n',
    'zh'
  )
  lu.assertTrue(started)
  lu.assertNil(got.error)
  lu.assertNotNil(got.result)
  lu.assertEquals(got.result.text, 'hello world second line')
  lu.assertEquals(got.result.language, 'zh')
end

function TestAsrWhisperCpp:test_transcribe_silence_answers_empty_text()
  self:ready()
  local started, _, got = self:transcribe_with(
    self.dir .. '/a.wav',
    '\n \n',
    'zh'
  )
  lu.assertTrue(started)
  lu.assertEquals(got.result.text, '')
end

function TestAsrWhisperCpp:test_transcribe_passes_timeout_to_vim_system()
  self:ready()
  local started, _, got = self:transcribe_with(self.dir .. '/a.wav', 'hi', 'zh')
  lu.assertTrue(started)
  lu.assertEquals(got.opts.timeout, 30 * 1000)
  lu.assertTrue(got.opts.text)
end

function TestAsrWhisperCpp:test_transcribe_reports_non_zero_exit()
  self:ready()
  local started, _, got = self:transcribe_with(
    self.dir .. '/a.wav',
    '',
    'zh',
    1
  )
  lu.assertTrue(started)
  lu.assertNil(got.result)
  lu.assertStrContains(got.error, 'whisper-cli')
  lu.assertStrContains(got.error, 'exited with code 1')
end

function TestAsrWhisperCpp:test_transcribe_reports_timeout()
  self:ready()
  local started, _, got = self:transcribe_with(
    self.dir .. '/a.wav',
    '',
    'zh',
    124
  )
  lu.assertTrue(started)
  lu.assertStrContains(got.error, 'timed out')
end

function TestAsrWhisperCpp:test_not_started_is_reported_through_the_return_value()
  self:ready()
  vim.system = function()
    error('exec failed')
  end
  local got = {}
  local started, err = engine.transcribe({
    path = self.dir .. '/a.wav',
    language = 'zh',
    timeout = 30,
    on_result = function(res)
      got.result = res
    end,
    on_error = function(e)
      got.error = e
    end,
  })
  lu.assertFalse(started)
  lu.assertNotNil(err)
  lu.assertNil(got.error)
  lu.assertNil(got.result)
end

------------------------------------------------------------------ loader

function TestAsrWhisperCpp:test_engine_is_listed()
  local names = asr.list()
  lu.assertTrue(vim.tbl_contains(names, 'whisper_cpp'))
end

function TestAsrWhisperCpp:test_availability_names_the_engine()
  config.config.asr.engine = 'whisper_cpp'
  local ok, name = asr.availability('whisper_cpp')
  -- Availability reports the engine name when ready, the message otherwise;
  -- either way the answer speaks about the engine the caller asked for.
  if ok then
    lu.assertEquals(name, 'whisper_cpp')
  else
    lu.assertStrContains(name, 'whisper_cpp')
  end
end

function TestAsrWhisperCpp:test_transcribe_through_the_loader()
  self:ready()
  local got = {}
  vim.system = function(_, _, cb)
    cb({ code = 0, stdout = 'through the loader\n', stderr = '' })
    return {}
  end
  local started, err = asr.transcribe({
    path = self.dir .. '/a.wav',
    engine = 'whisper_cpp',
    language = 'zh',
    timeout = 30,
    on_done = function(e, res)
      got.error = e
      got.result = res
    end,
  })
  lu.assertTrue(started, tostring(err))
  vim.wait(2000, function()
    return got.result ~= nil or got.error ~= nil
  end, 10)
  lu.assertNil(got.error)
  lu.assertEquals(got.result.text, 'through the loader')
  lu.assertEquals(got.result.engine, 'whisper_cpp')
end

return TestAsrWhisperCpp

