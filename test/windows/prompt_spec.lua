local lu = require('luaunit')
local config = require('chat.config')
local prompt = require('chat.windows.prompt')
local sessions = require('chat.sessions')
local integrations = require('chat.integrations')
local title_mod = require('chat.windows.title')
local quota = require('chat.quota')

TestWindowsPrompt = {}

function TestWindowsPrompt:setUp()
  config.setup({
    storage_dir = vim.fn.tempname(),
    allowed_path = vim.fs.normalize(vim.fn.getcwd()),
    border = 'single',
    highlights = {
      title_badge = 'Normal',
      title = 'Normal',
      placeholder = 'ChatNvimPlaceholder',
    },
    winhighlight = '',
  })
  sessions.get_session_title = function() return 't' end
  -- `openai` declares `display_name = 'OpenAI'`, so the provider pill reads
  -- the readable name while the session keeps the module name.
  sessions.get_session_provider = function() return 'openai' end
  sessions.get_session_model = function() return 'gpt' end
  sessions.get_session_reasoning_effort = function() return '' end
  sessions.getcwd = function() return vim.fn.getcwd() end
  integrations.get_integrations = function() return {} end
  -- Quota is a network read: the title builder must never trigger it, and the
  -- open/redraw paths that do are stubbed out per test where it matters.
  self.quota_label = quota.label
  self.quota_refresh = quota.refresh
  quota.label = function() return nil end
  quota.refresh = function() return false end

  self.buf = prompt.create_buffer()
end

function TestWindowsPrompt:tearDown()
  quota.label = self.quota_label
  quota.refresh = self.quota_refresh
  prompt.close()
  if vim.api.nvim_buf_is_valid(self.buf) then
    vim.api.nvim_buf_delete(self.buf, { force = true })
  end
end

function TestWindowsPrompt:testCreateBuffer()
  lu.assertTrue(vim.api.nvim_buf_is_valid(self.buf))
  lu.assertEquals('nofile', vim.api.nvim_get_option_value('buftype', { buf = self.buf }))
end

function TestWindowsPrompt:testOpenWindow()
  local win = prompt.open_window(self.buf, 0, 0, 40, 'sess')
  lu.assertTrue(vim.api.nvim_win_is_valid(win))
end

function TestWindowsPrompt:testFocus()
  prompt.open_window(self.buf, 0, 0, 40, 'sess')
  prompt.focus()
  lu.assertTrue(vim.api.nvim_win_is_valid(prompt.get_win()))
end

function TestWindowsPrompt:testGetContentAndClear()
  vim.api.nvim_buf_set_lines(self.buf, 0, -1, false, { 'hello', 'world' })
  local content = prompt.get_content()
  lu.assertEquals('hello', content[1])
  prompt.clear()
  local after = prompt.get_content()
  lu.assertEquals(1, #after)
  lu.assertEquals('', after[1])
end

function TestWindowsPrompt:testRedrawTitle()
  prompt.open_window(self.buf, 0, 0, 40, 'sess')
  prompt.redraw_title('sess')
  lu.assertTrue(vim.api.nvim_win_is_valid(prompt.get_win()))
end

function TestWindowsPrompt:testRedrawTitleNoWindow()
  prompt.set_win(-1)
  prompt.redraw_title('sess')
end

function TestWindowsPrompt:testClose()
  prompt.open_window(self.buf, 0, 0, 40, 'sess')
  prompt.close()
  lu.assertFalse(vim.api.nvim_win_is_valid(prompt.get_win()))
end

function TestWindowsPrompt:testIsValidWithoutWindow()
  prompt.set_win(-1)
  lu.assertFalse(prompt.is_valid())
end

function TestWindowsPrompt:testGetWinAndBuf()
  prompt.set_win(-1)
  prompt.set_buf(-1)
  lu.assertEquals(-1, prompt.get_win())
  lu.assertEquals(-1, prompt.get_buf())
end

-- Title composition ----------------------------------------------------------
-- The prompt window title no longer repeats the session title nor contains
-- the "Input" label: it only carries provider / model / cwd / integrations,
-- wrapped in the same powerline badges the result window uses.
--
-- Since the pills are separate chunks joined by a border connector, tests
-- flatten them back into one string to assert on the words.
--
-- Every built-in provider declares a `display_name`, so the provider pill
-- shows the readable name (`openai` renders as `OpenAI`, `opencode_go` as
-- `OpenCode Go`). The fallback to the module name is covered separately with
-- a fake module that declares none.

--- Concatenate all title chunk texts into a single readable string.
--- @param chunks table[] window title chunks
--- @return string
local function title_text(chunks)
  local text = ''
  for _, part in ipairs(chunks or {}) do
    text = text .. tostring(part[1])
  end
  return text
end

--- Return the label text of every pill in a title chunk list.
---
--- Each pill is three chunks (badge, label, badge) and pills are separated by
--- one connector, so the labels sit at indices 2, 6, 10, ...
--- @param chunks table[] window title chunks
--- @return string[]
local function pill_labels_of(chunks)
  local labels = {}
  for i = 2, #chunks, 4 do
    table.insert(labels, vim.trim(tostring(chunks[i][1])))
  end
  return labels
end

function TestWindowsPrompt:testBuildTitleSeparatesProviderAndModel()
  local title = prompt.build_title('sess')
  lu.assertStrContains(title, 'OpenAI | gpt')
end

function TestWindowsPrompt:testBuildTitleIncludesReasoningEffort()
  sessions.get_session_reasoning_effort = function() return 'high' end
  local title = prompt.build_title('sess')
  lu.assertStrContains(title, 'OpenAI | gpt | high')
end

function TestWindowsPrompt:testBuildTitleOmitsEmptyReasoningEffort()
  sessions.get_session_reasoning_effort = function() return '' end
  local title = prompt.build_title('sess')
  lu.assertNotStrContains(title, 'gpt |  ')
  lu.assertStrContains(title, 'OpenAI | gpt')
end

function TestWindowsPrompt:testWindowTitleSeparatesProviderModelEffort()
  sessions.get_session_reasoning_effort = function() return 'medium' end
  prompt.open_window(self.buf, 0, 0, 80, 'sess')
  local conf = vim.api.nvim_win_get_config(prompt.get_win())
  -- provider, model, effort and cwd: four pills, three connectors
  lu.assertEquals(15, #conf.title)
  local labels = pill_labels_of(conf.title)
  lu.assertEquals('OpenAI', labels[1])
  lu.assertEquals('gpt', labels[2])
  lu.assertEquals('medium', labels[3])
  lu.assertEquals(vim.fn.getcwd(), labels[4])
end

function TestWindowsPrompt:testWindowTitleOmitsEffortPillWhenUnset()
  sessions.get_session_reasoning_effort = function() return '' end
  prompt.open_window(self.buf, 0, 0, 80, 'sess')
  local conf = vim.api.nvim_win_get_config(prompt.get_win())
  local labels = pill_labels_of(conf.title)
  lu.assertEquals(3, #labels)
  lu.assertEquals('OpenAI', labels[1])
  lu.assertEquals('gpt', labels[2])
end

function TestWindowsPrompt:testBuildTitleHasNoInputLabel()
  local title = prompt.build_title('sess')
  lu.assertNotStrContains(title, 'Input')
end

function TestWindowsPrompt:testBuildTitleOmitsSessionTitle()
  sessions.get_session_title = function() return 'My Session' end
  local title = prompt.build_title('sess')
  lu.assertNotStrContains(title, 'My Session')
  lu.assertStrContains(title, 'OpenAI | gpt')
end

function TestWindowsPrompt:testBuildTitleWithIntegrations()
  integrations.get_integrations = function() return { 'discord', 'lark' } end
  local title = prompt.build_title('sess')
  lu.assertStrContains(title, 'discord · lark')
end

function TestWindowsPrompt:testBuildTitleFallback()
  sessions.get_session_provider = function() return '' end
  sessions.get_session_model = function() return '' end
  sessions.getcwd = function() return '' end
  local title = prompt.build_title('sess')
  lu.assertStrContains(title, 'chat.nvim')
end

function TestWindowsPrompt:testWindowTitleUsesBuildTitle()
  prompt.open_window(self.buf, 0, 0, 40, 'sess')
  local conf = vim.api.nvim_win_get_config(prompt.get_win())
  local labels = pill_labels_of(conf.title)
  lu.assertEquals('OpenAI', labels[1])
  lu.assertEquals('gpt', labels[2])
  lu.assertNotStrContains(title_text(conf.title), 'Input')
end

function TestWindowsPrompt:testWindowTitleHasBadges()
  prompt.open_window(self.buf, 0, 0, 40, 'sess')
  local conf = vim.api.nvim_win_get_config(prompt.get_win())
  -- provider, model and cwd are three separate pills joined by two
  -- connectors: 3+1+3+1+3
  lu.assertEquals(11, #conf.title)
  -- powerline glyphs on both sides, same as the result window
  lu.assertEquals('\238\130\182', conf.title[1][1])
  lu.assertEquals('\238\130\180', conf.title[3][1])
  lu.assertEquals('\238\130\182', conf.title[5][1])
  lu.assertEquals('\238\130\180', conf.title[7][1])
  lu.assertEquals('\238\130\182', conf.title[9][1])
  lu.assertEquals('\238\130\180', conf.title[11][1])
end

function TestWindowsPrompt:testWindowTitleAddsIntegrationsPill()
  integrations.get_integrations = function() return { 'discord', 'lark' } end
  prompt.open_window(self.buf, 0, 0, 40, 'sess')
  local conf = vim.api.nvim_win_get_config(prompt.get_win())
  -- four pills joined by three connectors: 3+1+3+1+3+1+3
  lu.assertEquals(15, #conf.title)
  lu.assertStrContains(title_text(conf.title), 'discord · lark')
end

function TestWindowsPrompt:testWindowTitleConnectorUsesTopBorder()
  prompt.open_window(self.buf, 0, 0, 40, 'sess')
  local conf = vim.api.nvim_win_get_config(prompt.get_win())
  -- setUp configures border = 'single', so the gap repeats the top edge
  lu.assertEquals(string.rep('─', title_mod.CONNECTOR_WIDTH), conf.title[4][1])
  lu.assertEquals('FloatBorder', conf.title[4][2])
end

function TestWindowsPrompt:testWindowTitleSkipsBlankPills()
  sessions.getcwd = function() return '' end
  integrations.get_integrations = function() return {} end
  prompt.open_window(self.buf, 0, 0, 40, 'sess')
  local conf = vim.api.nvim_win_get_config(prompt.get_win())
  -- no cwd, no integrations and no reasoning effort: the provider and model
  -- pills are left, joined by one connector (3+1+3)
  lu.assertEquals(7, #conf.title)
  lu.assertEquals('\238\130\182', conf.title[1][1])
  lu.assertEquals('\238\130\180', conf.title[3][1])
end

function TestWindowsPrompt:testRedrawTitleKeepsBadges()
  prompt.open_window(self.buf, 0, 0, 40, 'sess')
  prompt.redraw_title('sess')
  local conf = vim.api.nvim_win_get_config(prompt.get_win())
  -- provider + model + cwd after the redraw: 3+1+3+1+3
  lu.assertEquals(11, #conf.title)
  lu.assertEquals('\238\130\182', conf.title[1][1])
  lu.assertEquals('\238\130\180', conf.title[3][1])
end

-- Quota pill ----------------------------------------------------------------
-- The subscription quota meters (5h / 7d) are the last pill, and only for
-- providers that publish a usage endpoint. The title builder reads a cached
-- snapshot: `quota.label` is pure, `quota.refresh` is what fetches.

function TestWindowsPrompt:testBuildTitleAppendsQuotaPillLast()
  sessions.get_session_provider = function() return 'opencode_go' end
  sessions.getcwd = function() return '' end
  quota.label = function() return '5h 30% · 7d 50%' end
  local title = prompt.build_title('sess')
  lu.assertEquals('OpenCode Go | gpt | 5h 30% · 7d 50%', title)
end

function TestWindowsPrompt:testBuildTitleUsesProviderDisplayName()
  -- The pill reads the provider's own `display_name`, while the session keeps
  -- storing the module name and the quota snapshot is still keyed by it.
  package.preload['chat.providers.display_fake'] = function()
    return { display_name = 'Display Fake' }
  end
  package.loaded['chat.providers.display_fake'] = nil
  sessions.get_session_provider = function() return 'display_fake' end
  sessions.getcwd = function() return '' end
  quota.label = function() return '5h 30% · 7d 50%' end
  local title = prompt.build_title('sess')
  lu.assertEquals('Display Fake | gpt | 5h 30% · 7d 50%', title)
  package.preload['chat.providers.display_fake'] = nil
  package.loaded['chat.providers.display_fake'] = nil
end

function TestWindowsPrompt:testProviderPillFallsBackToModuleName()
  -- A provider without `display_name` (or an unknown one) keeps showing the
  -- module name, so no pill ever disappears from the title.
  package.preload['chat.providers.nameless_fake'] = function()
    return {}
  end
  package.loaded['chat.providers.nameless_fake'] = nil
  sessions.get_session_provider = function() return 'nameless_fake' end
  local title = prompt.build_title('sess')
  lu.assertStrContains(title, 'nameless_fake | gpt')
  package.preload['chat.providers.nameless_fake'] = nil
  package.loaded['chat.providers.nameless_fake'] = nil
end

function TestWindowsPrompt:testQuotaIsRequestedByIdModuleName()
  -- The quota cache is keyed by the module name, never by the display name.
  local requested = {}
  quota.refresh = function(provider)
    table.insert(requested, provider)
    return false
  end
  package.preload['chat.providers.display_fake'] = function()
    return {
      display_name = 'Display Fake',
      usage = { url = 'https://example.com/usage' },
    }
  end
  package.loaded['chat.providers.display_fake'] = nil
  sessions.get_session_provider = function() return 'display_fake' end
  prompt.open_window(self.buf, 0, 0, 40, 'sess')
  lu.assertEquals({ 'display_fake' }, requested, 'quota keyed by module name')
  package.preload['chat.providers.display_fake'] = nil
  package.loaded['chat.providers.display_fake'] = nil
end

function TestWindowsPrompt:testBuildTitleOmitsQuotaPillWhenUnavailable()
  -- No snapshot yet (or a provider without a usage endpoint): no empty badge.
  quota.label = function() return nil end
  local title = prompt.build_title('sess')
  lu.assertNotStrContains(title, '5h')
  lu.assertNotStrContains(title, '7d')
end

function TestWindowsPrompt:testWindowTitleShowsQuotaPill()
  sessions.get_session_provider = function() return 'opencode_go' end
  quota.label = function() return '5h 30% · 7d 50%' end
  prompt.open_window(self.buf, 0, 0, 80, 'sess')
  local conf = vim.api.nvim_win_get_config(prompt.get_win())
  local labels = pill_labels_of(conf.title)
  -- provider, model, cwd, quota: the quota pill is the last one
  lu.assertEquals('5h 30% · 7d 50%', labels[#labels])
  lu.assertEquals('OpenCode Go', labels[1])
end

function TestWindowsPrompt:testOpenWindowRequestsQuotaSnapshot()
  local requested = {}
  quota.refresh = function(provider)
    table.insert(requested, provider)
    return false
  end
  sessions.get_session_provider = function() return 'opencode_go' end
  prompt.open_window(self.buf, 0, 0, 40, 'sess')
  lu.assertEquals({ 'opencode_go' }, requested, 'open_window asks for a snapshot')
end

function TestWindowsPrompt:testRedrawTitleRequestsQuotaSnapshot()
  local requested = {}
  quota.refresh = function(provider)
    table.insert(requested, provider)
    return false
  end
  sessions.get_session_provider = function() return 'opencode_go' end
  prompt.open_window(self.buf, 0, 0, 40, 'sess')
  requested = {}
  prompt.redraw_title('sess')
  lu.assertEquals({ 'opencode_go' }, requested, 'redraw_title asks for a snapshot')
end

function TestWindowsPrompt:testBuildTitleNeverFetchesQuota()
  -- The builder runs on every redraw; a fetch belongs to the repaint paths,
  -- never to the builder itself.
  local called = false
  quota.refresh = function()
    called = true
    return false
  end
  sessions.get_session_provider = function() return 'opencode_go' end
  prompt.build_title('sess')
  prompt.build_title_chunks('sess')
  lu.assertFalse(called, 'title builders stay I/O-free')
end

-- Placeholder ---------------------------------------------------------------

local function placeholder_marks()
  return vim.api.nvim_buf_get_extmarks(
    prompt.get_buf(),
    prompt.get_placeholder_ns(),
    0,
    -1,
    { details = true }
  )
end

function TestWindowsPrompt:testPlaceholderShownWhenEmpty()
  prompt.clear()
  local marks = placeholder_marks()
  lu.assertEquals(1, #marks)
  lu.assertEquals(prompt.placeholder, marks[1][4].virt_text[1][1])
  lu.assertEquals('overlay', marks[1][4].virt_text_pos)
end

function TestWindowsPrompt:testPlaceholderHiddenWhenTyping()
  vim.api.nvim_buf_set_lines(self.buf, 0, -1, false, { 'hello' })
  prompt.render_placeholder()
  lu.assertEquals(0, #placeholder_marks())
end

function TestWindowsPrompt:testPlaceholderRestoredAfterClear()
  vim.api.nvim_buf_set_lines(self.buf, 0, -1, false, { 'hello' })
  prompt.render_placeholder()
  lu.assertEquals(0, #placeholder_marks())
  prompt.clear()
  lu.assertEquals(1, #placeholder_marks())
end

function TestWindowsPrompt:testPlaceholderNotInContent()
  prompt.clear()
  local content = prompt.get_content()
  lu.assertEquals(1, #content)
  lu.assertEquals('', content[1])
end

-- Placeholder highlight selection --------------------------------------------
-- Insert mode always uses Comment (no CursorLine is drawn there). In Normal
-- mode the placeholder only switches to the dedicated group when 'cursorline'
-- is enabled in the prompt window, so its background matches the cursor line.

function TestWindowsPrompt:testPlaceholderHlNormalWithoutCursorline()
  prompt.open_window(self.buf, 0, 0, 40, 'sess')
  vim.api.nvim_set_option_value('cursorline', false, { win = prompt.get_win() })
  -- nvim_get_mode() reports the headless mode; the insert branch is only taken
  -- for real insert sessions, so normal mode falls through to the option check.
  if vim.api.nvim_get_mode().mode:sub(1, 1) == 'i' then
    print('Skipping testPlaceholderHlNormalWithoutCursorline: in insert mode')
    return
  end
  lu.assertEquals('Comment', prompt.placeholder_hl())
end

function TestWindowsPrompt:testPlaceholderHlNormalWithCursorline()
  prompt.open_window(self.buf, 0, 0, 40, 'sess')
  vim.api.nvim_set_option_value('cursorline', true, { win = prompt.get_win() })
  if vim.api.nvim_get_mode().mode:sub(1, 1) == 'i' then
    print('Skipping testPlaceholderHlNormalWithCursorline: in insert mode')
    return
  end
  lu.assertEquals(
    config.config.highlights.placeholder,
    prompt.placeholder_hl()
  )
end

function TestWindowsPrompt:testPlaceholderHlFallsBackWhenNoWindow()
  prompt.set_win(-1)
  if vim.api.nvim_get_mode().mode:sub(1, 1) == 'i' then
    print('Skipping testPlaceholderHlFallsBackWhenNoWindow: in insert mode')
    return
  end
  lu.assertEquals('Comment', prompt.placeholder_hl())
end

function TestWindowsPrompt:testPlaceholderMarkUsesCursorlineHl()
  prompt.open_window(self.buf, 0, 0, 40, 'sess')
  vim.api.nvim_set_option_value('cursorline', true, { win = prompt.get_win() })
  prompt.clear()
  local marks = placeholder_marks()
  lu.assertEquals(1, #marks)
  if vim.api.nvim_get_mode().mode:sub(1, 1) == 'i' then
    lu.assertEquals('Comment', marks[1][4].virt_text[1][2])
  else
    lu.assertEquals(
      config.config.highlights.placeholder,
      marks[1][4].virt_text[1][2]
    )
  end
end

return TestWindowsPrompt

