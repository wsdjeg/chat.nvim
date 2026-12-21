local M = {}

local config = require('chat.config')
local util = require('chat.util')
local job = require('job')
local storage = require('chat.sessions.storage')

-- Cache make availability check
local make_available = nil
local function is_make_available()
  if make_available == nil then
    make_available = vim.fn.executable('make') == 1
  end
  return make_available
end

-- Detect Windows for encoding conversion
-- Windows cmd.exe uses GBK (CP936) by default, not UTF-8
local is_windows = vim.fn.has('win32') == 1

--- Arguments that give make another makefile, another directory, or an
--- inline recipe. `--eval='x: ; @cmd'` alone turns the tool into an
--- arbitrary shell runner, so these are rejected before the job starts.
local FORBIDDEN_ARG_PATTERNS = {
  { '^%-%-eval', '--eval' },
  { '^%-E', '-E' },
  { '^%-f', '-f' },
  { '^%-%-file', '--file' },
  { '^%-%-makefile', '--makefile' },
  { '^%-C', '-C' },
  { '^%-%-directory', '--directory' },
  { '^%-I', '-I' },
  { '^%-%-include%-dir', '--include-dir' },
  { '^%-o', '-o' },
  { '^%-%-old%-file', '--old-file' },
  { '^%-W', '-W' },
  { '^%-%-what%-if', '--what-if' },
  { '^%-t', '-t' },
  { '^%-%-touch', '--touch' },
  { '^%-%$', '-$' },
}

-- Flags that cannot take a value, or carry it attached.
local ALLOWED_ARGS = {
  ['-j'] = true,
  ['--jobs'] = true,
  ['-s'] = true,
  ['--silent'] = true,
  ['--quiet'] = true,
  ['-n'] = true,
  ['--dry-run'] = true,
  ['--just-print'] = true,
  ['-k'] = true,
  ['--keep-going'] = true,
  ['-B'] = true,
  ['--always-make'] = true,
  ['-w'] = true,
  ['--print-directory'] = true,
  ['--no-print-directory'] = true,
  ['-O'] = true,
  ['--output-sync'] = true,
  ['-Otarget'] = true,
  ['-Oline'] = true,
  ['-Orecurse'] = true,
  ['-Onone'] = true,
  ['--no-builtin-rules'] = true,
  ['--no-builtin-variables'] = true,
}

-- Flags that may carry their value attached or in the next argument.
local ALLOWED_ARG_PATTERNS = {
  '^%-j%d+$', -- -j4
  '^%-%-jobs=%d+$', -- --jobs=4
  '^%-%-output%-sync=%a+$', -- --output-sync=target
  -- plain variable assignment, e.g. VERBOSE=1
  -- (no $ or backtick: `make X='$(shell cmd)'` would run a command)
  '^[%a_][%w_]*=[%w_%./%,:%-]*$',
}

--- Validate a single `args` entry.
--- @param arg string
--- @return string|nil error message, nil when the argument is safe
local function validate_arg(arg)
  for _, rule in ipairs(FORBIDDEN_ARG_PATTERNS) do
    if arg:match(rule[1]) then
      return string.format(
        'Security: %s is not allowed in make args.\n'
          .. 'It lets make read another makefile, change directory, or define a '
          .. 'recipe inline — the make tool must not become a shell runner.\n'
          .. 'Use only job/verbosity flags (e.g. ["-j4", "-s"]) and variable '
          .. 'assignments (e.g. ["VERBOSE=1"]).',
        rule[2]
      )
    end
  end

  if ALLOWED_ARGS[arg] then
    return nil
  end

  for _, pat in ipairs(ALLOWED_ARG_PATTERNS) do
    if arg:match(pat) then
      return nil
    end
  end

  return string.format(
    'Security: unsupported make argument: %s\n'
      .. 'Allowed: -j / -j<N> / --jobs=N, -s, -n, -k, -B, -w, -O, '
      .. '--no-print-directory, --no-builtin-rules, and variable assignments '
      .. 'such as VERBOSE=1.',
    arg
  )
end

--- Validate the target name so it cannot smuggle a make option.
--- @param target string
--- @return string|nil error message, nil when the target is safe
local function validate_target(target)
  if type(target) ~= 'string' or #target == 0 then
    return 'target must be a non-empty string.'
  end

  if target:match('^%-') then
    return string.format(
      'Security: target must be a make target name, not an option: %s\n'
        .. 'Put make flags in args (e.g. args=["-j4"]). Options that load '
        .. 'another makefile or evaluate makefile syntax are never allowed.',
      target
    )
  end

  if not target:match('^[%w_%./%:%+%-]+$') then
    return string.format(
      'Security: target contains unsupported characters: %s\n'
        .. 'A target name may only contain letters, digits, _, ., /, :, + and -.',
      target
    )
  end

  return nil
end

---@class ChatToolsMakeAction
---@field target? string Make target to run (e.g., "test", "build")
---@field args? string[] Additional arguments for make
---@field directory? string Directory to run make in (default: ctx.cwd)

--- Check if Makefile was modified after user's last message
--- Returns nil if safe to run, or an error string if blocked
--- @param work_dir string The working directory to check
--- @param session_id string|nil The session ID
--- @return string|nil error message if blocked, nil if safe
local function check_makefile_mtime(work_dir, session_id)
  if not session_id then
    return nil -- No session context, allow execution
  end

  local session = storage.sessions[session_id]
  if not session then
    return nil
  end

  local last_user_time = session.last_user_message_time
  if not last_user_time then
    return nil -- No user message recorded yet, allow execution
  end

  -- Check Makefile in the working directory
  local makefile_path = vim.fs.normalize(work_dir .. '/Makefile')
  local makefile_stat = vim.uv.fs_stat(makefile_path)
  if not makefile_stat then
    return nil -- No Makefile exists, allow execution
  end

  local makefile_mtime = makefile_stat.mtime.sec
  if makefile_mtime > last_user_time then
    return string.format(
      'Security: Makefile was modified after your last message.\n'
      .. 'Makefile mtime: %s\n'
      .. 'Last user message: %s\n'
      .. 'Please review the Makefile changes before running make.',
      os.date('%Y-%m-%d %H:%M:%S', makefile_mtime),
      os.date('%Y-%m-%d %H:%M:%S', last_user_time)
    )
  end

  return nil
end

---@param action ChatToolsMakeAction
---@param ctx ChatToolContext
function M.make(action, ctx)
  -- Security check for ctx.cwd
  if not util.is_allowed_path(ctx.cwd, ctx.session) then
    return {
      error = 'Cannot run make in non-allowed path.',
    }
  end

  if not is_make_available() then
    return {
      error = 'make is not installed or not in PATH.',
    }
  end

  -- Validate target before building the command.
  -- An empty target string means "default target", as before.
  local target = nil
  if action.target ~= nil and action.target ~= '' then
    local target_error = validate_target(action.target)
    if target_error then
      return { error = target_error }
    end
    target = action.target
  end

  -- Validate args: only job/verbosity flags and variable assignments
  local safe_args = {}
  if action.args then
    if type(action.args) == 'string' then
      action.args = { action.args }
    end
    if type(action.args) == 'table' then
      local expect_value = false
      for _, arg in ipairs(action.args) do
        if type(arg) == 'string' and #arg > 0 then
          if expect_value and arg:match('^%d+$') then
            -- value for a preceding `-j` / `--jobs`
            table.insert(safe_args, arg)
            expect_value = false
          else
            expect_value = false
            local arg_error = validate_arg(arg)
            if arg_error then
              return { error = arg_error }
            end
            table.insert(safe_args, arg)
            expect_value = arg == '-j' or arg == '--jobs'
          end
        end
      end
    end
  end

  -- Build make command
  local cmd = { 'make' }

  -- Add target if specified
  if target then
    table.insert(cmd, target)
  end

  for _, arg in ipairs(safe_args) do
    table.insert(cmd, arg)
  end

  -- Resolve working directory
  local work_dir = ctx.cwd
  if action.directory and type(action.directory) == 'string' then
    work_dir = util.resolve(action.directory, ctx.cwd)
    local norm_work = vim.fs.normalize(work_dir)
    local norm_cwd = vim.fs.normalize(ctx.cwd)
    if norm_work ~= norm_cwd and not vim.startswith(norm_work, norm_cwd .. '/') then
      return {
        error = 'Cannot access directory outside working directory.',
      }
    end
  end

  -- Check Makefile modification time vs user message time
  local mtime_error = check_makefile_mtime(work_dir, ctx.session)
  if mtime_error then
    return {
      error = mtime_error,
    }
  end

  local stdout = {}
  local stderr = {}

  -- Build job options
  -- On Windows, use encoding='gbk' to convert cmd.exe output to UTF-8
  -- job.nvim uses vim.fn.iconv() internally for this conversion
  local job_opts = {
    cwd = work_dir,
    on_stdout = function(_, data)
      vim.list_extend(stdout, data)
    end,
    on_stderr = function(_, data)
      vim.list_extend(stderr, data)
    end,
    on_exit = function(id, code, signal)
      if signal ~= 0 then
        ctx.callback({
          error = string.format('Make cancelled (signal: %d)', signal),
          jobid = id,
        })
        return
      end

      local output = table.concat(stdout, '\n')
      local error_output = table.concat(stderr, '\n')

      -- Combine output
      local full_output = output
      if #error_output > 0 then
        full_output = full_output .. '\n' .. error_output
      end

      local target_desc = action.target or 'default target'
      local summary = string.format(
        'Make %s: %s (exit code: %d)\n\n',
        target_desc,
        code == 0 and '✓ Success' or '✗ Failed',
        code
      )

      ctx.callback({
        content = summary .. (full_output ~= '' and full_output or 'No output.'),
        exit_code = code,
        jobid = id,
      })
    end,
  }

  -- On Windows, convert GBK output to UTF-8 to prevent NonUTF8Body API errors
  if is_windows then
    job_opts.encoding = 'gbk'
  end

  local jobid = job.start(cmd, job_opts)

  if jobid > 0 then
    return { jobid = jobid }
  end
end

function M.scheme()
  return {
    type = 'function',
    ['function'] = {
      name = 'make',
      description = [[
Run make targets and return results. This runs the project's own Makefile —
it is not a shell.

USAGE:
- @make                           # Run default target
- @make target="test"             # Run make test
- @make target="build"            # Run make build
- @make target="test" args=["-j4"]  # Run with options
- @make directory="./subproject"  # Run in subdirectory

EXAMPLES:
- Run tests: @make target="test"
- Build with 4 jobs: @make target="build" args=["-j4"]
- Clean and rebuild: @make target="clean" args=["all"]

ARGS RESTRICTIONS:
Only job/verbosity flags (-j / -j4 / --jobs=4, -s, -n, -k, -B, -w, -O,
--no-print-directory, --no-builtin-rules) and variable assignments
(e.g. VERBOSE=1) are accepted. --eval, -f/--file/--makefile, -C/--directory
and any other option that would load another makefile or define a recipe
inline are rejected: the target must come from the project's Makefile.
If a command is required, it belongs in the Makefile, not in args.

OUTPUT:
Returns make command output with exit code and status.
      ]],
      parameters = {
        type = 'object',
        properties = {
          target = {
            type = 'string',
            description = 'Make target to run (e.g., "test", "build", "clean"). Must be a target name, not an option.',
          },
          args = {
            type = 'array',
            items = { type = 'string' },
            description = 'Safe make flags only (e.g. ["-j4", "VERBOSE=1"]). --eval, -f, -C and similar are rejected.',
          },
          directory = {
            type = 'string',
            description = 'Directory to run make in (default: current working directory)',
          },
        },
        required = {},
      },
    },
  }
end

function M.info(action, ctx)
  local ok, args = pcall(vim.json.decode, action)
  if ok then
    local parts = { 'make' }
    if args.target then
      table.insert(parts, string.format('target="%s"', args.target))
    end
    if args.args and #args.args > 0 then
      table.insert(parts, string.format('args=%s', vim.json.encode(args.args)))
    end
    if args.directory then
      table.insert(parts, string.format('directory="%s"', args.directory))
    end
    return table.concat(parts, ' ')
  end
  return 'make'
end

return M

