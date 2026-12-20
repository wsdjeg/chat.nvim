local M = {}

local config = require('chat.config')
local sessions = require('chat.sessions')
local integrations = require('chat.integrations')
local providers = require('chat.providers')
local title = require('chat.windows.title')
local complete = require('chat.windows.complete')
local quota = require('chat.quota')

-- Placeholder shown when the prompt buffer is empty. It is rendered as
-- virtual text only, so it never leaks into get_content().
M.placeholder = '输入消息...'

-- Plain placeholder highlight: used in Insert mode, where the prompt window
-- has no CursorLine to blend with.
local COMMENT_HL = 'Comment'

-- 'completefunc' for the prompt buffer: CTRL-X CTRL-U completes skill names
-- (and skill arguments) via chat.windows.complete.
M.completefunc_name = complete.option_value()

-- Prompt window state
local prompt_win = -1
local prompt_buf = -1
local placeholder_ns = vim.api.nvim_create_namespace('chat.nvim.prompt')

-- Separator between the pills of the plain-text title, and separator between
-- the values inside one pill. They must differ: ` | ` marks a pill boundary
-- (see `join_labels`), so a pill that contained a pipe would make the
-- plain-text title unparseable. The middle dot is the value separator the rest
-- of the plugin already uses (`chat.usage.summary`, the schedule tool).
local PILL_SEP = ' | '
local VALUE_SEP = ' · '

--- Pick the placeholder highlight group for the current editor state.
--- - Insert mode: plain Comment, because CursorLine is not drawn there.
--- - Normal mode with 'cursorline': dedicated group whose foreground matches
---   Comment and whose background matches CursorLine, so the placeholder does
---   not punch a hole into the cursor line.
--- - Normal mode without 'cursorline': plain Comment.
--- @return string highlight group name
function M.placeholder_hl()
  if vim.api.nvim_get_mode().mode:sub(1, 1) == 'i' then
    return COMMENT_HL
  end
  if
    vim.api.nvim_win_is_valid(prompt_win)
    and vim.api.nvim_get_option_value('cursorline', { win = prompt_win })
  then
    return config.config.highlights.placeholder or COMMENT_HL
  end
  return COMMENT_HL
end

--- Get the namespace used by the placeholder extmark (mainly for tests).
--- @return number
function M.get_placeholder_ns()
  return placeholder_ns
end

--- Wrap a value into a pill label, or nil when there is nothing to show.
--- The surrounding spaces are the padding that fills the pill; `title.build`
--- skips nil and blank labels, so "unset" collapses to no pill at all.
--- @param value string|nil raw value
--- @return string|nil padded label
local function pill(value)
  local text = vim.trim(value or '')
  if text == '' then
    return nil
  end
  return ' ' .. text .. ' '
end

--- Build the labels shown as pills in the prompt window title.
-- The session title is intentionally left out: it is already shown in the
-- result window title, and both windows are stacked vertically, so repeating
-- it only eats horizontal space.
--
-- One pill per piece of session context, same visual language as the result
-- window:
--   1. `<provider>`
--   2. `<model>`
--   3. `<reasoning effort>`
--   4. `<cwd>`
--   5. `<integration> · <integration>...`
--   6. `<5h quota> · <7d quota>` (only for providers that publish a usage
--      endpoint, see chat.quota; a provider publishing more windows adds
--      them inside the same pill, e.g. OpenCode Go's monthly `1m`)
--
-- Pills 5 and 6 hold several values each, joined by a middle dot. They must
-- not use a pipe: `join_labels` joins the pills themselves with ` | `, so a
-- pipe inside one pill would read as a pill boundary and the two readings
-- would be indistinguishable in the plain-text title.
--
-- provider, model and reasoning effort used to share a single pill joined by
-- `|`, which made a model switch repaint the provider text as well and left
-- no room for the effort at all. Each one is its own badge now, so the title
-- reads as a row of independent switches and a reader can tell them apart at
-- a glance.
--
-- The provider pill shows `display_name` when the module declares one, and
-- falls back to the module name otherwise (`chat.providers.display_name`).
-- Only the rendering changes: the session keeps storing the module name, and
-- `quota.label` is still asked with it, because the snapshot cache is keyed
-- by module name.
--
-- Blank labels are skipped by `title.build`, so a session without a cwd,
-- without integrations or without a reasoning effort shows fewer pills
-- instead of empty badges. The quota pill sits last and reads a cached
-- snapshot only - `quota.refresh()` is what fetches, and it is called from the
-- repaint paths rather than from this builder, which must stay free of I/O.
-- @param session string session id
-- @return string|nil provider pill label
-- @return string|nil model pill label
-- @return string|nil reasoning effort pill label
-- @return string|nil cwd pill label
-- @return string|nil integrations pill label
-- @return string|nil quota pill label
local function pill_labels(session)
  local provider_name = sessions.get_session_provider(session)
  local provider = pill(providers.display_name(provider_name))
  local model = pill(sessions.get_session_model(session))
  -- '' means "no reasoning" (or a provider without such a knob), so the pill
  -- disappears instead of advertising a level nothing is using.
  local effort = pill(sessions.get_session_reasoning_effort(session))

  -- A brand-new session can still be missing both provider and model (a
  -- remote caller may create one before picking either). Keep one pill then,
  -- otherwise the title would be nothing but border glyphs.
  if not provider and not model then
    provider = ' chat.nvim '
  end

  local integration_labels = {}
  for _, i in ipairs(integrations.get_integrations(session) or {}) do
    table.insert(integration_labels, i)
  end
  local integration
  if #integration_labels > 0 then
    integration = ' ' .. table.concat(integration_labels, VALUE_SEP) .. ' '
  end

  return provider,
    model,
    effort,
    pill(sessions.getcwd(session)),
    integration,
    pill(quota.label(provider_name))
end

--- Join the non-blank labels with ` | `.
--- Declared varargs on purpose: `pill_labels()` returns nil for optional
--- fields, and `ipairs`/`#` would silently drop everything after the first
--- gap (provider set, model unset, effort set is a real state).
--- @param ... string|nil labels, already padded
--- @return string
local function join_labels(...)
  local parts = {}
  for i = 1, select('#', ...) do
    local label = select(i, ...)
    if type(label) == 'string' and vim.trim(label) ~= '' then
      table.insert(parts, vim.trim(label))
    end
  end
  return table.concat(parts, PILL_SEP)
end

--- Build the plain title text, pills joined by ` | `.
--- Kept for callers/tests that only need the words, not the pill layout.
--- @param session string session id
--- @return string title text
function M.build_title(session)
  return join_labels(pill_labels(session))
end

--- Build the full title chunk list (one pill per context field, joined by
--- border connectors).
--- @param session string session id
--- @return table[]
function M.build_title_chunks(session)
  return title.build(pill_labels(session))
end

--- Check whether the prompt buffer holds no user text.
--- @return boolean
local function is_empty()
  if not vim.api.nvim_buf_is_valid(prompt_buf) then
    return false
  end
  local lines = vim.api.nvim_buf_get_lines(prompt_buf, 0, -1, false)
  if #lines > 1 then
    return false
  end
  return lines[1] == ''
end

--- Draw or clear the placeholder virtual text.
function M.render_placeholder()
  if not vim.api.nvim_buf_is_valid(prompt_buf) then
    return
  end

  pcall(vim.api.nvim_buf_clear_namespace, prompt_buf, placeholder_ns, 0, -1)

  if not is_empty() then
    return
  end

  pcall(vim.api.nvim_buf_set_extmark, prompt_buf, placeholder_ns, 0, 0, {
    virt_text = { { M.placeholder, M.placeholder_hl() } },
    virt_text_pos = 'overlay',
  })
end

--- Refresh the placeholder whenever the prompt content, the mode, or the
--- 'cursorline' setting changes.
--- @param buf number buffer handle
local function attach_placeholder_autocmds(buf)
  local group = vim.api.nvim_create_augroup(
    'chat_nvim_prompt_' .. tostring(buf),
    { clear = true }
  )
  vim.api.nvim_create_autocmd({
    'TextChanged',
    'TextChangedI',
    'TextChangedP',
    'ModeChanged',
    'InsertEnter',
    'InsertLeave',
    'BufEnter',
    'WinEnter',
    'OptionSet',
  }, {
    group = group,
    buffer = buf,
    callback = function()
      M.render_placeholder()
    end,
  })
end

function M.get_win()
  return prompt_win
end

function M.get_buf()
  return prompt_buf
end

function M.set_win(win)
  prompt_win = win
end

function M.set_buf(buf)
  prompt_buf = buf
end

function M.is_valid()
  return vim.api.nvim_win_is_valid(prompt_win)
end

function M.is_buf_valid()
  return vim.api.nvim_buf_is_valid(prompt_buf)
end

function M.close()
  if vim.api.nvim_win_is_valid(prompt_win) then
    vim.api.nvim_win_close(prompt_win, true)
    prompt_win = -1
  end
  if vim.api.nvim_buf_is_valid(prompt_buf) then
    prompt_buf = -1
  end
end

function M.redraw_title(session)
  if not vim.api.nvim_win_is_valid(prompt_win) then
    return
  end

  -- The quota pill reads a cached snapshot, so a stale one has to be refetched
  -- somewhere: this is the single funnel every repaint goes through (provider
  -- switch, model switch, cwd change, session switch), and `quota.refresh()`
  -- is a no-op for unsupported providers, while a fetch is in flight, and
  -- while the snapshot is younger than its TTL. When fresh numbers arrive the
  -- callback repaints once more, which by then finds the cache warm.
  quota.refresh(sessions.get_session_provider(session))

  vim.api.nvim_win_set_config(prompt_win, {
    title = M.build_title_chunks(session),
    title_pos = 'center',
  })
end

function M.create_buffer()
  prompt_buf = vim.api.nvim_create_buf(false, false)
  vim.api.nvim_set_option_value('buftype', 'nofile', { buf = prompt_buf })
  -- Enable CTRL-X CTRL-U skill completion in the prompt buffer.
  vim.api.nvim_set_option_value('completefunc', M.completefunc_name, {
    buf = prompt_buf,
  })
  -- Created after attach_placeholder_autocmds, which clears this group.
  attach_placeholder_autocmds(prompt_buf)
  -- 'completefunc' caches the context of a round between its two phases; drop
  -- it when the buffer goes away so the cache cannot accumulate stale entries.
  vim.api.nvim_create_autocmd('BufWipeout', {
    group = 'chat_nvim_prompt_' .. tostring(prompt_buf),
    buffer = prompt_buf,
    once = true,
    callback = function()
      complete.forget(prompt_buf)
    end,
  })
  M.render_placeholder()
  return prompt_buf
end

function M.open_window(buf, start_col, start_row, screen_width, session)
  prompt_win = vim.api.nvim_open_win(buf, true, {
    relative = 'editor',
    border = config.config.border,
    title = M.build_title_chunks(session),
    title_pos = 'center',
    col = start_col,
    row = start_row,
    width = screen_width,
    height = 3,
  })

  vim.api.nvim_set_option_value(
    'winhighlight',
    config.config.winhighlight,
    { win = prompt_win }
  )
  vim.api.nvim_set_option_value('wrap', true, { win = prompt_win })
  vim.api.nvim_set_option_value('linebreak', false, { win = prompt_win })
  vim.api.nvim_set_option_value('number', false, { win = prompt_win })
  vim.api.nvim_set_option_value('list', false, { win = prompt_win })
  vim.api.nvim_set_option_value('signcolumn', 'yes', { win = prompt_win })

  -- The title above was painted from whatever the quota cache held (nothing on
  -- a cold start), so ask for a snapshot now. The answer repaints the title.
  quota.refresh(sessions.get_session_provider(session))

  M.render_placeholder()

  return prompt_win
end

function M.focus()
  if vim.api.nvim_win_is_valid(prompt_win) then
    vim.api.nvim_set_current_win(prompt_win)
  end
end

function M.get_content()
  if not vim.api.nvim_buf_is_valid(prompt_buf) then
    return {}
  end
  return vim.api.nvim_buf_get_lines(prompt_buf, 0, -1, false)
end

function M.clear()
  if vim.api.nvim_buf_is_valid(prompt_buf) then
    vim.api.nvim_buf_set_lines(prompt_buf, 0, -1, false, {})
    M.render_placeholder()
  end
end

return M

