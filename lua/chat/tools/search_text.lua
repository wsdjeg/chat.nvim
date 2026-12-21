local M = {}

local util = require('chat.util')
local job = require('job')

-- Cache rg availability check result
local rg_available = nil
local function is_rg_available()
  if rg_available == nil then
    rg_available = vim.fn.executable('rg') == 1
  end
  return rg_available
end

---@class ChatToolsSearchTextAction
---@field pattern string
---@field path? string File or directory to search in
---@field directory? string Deprecated alias of `path`
---@field file_types? string[]
---@field exclude_patterns? string[]
---@field ignore_case? boolean
---@field whole_word? boolean
---@field regex? boolean
---@field max_results? integer
---@field context_lines? integer

---@param action ChatToolsSearchTextAction
---@param ctx ChatToolContext
function M.search_text(action, ctx)
  -- Parameter validation (strict)
  if
    not action.pattern
    or type(action.pattern) ~= 'string'
    or action.pattern == ''
  then
    return {
      error = 'Pattern is required and must be a non-empty string.',
    }
  end

  -- Validate array-type parameters: normalize string->array for robustness
  -- (some LLMs pass a single string instead of an array)
  if action.file_types ~= nil then
    if type(action.file_types) == 'string' then
      action.file_types = { action.file_types }
    elseif type(action.file_types) ~= 'table' then
      return {
        error = string.format(
          'file_types must be an array of strings, e.g. ["*.lua", "*.md"]. Got %s instead.',
          type(action.file_types)
        ),
      }
    end
  end

  if action.exclude_patterns ~= nil then
    if type(action.exclude_patterns) == 'string' then
      action.exclude_patterns = { action.exclude_patterns }
    elseif type(action.exclude_patterns) ~= 'table' then
      return {
        error = string.format(
          'exclude_patterns must be an array of strings, e.g. ["*.log", "tmp/*"]. Got %s instead.',
          type(action.exclude_patterns)
        ),
      }
    end
  end

  -- The target is a file or a directory: `rg PATTERN file.lua` is a legitimate
  -- search, so the existence gate below must not demand a directory. `directory`
  -- is only an alias now — sessions and prompts recorded before the parameter
  -- was renamed to `path` still arrive with it.
  local target = action.path
  if target == nil then
    target = action.directory
  end
  if target ~= nil and type(target) ~= 'string' then
    return {
      error = string.format(
        'path must be a string. Got %s instead.',
        type(target)
      ),
    }
  end

  -- Resolve the target: use util.resolve to handle relative paths
  -- like "." or "./src" against ctx.cwd, producing an absolute path
  local search_path = util.resolve(target, ctx.cwd) or ctx.cwd
  local is_directory = vim.fn.isdirectory(search_path) == 1

  -- Verify the target exists (a file, a directory, or a symlink to either)
  if not is_directory and vim.fn.getftype(search_path) == '' then
    return {
      error = string.format('Path does not exist: %s', search_path),
    }
  end

  -- Security check: verify path is allowed
  if not util.is_allowed_path(search_path, ctx.session) then
    return {
      error = string.format(
        'Cannot search in non-allowed path: %s',
        search_path
      ),
    }
  end

  -- Check if rg is available (using cached version)
  if not is_rg_available() then
    return {
      error = 'ripgrep (rg) is not installed or not in PATH. Please install it first.',
    }
  end

  -- Build command
  local cmd = { 'rg' }

  -- Basic options
  if action.ignore_case then
    table.insert(cmd, '-i')
  end

  if action.whole_word then
    table.insert(cmd, '-w')
  end

  if action.regex == false then
    table.insert(cmd, '-F') -- Fixed string mode
  end

  -- Result limit
  local max_results = action.max_results or 100
  table.insert(cmd, '-m')
  table.insert(cmd, tostring(max_results))

  -- Context lines
  if action.context_lines and action.context_lines > 0 then
    table.insert(cmd, '-C')
    table.insert(cmd, tostring(action.context_lines))
  end

  -- File type filtering (safe: validated as table above)
  if action.file_types then
    for _, ft in ipairs(action.file_types) do
      table.insert(cmd, '-g')
      table.insert(cmd, ft)
    end
  end

  -- Exclusion patterns (safe: validated as table above)
  if action.exclude_patterns then
    for _, excl in ipairs(action.exclude_patterns) do
      table.insert(cmd, '--glob')
      table.insert(cmd, '!' .. excl)
    end
  end

  -- Hide other sessions' private workspaces: the gate above stops a tool from
  -- *addressing* one, but a search rooted at a shared ancestor would still
  -- walk into it and return its matching lines. A single-file target never
  -- walks anywhere, so it needs no glob.
  if is_directory then
    for _, glob in ipairs(require('chat.session_paths').session_exclude_globs(
      search_path, ctx.session
    )) do
      table.insert(cmd, '--glob')
      table.insert(cmd, glob)
    end
  end

  -- Output format: JSON for better parsing
  table.insert(cmd, '--json')
  table.insert(cmd, '--sort=path')

  -- Search pattern and target
  table.insert(cmd, action.pattern)
  table.insert(cmd, search_path)

  local stdout = {}
  local stderr = {}

  local jobid = job.start(cmd, {
    on_stdout = function(_, data)
      for _, v in ipairs(data) do
        table.insert(stdout, v)
      end
    end,
    on_stderr = function(_, data)
      for _, v in ipairs(data) do
        table.insert(stderr, v)
      end
    end,
    on_exit = function(id, code, signal)
      if signal ~= 0 then
        ctx.callback({
          error = string.format(
            'search_text cancelled by user (signal: %d)',
            signal
          ),
          jobid = id,
        })
        return
      end

      if code == 0 then
        -- Parse JSON output from ripgrep
        local matches = {}
        local file_set = {}

        for _, line in ipairs(stdout) do
          if #line > 0 then
            local ok, json_obj = pcall(vim.json.decode, line)
            if ok and json_obj then
              if json_obj.type == 'match' then
                local data = json_obj.data
                if data and data.path and data.path.text then
                  local file_path = data.path.text
                  local line_number = data.line_number or 1
                  local line_text = data.lines and data.lines.text or ''
                  -- Extract match info
                  local column = 1
                  if data.submatches and #data.submatches > 0 then
                    column = (data.submatches[1].start or 0) + 1
                  end
                  table.insert(matches, {
                    file = file_path,
                    lnum = line_number,
                    col = column,
                    text = line_text:gsub('\n$', ''), -- Remove trailing newline
                  })
                  file_set[file_path] = true
                end
              end
            end
          end
        end

        local match_count = #matches
        local file_count = vim.tbl_count(file_set)

        local summary = string.format(
          'Found %d matches in %d files for "%s" in "%s"\n',
          match_count,
          file_count,
          action.pattern,
          search_path
        )

        if action.file_types then
          summary = summary
            .. string.format(
              'File types: %s\n',
              table.concat(action.file_types, ', ')
            )
        end

        if action.exclude_patterns then
          summary = summary
            .. string.format(
              'Excluded patterns: %s\n',
              table.concat(action.exclude_patterns, ', ')
            )
        end

        if match_count > 0 then
          -- Format output similar to rg default format
          local output_lines = {}
          for _, match in ipairs(matches) do
            table.insert(
              output_lines,
              string.format(
                '%s:%d:%d:%s',
                match.file,
                match.lnum,
                match.col,
                match.text
              )
            )
          end
          ctx.callback({
            content = summary .. '\n' .. table.concat(output_lines, '\n'),
            jobid = id,
          })
        else
          ctx.callback({
            content = summary .. '\n(No specific match content)',
            jobid = id,
          })
        end
      elseif code == 1 then
        ctx.callback({
          content = string.format(
            'No matches found for "%s" in "%s"\n\n'
              .. 'Search parameters:\n'
              .. '  Path: %s\n'
              .. '  Case sensitive: %s\n'
              .. '  Regex: %s\n'
              .. '  Max results: %d',
            action.pattern,
            search_path,
            search_path,
            action.ignore_case and 'no' or 'yes',
            action.regex == false and 'no' or 'yes',
            max_results
          ),
          jobid = id,
        })
      else
        ctx.callback({
          error = string.format(
            'Search command failed (exit code: %d):\n\nCommand: %s\n\nOutput:\n%s',
            code,
            table.concat(cmd, ' '),
            table.concat(stderr, '\n')
          ),
          jobid = id,
        })
      end
    end,
  })

  if jobid and jobid > 0 then
    return {
      jobid = jobid,
    }
  end

  -- job.start failed to spawn the rg process (e.g. not executable):
  -- on_exit will never fire, so fail fast instead of leaving a pending
  -- async tool whose callback would never arrive.
  return {
    error = string.format(
      'Failed to start ripgrep process (jobid: %s). Please verify rg is installed and executable.',
      tostring(jobid)
    ),
  }
end

function M.scheme()
  return {
    type = 'function',
    ['function'] = {
      name = 'search_text',
      description = [[Advanced text search tool using ripgrep (rg) to search text content in a directory or a single file.
Supports regex, file type filtering, exclusion patterns, context lines, and other advanced features.

before using this function, you need to setup allowed_path in chat.nvim config. for example:
```lua
require('chat').setup({
  allowed_path = 'path/to/your_project'
})
```
a session may only use the directories it was created with (its own cwd,
when that sits inside the configured tree).

IMPORTANT: 
- file_types MUST be an array of strings. Example: ["*.py", "*.md"] - NOT a single string!
- exclude_patterns MUST be an array of strings. Example: ["*.log", "tmp/*"] - NOT a single string!
]],
      parameters = {
        type = 'object',
        properties = {
          pattern = {
            type = 'string',
            description = 'Text pattern to search for (supports regex)',
          },
          path = {
            type = 'string',
            description = 'File or directory path to search in (default: current working directory)',
          },
          file_types = {
            type = 'array',
            minItems = 1,
            description = '⚠️ MUST be an array of strings, NOT a single string! Example: ["*.py", "*.md"]. Passing a string like "*.py" will cause an error.',
            items = {
              type = 'string',
              description = 'File glob pattern, e.g. "*.py"',
            },
          },
          exclude_patterns = {
            type = 'array',
            minItems = 1,
            description = '⚠️ MUST be an array of strings, NOT a single string! Example: ["*.log", "tmp/*"]. Passing a string like "*.log" will cause an error.',
            items = {
              type = 'string',
              description = 'A single glob pattern to exclude, e.g. "*.log"',
            },
          },
          ignore_case = {
            type = 'boolean',
            description = 'Whether to ignore case (default: false)',
          },
          whole_word = {
            type = 'boolean',
            description = 'Whether to match whole words only (default: false)',
          },
          regex = {
            type = 'boolean',
            description = 'Whether to use regex (default: true)',
          },
          max_results = {
            type = 'integer',
            description = 'Maximum number of results (default: 100)',
          },
          context_lines = {
            type = 'integer',
            description = 'Number of context lines to show around matches (default: 0)',
          },
        },
        required = { 'pattern' },
      },
    },
  }
end

function M.info(action, ctx)
  local ok, arguments = pcall(vim.json.decode, action)
  if ok and arguments then
    local target = arguments.path or arguments.directory
    local info_parts = {
      string.format('search_text "%s"', arguments.pattern),
      string.format('path: %s', util.resolve(target, ctx.cwd) or ctx.cwd),
    }

    local options = {}
    if arguments.ignore_case then
      table.insert(options, 'ignore_case')
    end
    if arguments.whole_word then
      table.insert(options, 'whole_word')
    end
    if arguments.regex == false then
      table.insert(options, 'no_regex')
    end
    if arguments.file_types then
      if type(arguments.file_types) == 'table' then
        table.insert(
          options,
          'file_types: ["' .. table.concat(arguments.file_types, '", "') .. '"]'
        )
      else
        table.insert(options, 'file_types: ' .. tostring(arguments.file_types))
      end
    end
    if arguments.max_results then
      table.insert(options, 'max: ' .. arguments.max_results)
    end
    if arguments.context_lines then
      table.insert(options, 'context: ' .. arguments.context_lines)
    end

    if #options > 0 then
      table.insert(info_parts, table.concat(options, '\n'))
    end

    return table.concat(info_parts, '\n')
  else
    return 'search_text'
  end
end

return M

