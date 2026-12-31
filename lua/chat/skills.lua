-- lua/chat/skills.lua
-- Skill system: slash commands in the prompt window
--
-- Users type /name [args] in the prompt window to invoke skills.
-- Built-in skills: /clear /new /delete /trash /restore /model /provider /cwd
-- /pin /title /retry /restart /help
-- User skills can be registered via config or require('chat').register_skill()
--
-- Output contract (single channel per skill, never both):
--
--   content-type  -> `return` a string / ChatSkillResult
--                    windows.dispatch_skill appends it to the session and
--                    renders it, and integrations are notified. Used for
--                    content the model should see later (/help, error texts,
--                    injected prompts).
--
--   state-type    -> `return M.notify(ctx, ...)`
--                    A state change (/model, /cwd, /pin, /title, /retry)
--                    needs a short receipt, but it must never land in the
--                    message list: an assistant message would pollute the
--                    LLM history, be forwarded to bridged IM platforms and
--                    could never be removed again. `M.notify` therefore
--                    always returns nil, so dispatch_skill appends nothing.
--
--   notice-type   -> `require('chat.sessions.notices').append(ctx.session, text)`
--                    A state answer whose text IS the information the user
--                    came for (/session-allow: the whitelist listing and the
--                    grant confirmation). The handler still returns nothing,
--                    so dispatch_skill appends nothing: the answer becomes a
--                    `notice` record - stored in the history, visible in the
--                    result window, `GET /messages` and `@get_history`, and
--                    never sent to the model because it carries no role. A
--                    receipt would be gone once the popup scrolls away.
--
-- `M.notify` routes that receipt by ctx.origin:
--
--   local          -> log.notify (transient popup), and only when the session
--                     is the one the desktop window is showing. A popup about
--                     a background session would describe a state the user
--                     cannot see. Returns nil either way.
--   http/...       -> silence. A desktop popup is invisible to a remote caller
--                     and a session message is noise, so the caller learns the
--                     outcome from the return value of its own request instead:
--                     `PUT /session/:id/title` answers 204 on success and 4xx
--                     on failure. The fire-and-forget `POST /` path only queues
--                     the command (204), so a client that needs the verdict uses
--                     the typed REST endpoint or reads the session afterwards.
--
-- Skills that need the Neovim UI (vim.ui.select / vim.ui.input) or that would
-- switch the local window must check ctx.origin: a remote caller cannot
-- answer a desktop prompt and must not hijack the desktop's window. Their
-- no-argument remote branch is silent (returns nil) rather than a usage string,
-- for the same reason as the receipts above.
--
-- `/restart` deliberately does *not* check ctx.origin. The editor is often
-- driven remotely (Feishu / Nova over HTTP, a scheduler tick), and "restart
-- Neovim" is a legitimate request from there. Its only guard is an in-flight
-- request, which a restart would silently discard.
--
-- Doing both channels makes the same text show up twice (transient popup +
-- session message), which is the bug this contract exists to prevent.

local M = {}

local log = require('chat.log')

---@type table<string, ChatSkill>
local registry = {}

---@class ChatSkillContext
---@field session string Current session ID
---@field origin 'local'|'http'|'integration'|'scheduler'|'tool' Who invoked the skill

---@class ChatSkillResult
---@field content string Message content to append to the session
---@field role? '"user"'|'"assistant"' Message role (default: 'assistant')
---@field request? boolean If true, trigger LLM request after appending (default: false)

---@class ChatSkill
---@field name string Unique identifier (used as /name)
---@field description string Short description shown in /help
---@field handler fun(args: string, ctx: ChatSkillContext): string|ChatSkillResult|nil Handler function
---@field complete? fun(args: string): string[] Optional completion function
---@field builtin? boolean True for built-in skills

--- True when the invocation came from the local prompt window.
--- A missing origin means "direct call without dispatch()" (tests, scripts),
--- which behaves like the local prompt.
--- @param ctx ChatSkillContext|nil
--- @return boolean
local function is_local(ctx)
  return (ctx and ctx.origin or 'local') == 'local'
end

--- True when `ctx.session` is the session the desktop windows are showing.
---
--- A receipt describes state the user can see; for a background session no
--- window exists to look at, so the popup would only be noise. Callers without
--- a session (direct handler calls in scripts) keep the local-prompt
--- behaviour, as does a headless instance with no windows open at all.
--- @param ctx ChatSkillContext|nil
--- @return boolean
local function is_current_window(ctx)
  local session = ctx and ctx.session
  if not session then
    return true
  end
  local ok, windows = pcall(require, 'chat.windows')
  if not ok then
    return true
  end
  local current = windows.current_session()
  if not current then
    -- Headless instance: no desktop session to compare against, so there is
    -- nothing that could be "another window". Keep the popup.
    return true
  end
  return session == current
end

--- Emit a receipt for a state-type skill.
---
--- A receipt never becomes session content: `nil` is always returned, so
--- dispatch_skill appends nothing and the message list stays clean. Receipts
--- are a UI affordance, and only the desktop window can render one.
---
--- Routing by ctx.origin:
---
---   local    -> transient popup, but only when the session is on screen.
---   http/... -> silent. The remote caller cannot see a popup, and appending a
---               message would pollute the history, so the verdict travels in
---               the HTTP response of the typed endpoint instead
---               (`PUT /session/:id/title` answers 204 on success, 4xx on
---               failure). The fire-and-forget `POST /` path only acknowledges
---               that the command was queued.
---
--- @param ctx ChatSkillContext|nil
--- @param msg string|string[] Receipt text
--- @param color? string Highlight group for the local popup
--- @return nil Always nil: nothing is ever appended to the session
function M.notify(ctx, msg, color)
  if is_local(ctx) and is_current_window(ctx) then
    log.notify(msg, color)
  end
  return nil
end

--- Register a skill
--- @param skill ChatSkill
--- @return boolean True if registered successfully
function M.register(skill)
  if not skill or type(skill) ~= 'table' then
    log.error('[Skills] register: skill must be a table')
    return false
  end
  if type(skill.name) ~= 'string' or #skill.name == 0 then
    log.error('[Skills] register: skill.name must be a non-empty string')
    return false
  end
  if type(skill.handler) ~= 'function' then
    log.error('[Skills] register: skill.handler must be a function')
    return false
  end
  if type(skill.description) ~= 'string' then
    skill.description = ''
  end

  registry[skill.name] = skill
  return true
end

--- Unregister a skill by name
--- @param name string Skill name
function M.unregister(name)
  registry[name] = nil
end

--- Get a skill by name
--- @param name string
--- @return ChatSkill|nil
function M.get(name)
  return registry[name]
end

--- List all registered skills, sorted by name
--- @return ChatSkill[]
function M.list()
  local result = {}
  for _, skill in pairs(registry) do
    table.insert(result, skill)
  end
  table.sort(result, function(a, b)
    return a.name < b.name
  end)
  return result
end

--- Parse input string into skill name and args
--- @param input string Raw input starting with /
--- @return string|nil name, string args
function M.parse(input)
  if not input or input:sub(1, 1) ~= '/' then
    return nil, ''
  end

  local rest = input:sub(2)
  -- Find first space to separate name from args
  local space_idx = rest:find(' ')
  if space_idx then
    return rest:sub(1, space_idx - 1), vim.trim(rest:sub(space_idx + 1))
  else
    return rest, ''
  end
end

--- Dispatch a skill invocation
--- @param input string Raw input starting with /
--- @param session string Current session ID
--- @param origin? 'local'|'http'|'integration'|'scheduler'|'tool' Who invoked it
--- @return string|table|nil|false Returns output string, ChatSkillResult table, nil (no output), or false (not a skill)
function M.dispatch(input, session, origin)
  local name, args = M.parse(input)
  if not name or #name == 0 then
    return false
  end

  local skill = registry[name]
  if not skill then
    -- Content channel only: the caller appends this to the session, which is
    -- already visible in the result window. Notifying as well would duplicate.
    return 'Unknown skill: /' .. name
  end

  local ctx = {
    session = session,
    -- Who invoked the skill. Skills that need a Neovim UI (vim.ui.select,
    -- vim.ui.input) or that switch the local window must know whether the
    -- request came from the local prompt or from a remote client.
    origin = origin or 'local',
  }

  local ok, result = pcall(skill.handler, args, ctx)
  if not ok then
    local msg = 'Skill /' .. name .. ' failed: ' .. tostring(result)
    pcall(log.error, '[Skills] handler error for /' .. name .. ': ' .. tostring(result))
    -- Content channel only, same reason as the unknown-skill branch above.
    return msg
  end

  return result
end

-- ─── Built-in skills ──────────────────────────────────────────

--- /clear - Clear all messages in current session
M._builtin_clear = {
  name = 'clear',
  description = 'Clear all messages in current session',
  builtin = true,
  handler = function(_, ctx)
    local sessions = require('chat.sessions')
    local windows = require('chat.windows')
    if sessions.is_in_progress(ctx.session) then
      return M.notify(ctx, 'Request in progress.', 'WarningMsg')
    end

    if not sessions.clear(ctx.session) then
      return
    end

    -- The result buffer only ever shows the local current session: clearing
    -- another session remotely must not repaint the desktop window.
    if ctx.session == windows.current_session() then
      windows.render_result_buf()
      windows.set_result_win_title(' chat.nvim ', ctx.session)
    end

    return M.notify(ctx, 'Session cleared')
  end,
}

--- /new - Create a new session
M._builtin_new = {
  name = 'new',
  description = 'Create a new session',
  builtin = true,
  handler = function(_, ctx)
    local sessions = require('chat.sessions')
    local windows = require('chat.windows')
    local new_id, err = sessions.new()
    if not new_id then
      return M.notify(ctx, err or '创建会话失败', 'ErrorMsg')
    end

    if is_local(ctx) then
      windows.open({ session = new_id })
    end

    -- Remote: the receipt carries the id, appended to the session that asked
    -- for it. Switching the desktop window is a local UI action.
    return M.notify(ctx, 'New session: ' .. new_id)
  end,
}

--- /delete - Delete current session
M._builtin_delete = {
  name = 'delete',
  description = 'Delete current session',
  builtin = true,
  handler = function(_, ctx)
    local sessions = require('chat.sessions')
    local windows = require('chat.windows')
    if sessions.is_in_progress(ctx.session) then
      return M.notify(ctx, 'Request in progress.', 'WarningMsg')
    end

    local next_id = sessions.delete(ctx.session)
    if next_id and is_local(ctx) then
      windows.open({ session = next_id })
    end

    -- dispatch_skill drops the output for a session that no longer exists, so
    -- this receipt only reaches the local popup in practice.
    local deleted = next_id and ('Session deleted, switched to: ' .. next_id)
      or 'Session deleted'
    local config = require('chat.config')
    if config.config.sessions and config.config.sessions.trash then
      deleted = deleted .. ' (restorable with /restore)'
    end
    return M.notify(ctx, deleted)
  end,
}

--- Format a trash timestamp with the configured strftime.
--- @param ts integer|nil Unix timestamp
--- @return string
local function format_deleted_at(ts)
  if not ts or ts == 0 then
    return 'unknown'
  end
  local config = require('chat.config')
  return os.date(config.config.strftime, ts)
end

--- /trash - List sessions in the trash
M._builtin_trash = {
  name = 'trash',
  description = 'List deleted sessions that can still be restored',
  builtin = true,
  handler = function(_, ctx)
    local sessions = require('chat.sessions')
    local entries = sessions.list_trash()
    if #entries == 0 then
      return M.notify(ctx, 'Trash is empty')
    end

    -- State-type receipt, not session content: a trash listing is a UI
    -- affordance. Appending it would put it into the LLM history and forward
    -- it to every bridged platform.
    local shown = math.min(#entries, 10)
    local lines = { string.format('Trash: %d session(s)', #entries) }
    for i = 1, shown do
      local entry = entries[i]
      local title = entry.title
      if not title or title == '' then
        title = entry.preview or '(empty)'
      end
      title = title:gsub('[\r\n]+', ' ')
      if vim.fn.strchars(title) > 40 then
        title = vim.fn.strcharpart(title, 0, 39) .. '…'
      end
      table.insert(
        lines,
        string.format(
          '- %s  %s  %s (%d msgs)',
          entry.id,
          format_deleted_at(entry.deleted_at),
          title,
          entry.message_count
        )
      )
    end
    if #entries > shown then
      table.insert(lines, string.format('... and %d more', #entries - shown))
    end
    table.insert(lines, 'Restore with /restore <id>, purge with Picker chat_trash.')
    return M.notify(ctx, lines)
  end,
}

--- /restore [id] - Restore a session from the trash
M._builtin_restore = {
  name = 'restore',
  description = 'Restore a deleted session (e.g. /restore 2024-01-15-10-30-00)',
  builtin = true,
  complete = function()
    local ids = {}
    for _, entry in ipairs(require('chat.sessions').list_trash()) do
      table.insert(ids, entry.id)
    end
    return ids
  end,
  handler = function(args, ctx)
    local sessions = require('chat.sessions')
    local windows = require('chat.windows')

    --- Restore one trashed session and switch to it locally.
    --- @param id_or_path string Session id or trash file path
    --- @return nil Nothing appended to the session, for every origin
    local function apply(id_or_path)
      local id, err = sessions.restore(id_or_path)
      if not id then
        return M.notify(
          ctx,
          err or ('Could not restore: ' .. id_or_path),
          'WarningMsg'
        )
      end
      -- Switching windows is a local UI action; a remote caller learns the
      -- restored id from the receipt (or is silent, see M.notify).
      if is_local(ctx) then
        windows.open({ session = id })
      end
      return M.notify(ctx, 'Session restored: ' .. id)
    end

    if args and #args > 0 then
      return apply(args)
    end

    if not is_local(ctx) then
      -- No Neovim UI to ask, and a usage string would land in the message
      -- list: silent, same as the other argument-less remote branches.
      return nil
    end

    local entries = sessions.list_trash()
    if #entries == 0 then
      return M.notify(ctx, 'Trash is empty', 'WarningMsg')
    end

    vim.ui.select(entries, {
      prompt = 'Restore session: ',
      format_item = function(entry)
        local title = entry.title
        if not title or title == '' then
          title = entry.preview or '(empty)'
        end
        return string.format(
          '%s  %s  %s',
          entry.id,
          format_deleted_at(entry.deleted_at),
          title
        )
      end,
    }, function(choice)
      -- The path, not the id: a re-deleted session leaves `id-1.json` behind,
      -- and restoring by id would silently pick the newest snapshot instead.
      if choice then
        apply(choice.path)
      end
    end)
  end,
}

--- /model [name] - Switch model
M._builtin_model = {
  name = 'model',
  description = 'Switch model (e.g. /model gpt-4o)',
  builtin = true,
  handler = function(args, ctx)
    local sessions = require('chat.sessions')
    local windows = require('chat.windows')

    if sessions.is_in_progress(ctx.session) then
      return M.notify(ctx, 'Request in progress.', 'WarningMsg')
    end

    --- @param value string new model name
    local function apply_model(value)
      sessions.set_session_model(ctx.session, value)
      -- The provider/model pill lives in the prompt window title only.
      -- Passing the session keeps a remote change from repainting the title
      -- of whichever session the desktop happens to show.
      windows.redraw_title(ctx.session)
      return M.notify(ctx, 'Model: ' .. value)
    end

    if args and #args > 0 then
      return apply_model(args)
    end

    if not is_local(ctx) then
      -- Silent for remote callers: a usage string would be appended to the
      -- message list, and the typed endpoint PUT /session/:id/model reports
      -- the outcome by status code.
      return nil
    end

    -- No args: show selection UI
    local provider_name = sessions.get_session_provider(ctx.session)
    local models = require('chat.providers').available_models(provider_name)

    if #models == 0 then
      return M.notify(
        ctx,
        'No models available for provider: ' .. provider_name,
        'WarningMsg'
      )
    end

    vim.ui.select(models, {
      prompt = 'Select model: ',
    }, function(choice)
      if choice then
        apply_model(choice)
      end
    end)
  end,
}

--- /provider [name] - Switch provider
M._builtin_provider = {
  name = 'provider',
  description = 'Switch provider (e.g. /provider openai)',
  builtin = true,
  handler = function(args, ctx)
    local sessions = require('chat.sessions')
    local windows = require('chat.windows')
    local provider_list = require('chat.providers')

    if sessions.is_in_progress(ctx.session) then
      return M.notify(ctx, 'Request in progress.', 'WarningMsg')
    end

    --- Switch the session to `name` and report the resulting provider/model.
    ---
    --- The model is part of the receipt on purpose. Dynamic providers resolve
    --- their model list asynchronously - the first `available_models()` call
    --- only starts a background fetch and returns `{}` - so the session keeps
    --- its previous model, which the new provider will reject on the next
    --- request. Naming the model, and warning when it could not be switched,
    --- turns a silent 400 into something the user can act on.
    --- @param name string provider module name
    local function apply_provider(name)
      sessions.set_session_provider(ctx.session, name)

      local models = provider_list.available_models(name)
      local model
      if #models > 0 then
        sessions.set_session_model(ctx.session, models[1])
        model = models[1]
      else
        model = sessions.get_session_model(ctx.session)
      end

      windows.redraw_title(ctx.session)

      -- The receipt names the value next to its display name, so a user who
      -- reads the confirmation can copy the argument `/provider` expects.
      local label = provider_list.display_label(name) or name
      if model then
        return M.notify(ctx, 'Provider: ' .. label .. ', Model: ' .. model)
      end
      return M.notify(
        ctx,
        'Provider: ' .. label
          .. '. No models available yet, use /model to pick one.',
        'WarningMsg'
      )
    end

    if args and #args > 0 then
      -- A typo in the name used to be written straight into the session: the
      -- provider module would then be missing at request time, leaving a nil
      -- jobid and a debug log line as the only explanation. Validate first.
      if not provider_list.exists(args) then
        return M.notify(
          ctx,
          'Unknown provider: ' .. args .. ' (available: '
            .. table.concat(provider_list.list(), ', ') .. ')',
          'WarningMsg'
        )
      end
      return apply_provider(args)
    end

    if not is_local(ctx) then
      -- Silent for remote callers, same reason as /model: the typed endpoint
      -- PUT /session/:id/provider is where a remote switch reports its verdict.
      return nil
    end

    -- No args: show selection UI
    local names = provider_list.list()
    if #names == 0 then
      return M.notify(ctx, 'No providers available', 'WarningMsg')
    end

    -- Entries are tables, not plain names: the row reads the display name
    -- while the value handed to `apply_provider` stays the module name, which
    -- is what the session stores and what `api_key` is keyed by. Passing bare
    -- names would either show the raw module name or write a display name
    -- into the session, and the two must not mix.
    local items = {}
    for _, name in ipairs(names) do
      table.insert(items, {
        name = name,
        label = provider_list.display_name(name) or name,
      })
    end
    table.sort(items, function(a, b)
      if a.label == b.label then
        return a.name < b.name
      end
      return a.label < b.label
    end)

    vim.ui.select(items, {
      prompt = 'Select provider: ',
      format_item = function(item)
        return item.label
      end,
    }, function(choice)
      if choice then
        apply_provider(choice.name)
      end
    end)
  end,
}

--- /reasoning [level] - Set the reasoning effort of the session
---
--- The level is stored verbatim and rendered as its own pill in the prompt
--- window title. `off`/`none` (or no level at all) clears it, which removes the
--- pill: a provider with no reasoning knob and a provider at its default would
--- otherwise both look "configured".
M._builtin_reasoning = {
  name = 'reasoning',
  description = 'Set reasoning effort (e.g. /reasoning high, /reasoning off)',
  builtin = true,
  handler = function(args, ctx)
    local sessions = require('chat.sessions')
    local windows = require('chat.windows')

    if sessions.is_in_progress(ctx.session) then
      return M.notify(ctx, 'Request in progress.', 'WarningMsg')
    end

    local levels = { 'low', 'medium', 'high' }

    --- @param value string new level, '' to clear
    local function apply_effort(value)
      sessions.set_session_reasoning_effort(ctx.session, value)
      -- The effort pill lives in the prompt window title only, next to the
      -- provider and model pills.
      windows.redraw_title(ctx.session)
      if value == '' then
        return M.notify(ctx, 'Reasoning effort: default')
      end
      return M.notify(ctx, 'Reasoning effort: ' .. value)
    end

    local arg = vim.trim(args or ''):lower()
    if arg ~= '' then
      if arg == 'off' or arg == 'none' or arg == 'default' then
        return apply_effort('')
      end
      -- Only the portable levels are accepted. Provider-specific dialects
      -- exist, but a value that no provider understands would sit in the
      -- title forever while every request silently ignored it.
      if not vim.tbl_contains(levels, arg) then
        return M.notify(
          ctx,
          'Unknown reasoning effort: ' .. arg .. ' (use '
            .. table.concat(levels, ', ') .. ', or off)',
          'WarningMsg'
        )
      end
      return apply_effort(arg)
    end

    if not is_local(ctx) then
      -- Silent for remote callers, same as /model and /provider: a usage
      -- string would land in the message list.
      return nil
    end

    vim.ui.select(levels, {
      prompt = 'Select reasoning effort: ',
    }, function(choice)
      if choice then
        apply_effort(choice)
      end
    end)
    -- nil: the selection callback runs later and reports through its receipt
  end,
}

--- /cwd <path> - Change working directory
M._builtin_cwd = {
  name = 'cwd',
  description = 'Change working directory (e.g. /cwd /tmp)',
  builtin = true,
  handler = function(args, ctx)
    local sessions = require('chat.sessions')
    local windows = require('chat.windows')

    if sessions.is_in_progress(ctx.session) then
      return M.notify(ctx, 'Request in progress.', 'WarningMsg')
    end

    if not args or #args == 0 then
      return M.notify(ctx, 'Usage: /cwd <directory>', 'WarningMsg')
    end

    -- Resolve relative paths against the session cwd instead of the editor
    -- cwd, so `/cwd ../foo` walks up from where this session actually works.
    local util = require('chat.util')
    local base = sessions.getcwd(ctx.session) or vim.fn.getcwd()
    local dir = util.resolve(vim.fn.expand(args), base)
    if not dir or vim.fn.isdirectory(dir) ~= 1 then
      return M.notify(
        ctx,
        'Not a valid directory: ' .. (dir or args),
        'WarningMsg'
      )
    end

    sessions.change_cwd(ctx.session, dir)
    -- cwd is rendered as a pill in the prompt window title.
    windows.redraw_title(ctx.session)
    return M.notify(ctx, 'CWD: ' .. dir)
  end,
}

--- /pin - Toggle pin status
M._builtin_pin = {
  name = 'pin',
  description = 'Toggle pin status of current session',
  builtin = true,
  handler = function(_, ctx)
    local sessions = require('chat.sessions')
    local current = sessions.get_session_pin(ctx.session)
    sessions.set_session_pin(ctx.session, not current)
    require('chat.sessions.storage').write_cache(ctx.session)
    return M.notify(ctx, current and 'Unpinned' or 'Pinned')
  end,
}

--- /title [text] - Set session title
M._builtin_title = {
  name = 'title',
  description = 'Set session title (e.g. /title My Chat)',
  builtin = true,
  handler = function(args, ctx)
    local sessions = require('chat.sessions')
    local windows = require('chat.windows')

    --- The session title is the first pill of the *result* window title,
    --- while the prompt window only carries provider/model, cwd and
    --- integrations. Both titles therefore have to be rebuilt: redraw_title()
    --- alone leaves the result window showing the stale title.
    ---
    --- Neither title rebuild touches a session the desktop is not showing
    --- (see windows.redraw_title / set_result_win_title), so this stays a
    --- pure local repaint. The receipt goes through M.notify, which keeps it
    --- out of the session and answers remote callers with silence: they read
    --- the outcome off the HTTP status of PUT /session/:id/title instead.
    --- @param value string new session title
    --- @return nil Nothing appended to the session, for every origin
    local function apply_title(value)
      sessions.set_session_title(ctx.session, value)
      windows.redraw_title(ctx.session)
      windows.set_result_win_title(' chat.nvim ', ctx.session)
      return M.notify(ctx, 'Title: ' .. value)
    end

    if args and #args > 0 then
      return apply_title(args)
    end

    if not is_local(ctx) then
      -- No argument and no Neovim UI to ask: silent, so the remote caller is
      -- not handed a usage string that would land in the message list. The
      -- typed endpoint PUT /session/:id/title takes the title in its body and
      -- reports success by status code.
      return nil
    end

    -- No args: use vim.ui.input
    local old_title = sessions.get_session_title(ctx.session) or ''
    vim.ui.input({
      prompt = 'Session title: ',
      default = old_title,
    }, function(input)
      if input and #input > 0 then
        apply_title(input)
      end
    end)
    -- nil: the input callback runs later and reports through its own receipt
  end,
}

--- Label one whitelisted session for the `/session-allow` notice: the title
--- first, the id in parentheses.
---
--- The id is a timestamp nobody can recognise, so the title is the only
--- human-readable handle a session has and it leads the line. An untitled
--- session keeps the bare id instead of an empty `()`.
--- @param sessions table the chat.sessions module
--- @param id string session id
--- @return string
local function allowed_session_label(sessions, id)
  local title = vim.trim(sessions.get_session_title(id) or '')
  -- Newlines would break the line-per-entry notice layout; the title is
  -- free-form user input.
  title = title:gsub('[\r\n]+', ' ')
  if title == '' then
    return id
  end
  return title .. ' (' .. id .. ')'
end

--- /session-allow [id] - Allow a session to access this session
---
--- The whitelist belongs to the session being accessed: it lists the session
--- ids that may read it (`get_accessible_sessions`) and send messages into it
--- (`send_message_to_session`). It starts empty, so nothing reaches a fresh
--- session until it opts in here.
---
--- Both forms answer through the *notice* channel, never a receipt: the answer
--- IS the information the user came for, so it has to stay readable in the
--- result window and reachable through `GET /messages` / `@get_history`. A
--- receipt popup would be gone as soon as it scrolls away, and an assistant
--- message would be sent to the model and forwarded to bridged IM platforms.
--- The notice record carries no `role`, so `get_request_messages` skips it.
---
--- The listing is multi-line - a header followed by one `- title (id)` line
--- per allowed session - and granting an id answers with the same kind of
--- notice naming what was added, so the confirmation survives scrolling.
M._builtin_session_allow = {
  name = 'session-allow',
  description = 'Allow a session to access this session (e.g. /session-allow 2024-01-15-10-30-00)',
  builtin = true,
  complete = function()
    local ids = {}
    for id, _ in pairs(require('chat.sessions').get()) do
      table.insert(ids, id)
    end
    table.sort(ids)
    return ids
  end,
  handler = function(args, ctx)
    local sessions = require('chat.sessions')
    local id = vim.trim(args or '')

    if id == '' or id == 'status' then
      -- Notice-type: the whitelist listing is the answer itself, so it is
      -- stored as a UI-only notice (visible in the result window,
      -- `GET /messages` and `@get_history`, never sent to the model).
      local list = sessions.get_session_allowed_sessions(ctx.session) or {}
      local text
      if #list == 0 then
        text = 'Session access whitelist is empty. Add with /session-allow <session-id>'
      else
        -- One entry per line: a comma-joined single line stops being readable
        -- as soon as the titles are added to the ids.
        local lines = { 'Allowed sessions:' }
        for _, allowed in ipairs(list) do
          table.insert(lines, '- ' .. allowed_session_label(sessions, allowed))
        end
        text = table.concat(lines, '\n')
      end
      require('chat.sessions.notices').append(ctx.session, text)
      -- nil: the notice record above already displays it, so dispatch_skill
      -- must not append a second message (which would also reach the model).
      return nil
    end

    if id == ctx.session then
      return M.notify(
        ctx,
        'Cannot allow the current session itself: ' .. id,
        'WarningMsg'
      )
    end
    if not sessions.exists(id) then
      return M.notify(ctx, 'Unknown session: ' .. id, 'WarningMsg')
    end

    local already = sessions.is_session_allowed(ctx.session, id)
    sessions.allow_session_access(ctx.session, id)
    -- Notice-type, not a receipt: the confirmation belongs next to the listing
    -- it changes, so it has to survive the popup scrolling away.
    require('chat.sessions.notices').append(
      ctx.session,
      (already and 'Session already allowed: ' or 'Session allowed: ')
        .. allowed_session_label(sessions, id)
    )
    -- nil: the notice record above is the display.
    return nil
  end,
}

--- /image <path> [caption] - Attach a local image and send a turn
---
--- Content-type on purpose (not a state receipt): the picture IS the message
--- the model has to see, so it goes through the same content channel as a
--- normal user turn. Nothing is sent here directly - the result table asks
--- `windows.dispatch_skill` to append the user message and trigger the
--- request, exactly like a typed message would.
---
--- Paths are stored resolved (absolute): a later `/cwd` must not silently
--- point an already-sent message at a different file.
M._builtin_image = {
  name = 'image',
  description = 'Send an image to the model (e.g. /image shot.png what is this?)',
  builtin = true,
  handler = function(args, ctx)
    local images = require('chat.protocol.images')
    local sessions = require('chat.sessions')

    local trimmed = vim.trim(args or '')

    -- No argument or `status`: report the current settings. State-type
    -- receipt (M.notify returns nil), so nothing lands in the history.
    if trimmed == '' or trimmed == 'status' then
      return M.notify(ctx, images.status_text())
    end

    -- Split the path from the caption. A quoted path allows spaces in file
    -- names: /image "my shot.png" why is this failing?
    local path, caption
    local quoted, after_quoted = trimmed:match('^"([^"]+)"%s*(.*)$')
    if quoted then
      path, caption = quoted, after_quoted
    else
      local first, remainder = trimmed:match('^(%S+)%s*(.*)$')
      path, caption = first, remainder
    end
    caption = vim.trim(caption or '')

    if not path or path == '' then
      return M.notify(ctx, 'Usage: /image <path> [caption]', 'WarningMsg')
    end

    -- Validate through the same gate the protocol layer uses on send: an
    -- unusable path is refused here with its reason instead of queuing a turn
    -- that fails a second later.
    local cwd = sessions.getcwd(ctx.session)
    local info, err = images.validate({ path = path }, cwd, ctx.session)
    if not info then
      return M.notify(ctx, err or ('Invalid image: ' .. path), 'WarningMsg')
    end

    -- Content-type: the message carries the reference, the request body is
    -- built with the base64 payload by the protocol layer.
    return {
      content = caption,
      images = { { path = info.full, media_type = info.media_type } },
      role = 'user',
      request = true,
    }
  end,
}

--- /retry - Retry last request
M._builtin_retry = {
  name = 'retry',
  description = 'Retry last request',
  builtin = true,
  handler = function(_, ctx)
    local sessions = require('chat.sessions')
    if sessions.is_in_progress(ctx.session) then
      return M.notify(ctx, 'Request in progress.', 'WarningMsg')
    end

    local jobid = sessions.retry(ctx.session)
    if not (jobid and jobid > 0) then
      return M.notify(ctx, 'Nothing to retry', 'WarningMsg')
    end

    -- The spinner animates the local result window title only: a remote
    -- retry of another session has no local animation to drive.
    if is_local(ctx) then
      require('chat.spinners').start()
    end
    -- No request-triggering table return: the LLM call is already running,
    -- the client sees in_progress.
    return M.notify(ctx, 'Retrying...')
  end,
}

--- /restart - Restart Neovim via :restart (Neovim 0.12+)
---
--- Origin-agnostic on purpose: chat.nvim is frequently driven from Feishu or
--- Nova over HTTP, and a restart is a perfectly reasonable request from there.
--- Blocking it would only force a trip to the desktop for something the remote
--- client can legitimately ask for. The single guard is an in-flight request.
M._builtin_restart = {
  name = 'restart',
  description = 'Restart Neovim (requires Neovim 0.12+)',
  builtin = true,
  handler = function(_, ctx)
    local sessions = require('chat.sessions')

    -- A restart mid-stream discards the in-flight reply, exactly like /clear
    -- would. This is the only refusal: it protects the answer the user is
    -- waiting for, not the caller's identity.
    if sessions.is_in_progress(ctx.session) then
      return M.notify(ctx, 'Request in progress.', 'WarningMsg')
    end

    -- :restart only exists since Neovim 0.12. Reporting this on the content
    -- channel would write the text into the LLM history; a receipt is right.
    -- exists() returns 2 for a full match and 1 for an abbreviation, so any
    -- non-zero value means the command can be run.
    if vim.fn.exists(':restart') == 0 then
      return M.notify(
        ctx,
        '/restart requires Neovim 0.12+ (no :restart command)',
        'WarningMsg'
      )
    end

    -- Deferred on purpose: :restart re-execs Neovim. Running it inline would
    -- tear the process down before dispatch_skill clears the prompt and
    -- before this receipt reaches the popup.
    vim.defer_fn(function()
      local ok, err = pcall(vim.cmd, 'restart')
      if not ok then
        require('chat.log').notify(
          'Restart failed: ' .. tostring(err),
          'ErrorMsg'
        )
      end
    end, 200)

    -- Local: a popup receipt. Remote: silent (see M.notify), the restart
    -- itself still happens.
    return M.notify(ctx, 'Restarting Neovim...')
  end,
}

--- /help - List all available skills
M._builtin_help = {
  name = 'help',
  description = 'Show available skills',
  builtin = true,
  handler = function(_, _)
    local skills = M.list()
    local lines = { '## Available skills', '' }
    for _, skill in ipairs(skills) do
      local tag = skill.builtin and '' or ' (user)'
      table.insert(
        lines,
        string.format('- **/%s**%s - %s', skill.name, tag, skill.description)
      )
    end
    table.insert(lines, '')
    table.insert(lines, 'Type `/name` in the prompt window to use a skill.')
    -- Content channel only: the appended session message is the display.
    return table.concat(lines, '\n')
  end,
}

--- Auto-load user skills from lua/chat/skills/*.lua
--- Each file should return a ChatSkill table.
function M.autoload()
  local files = vim.api.nvim_get_runtime_file('lua/chat/skills/*.lua', true)
  for _, f in ipairs(files) do
    local name = vim.fn.fnamemodify(f, ':t:r')
    -- Skip README (documentation only, not a real skill)
    if name ~= 'README' then
      local module = 'chat.skills.' .. name
      local ok, skill = pcall(require, module)
      if ok and skill and type(skill) == 'table' then
        if type(skill.name) == 'string' and type(skill.handler) == 'function' then
          M.register(skill)
          log.debug('[Skills] autoloaded: /' .. skill.name .. ' from ' .. module)
        end
      elseif not ok then
        log.error('[Skills] failed to load ' .. module .. ': ' .. tostring(skill))
      end
    end
  end
end

--- Initialize built-in skills, then autoload user skills
function M.init()
  for _, key in ipairs({
    'clear',
    'new',
    'delete',
    'trash',
    'restore',
    'model',
    'provider',
    'reasoning',
    'cwd',
    'pin',
    'title',
    'session_allow',
    'image',
    'retry',
    'restart',
    'help',
  }) do
    local skill = M['_builtin_' .. key]
    if skill then
      M.register(skill)
    end
  end

  M.autoload()
end

return M

