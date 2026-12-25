--- whisper.cpp CLI engine for `chat.asr`.
---
--- Shells out to the local `whisper-cli` binary; the argv is built here and
--- nowhere else, so no request can ever choose a program to run (AGENTS
--- 3.2.1). The executable comes from `asr.engines.whisper_cpp.bin`, the model
--- from `asr.engines.whisper_cpp.model` or `asr.model`.
---
---   asr = {
---     engine = 'whisper_cpp',
---     model = '~/.cache/whisper/ggml-base.bin',
---     engines = { whisper_cpp = { bin = 'whisper-cli' } },
---   }

local asr = require('chat.asr')

local M = {}

M.display_name = 'whisper.cpp'

--- Executable name or path (`asr.engines.whisper_cpp.bin`).
--- @return string
local function bin()
  local configured = asr.engine_config('whisper_cpp').bin
  if type(configured) == 'string' and vim.trim(configured) ~= '' then
    return vim.trim(configured)
  end
  return 'whisper-cli'
end

--- Model file path: `asr.engines.whisper_cpp.model`, else `asr.model`.
--- @return string
local function model()
  local configured = asr.engine_config('whisper_cpp').model
  if type(configured) == 'string' and vim.trim(configured) ~= '' then
    return vim.trim(configured)
  end
  return asr.model()
end

--- Expand a configured path (`~`, `$VAR`, `%USERPROFILE%`).
--- @param path string
--- @return string
local function expand(path)
  return vim.fn.expand(path)
end

--- Whether the binary and the model file are both present.
--- @return boolean available
--- @return string|nil reason Told to the user inside the 503 body
function M.available()
  local exe = bin()
  if vim.fn.exepath(exe) == '' then
    return false, string.format('`%s` was not found in PATH', exe)
  end
  local model_path = model()
  if model_path == '' then
    return false, 'no model file is configured (set asr.model)'
  end
  if vim.fn.filereadable(expand(model_path)) ~= 1 then
    return false, string.format('model file is missing: %s', model_path)
  end
  return true, nil
end

--- Build the whisper-cli argv for one file.
---
--- `-nt` drops the timestamps so stdout carries the transcript only, `-np`
--- suppresses the banner/progress lines, and `-l` pins the language: on
--- silence, auto-detection can pick a language at random and the decoder then
--- invents text in it, so `auto` is only used when nothing is configured.
--- @param opts table `{ path = string, language = string|nil }`
--- @return string[]
function M.build_command(opts)
  return {
    bin(),
    '-m',
    expand(model()),
    '-f',
    opts.path,
    '-l',
    (type(opts.language) == 'string' and opts.language ~= '') and opts.language
      or 'auto',
    '-nt',
    '-np',
  }
end

--- Transcribe one audio file through the CLI.
--- @param opt table `{ path, language, timeout, on_result, on_error }`
--- @return boolean started
--- @return string|nil err
function M.transcribe(opt)
  local argv = M.build_command({ path = opt.path, language = opt.language })
  local started, err = asr.run_cli(argv, opt.timeout, function(cli_err, stdout)
    if cli_err then
      opt.on_error(cli_err)
      return
    end
    -- With `-nt` each segment is one line of text; a stray stdout line is
    -- harmless, so blank lines are dropped and the rest joined into one
    -- transcript instead of failing the request.
    local lines = {}
    for line in (stdout or ''):gmatch('[^\r\n]+') do
      line = vim.trim(line)
      if line ~= '' then
        lines[#lines + 1] = line
      end
    end
    opt.on_result({
      text = table.concat(lines, ' '),
      language = opt.language,
    })
  end)
  if not started then
    -- Not started is reported through the return value only: answering
    -- through `on_error` as well would let the caller send two responses for
    -- one request (the engine never began, so there is nothing to report
    -- twice).
    return false, err or 'the whisper.cpp binary could not be started'
  end
  return true
end

return M

