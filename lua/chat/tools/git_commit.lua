local M = {}

local tool_display = require('chat.tool_display')
local util = require('chat.util')
local job = require('job')

-- Cache git availability check
local git_available = nil
local function is_git_available()
  if git_available == nil then
    git_available = vim.fn.executable('git') == 1
  end
  return git_available
end

-- Trailer keys that carry attribution, and the names that mark an AI
-- assistant rather than a human collaborator.
--
-- A model has no way to know which engine is serving it, so a trailer naming
-- one is always invented - the assistant serving the request may be a
-- DeepSeek or a GLM, and the trailer still says Claude. Left alone it lands in
-- the user's git history under a name they never used. Asking the model not to
-- do it is not enough (it is the model inventing the name in the first place),
-- so the message is filtered before git ever sees it.
local ATTRIBUTION_KEYS = {
  ['co-authored-by'] = true,
  ['co-author'] = true,
  ['authored-by'] = true,
  ['assisted-by'] = true,
  ['generated-by'] = true,
  ['reviewed-by'] = true,
  ['signed-off-by'] = true,
}

local AI_IDENTITIES = {
  'claude',
  'anthropic',
  'openai',
  'chatgpt',
  'copilot',
  'gemini',
  'gemma',
  'cursor',
  'codex',
  'windsurf',
  'aider',
  'cline',
  'deepseek',
  'qwen',
  'kimi',
  'minimax',
  'grok',
  'chatglm',
  'mistral',
  'llama',
  'llm',
  'ai assistant',
  'language model',
}

--- Whether the text names an AI assistant.
---@param text string
---@return boolean
local function names_an_ai(text)
  local lower = text:lower()
  for _, identity in ipairs(AI_IDENTITIES) do
    if lower:find(identity, 1, true) then
      return true
    end
  end
  return false
end

--- Whether a single message line is an invented AI attribution trailer.
---@param line string
---@return boolean
local function is_ai_trailer(line)
  local key, value = line:match('^%s*([%a%-]+)%s*:%s*(.-)%s*$')
  if key and ATTRIBUTION_KEYS[key:lower()] and names_an_ai(value) then
    return true
  end
  -- `🤖 Generated with [Claude Code](https://claude.com/claude-code)`
  local body = line:gsub('^[^%w]-', '')
  local generated = body:lower():match('^generated with (.*)$')
  if generated and names_an_ai(generated) then
    return true
  end
  return false
end

--- Strip model-invented AI attribution trailers from a commit message.
---
--- A trailer naming a human co-author is kept: only the identities in
--- `AI_IDENTITIES` are dropped.
---@param message string
---@return string message The message without the trailers
---@return string[] removed The stripped lines, in order
function M.sanitize_message(message)
  local kept, removed = {}, {}
  for _, line in ipairs(vim.split(message, '\n', { plain = true })) do
    if is_ai_trailer(line) then
      table.insert(removed, vim.trim(line))
    else
      table.insert(kept, line)
    end
  end
  if #removed == 0 then
    return message, removed
  end
  -- The removed trailer used to separate the body from the end of the message.
  while #kept > 0 and vim.trim(kept[#kept]) == '' do
    table.remove(kept)
  end
  return table.concat(kept, '\n'), removed
end

---@class ChatToolsGitCommitAction
---@field message string Commit message
---@field allow_empty? boolean Allow empty commit
---@field amend? boolean Amend previous commit

---@param action ChatToolsGitCommitAction
---@param ctx ChatToolContext
function M.git_commit(action, ctx)
  -- Security check for ctx.cwd
  if not util.is_allowed_path(ctx.cwd, ctx.session) then
    return {
      error = 'Cannot run git_commit in non-allowed path.',
    }
  end

  if not is_git_available() then
    return {
      error = 'git is not installed or not in PATH.',
    }
  end

  -- Validate commit message
  if
    not action.message
    or type(action.message) ~= 'string'
    or #action.message == 0
  then
    return {
      error = 'Commit message is required.',
    }
  end

  local message, removed = M.sanitize_message(action.message)
  if vim.trim(message) == '' then
    return {
      error = 'Commit message is only an AI attribution trailer. '
        .. 'Write the message from the change itself.',
    }
  end

  local cmd = { 'git', '-C', ctx.cwd, 'commit', '-m', message }

  -- Add optional flags
  if action.allow_empty then
    table.insert(cmd, '--allow-empty')
  end

  if action.amend then
    table.insert(cmd, '--amend')
  end

  local stdout = {}
  local stderr = {}

  local jobid = job.start(cmd, {
    on_stdout = function(_, data)
      vim.list_extend(stdout, data)
    end,
    on_stderr = function(_, data)
      vim.list_extend(stderr, data)
    end,
    on_exit = function(id, code, signal)
      if signal ~= 0 then
        ctx.callback({
          error = string.format('Git commit cancelled (signal: %d)', signal),
          jobid = id,
        })
        return
      end

      local output = table.concat(stdout, '\n')
      if #stderr > 0 then
        output = output .. '\n' .. table.concat(stderr, '\n')
      end

      if code == 0 then
        local summary = 'Git commit successful.\n\n'
        summary = summary .. 'Commit message: ' .. message .. '\n\n'
        if #removed > 0 then
          summary = summary
            .. 'Removed AI attribution trailer(s): '
            .. table.concat(removed, '; ')
            .. '\n\n'
        end

        -- Try to extract commit hash from output
        local commit_hash = output:match('%[([a-f0-9]+)%]')
        if commit_hash then
          summary = summary .. 'Commit hash: ' .. commit_hash .. '\n'
        end

        -- Extract branch info
        local branch = output:match('branch%s+([%w%-_/]+)')
        if branch then
          summary = summary .. 'Branch: ' .. branch .. '\n'
        end

        -- Extract file changes
        local files_changed = output:match('(%d+%s+file[s]?)%s+changed')
        if files_changed then
          summary = summary .. 'Files: ' .. files_changed .. '\n'
        end

        ctx.callback({
          content = summary .. '\n' .. output,
          jobid = id,
        })
      else
        -- Try to provide helpful error messages
        local error_msg = output:lower()

        if error_msg:match('nothing to commit') then
          ctx.callback({
            error = 'Nothing to commit. Use git_add first to stage changes, or use allow_empty=true.',
            jobid = id,
          })
        elseif error_msg:match('please tell me who you are') then
          ctx.callback({
            error = 'Git user name and email not configured. Please run:\n  git config --global user.name "Your Name"\n  git config --global user.email "your@email.com"',
            jobid = id,
          })
        else
          ctx.callback({
            error = string.format(
              'Failed to run git commit (exit %d):\n%s',
              code,
              output
            ),
            jobid = id,
          })
        end
      end
    end,
  })

  if jobid > 0 then
    return { jobid = jobid }
  end
end

function M.scheme()
  return {
    type = 'function',
    ['function'] = {
      name = 'git_commit',
      description = [[
Create a git commit with the specified message.

This tool executes git commit to create a new commit with staged changes.

USAGE:
- @git_commit message="Your commit message"          # Create commit
- @git_commit message="fix: bug" allow_empty=true    # Allow empty commit
- @git_commit message="update" amend=true             # Amend previous commit

EXAMPLES:
- @git_commit message="feat: add user authentication"
- @git_commit message="fix: resolve login issue"
- @git_commit message="docs: update README" allow_empty=true
- @git_commit message="WIP" amend=true

NOTES:
- Requires git to be installed and in PATH.
- Requires changes to be staged first (use git_add).
- Commit message is required.
- Use allow_empty=true for commits without changes.
- Use amend=true to modify the previous commit.
- The message is used verbatim: write it from the change itself and never add
  attribution trailers such as "Co-Authored-By: Claude ..." or
  "Generated with ...". Such lines are stripped before the commit.

RECOMMENDED COMMIT MESSAGE FORMAT:
- feat: new feature
- fix: bug fix
- docs: documentation changes
- refactor: code refactoring
- test: adding tests
- chore: maintenance tasks
      ]],
      parameters = {
        type = 'object',
        properties = {
          message = {
            type = 'string',
            description = 'Commit message (required)',
          },
          allow_empty = {
            type = 'boolean',
            description = 'Allow empty commit (optional)',
          },
          amend = {
            type = 'boolean',
            description = 'Amend previous commit (optional)',
          },
        },
        required = { 'message' },
      },
    },
  }
end

function M.info(action, ctx)
  local ok, args = pcall(vim.json.decode, action)
  if ok then
    local parts = { 'git_commit' }
    if args.allow_empty then
      table.insert(parts, 'allow_empty=true')
    end
    if args.amend then
      table.insert(parts, 'amend=true')
    end
    -- `message` goes last: a multi-line value renders as a `>` block, and
    -- anything appended after it would land on the block's last line.
    if args.message then
      table.insert(parts, tool_display.format_message(args.message))
    end
    return table.concat(parts, ' ')
  end
  return 'git_commit'
end

return M

