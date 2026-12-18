-- Coverage for the remaining builtin skill handlers in lua/chat/skills.lua
-- (/delete, /model & /provider without args, /title without args, /retry
-- success) plus the autoloaded user skills toggle-force-push and
-- setup-nvim-plugin-test.
--
-- Output contract under test: state-type skills notify and return nil,
-- content-type skills return a string / ChatSkillResult and never notify.

local lu = require('luaunit')
local skills = require('chat.skills')
local providers = require('chat.providers')
local sessions = require('chat.sessions')
local windows = require('chat.windows')
local spinners = require('chat.spinners')
local log = require('chat.log')

TestSkillsBuiltinExtra = {}

function TestSkillsBuiltinExtra:setUp()
  self.sessions_orig = {
    is_in_progress = sessions.is_in_progress,
    delete = sessions.delete,
    get_session_provider = sessions.get_session_provider,
    set_session_provider = sessions.set_session_provider,
    set_session_model = sessions.set_session_model,
    set_session_title = sessions.set_session_title,
    get_session_title = sessions.get_session_title,
    retry = sessions.retry,
    get_session_disable_force_push = sessions.get_session_disable_force_push,
    set_session_disable_force_push = sessions.set_session_disable_force_push,
  }
  self.windows_orig = {
    open = windows.open,
    redraw_title = windows.redraw_title,
  }
  self.spinners_start_orig = spinners.start
  self.log_notify_orig = log.notify
  self.ui_select_orig = vim.ui.select
  self.ui_input_orig = vim.ui.input
  -- `providers.list()` enumerates provider *files* on the runtime path, so a
  -- package.preload fake never shows up in it. Tests for the argument-less
  -- selection UI stub the listing instead of planting a file.
  self.providers_orig = {
    list = providers.list,
    exists = providers.exists,
    display_name = providers.display_name,
  }

  -- Assert against the state-type channel instead of a real popup.
  self.notified = {}
  log.notify = function(msg, _)
    table.insert(self.notified, msg)
  end

  sessions.is_in_progress = function()
    return false
  end
end

function TestSkillsBuiltinExtra:tearDown()
  for m, orig in pairs(self.sessions_orig) do
    sessions[m] = orig
  end
  for m, orig in pairs(self.windows_orig) do
    windows[m] = orig
  end
  spinners.start = self.spinners_start_orig
  log.notify = self.log_notify_orig
  vim.ui.select = self.ui_select_orig
  vim.ui.input = self.ui_input_orig
  for m, orig in pairs(self.providers_orig) do
    providers[m] = orig
  end
  package.preload['chat.providers.fakep'] = nil
  package.loaded['chat.providers.fakep'] = nil
  package.preload['chat.providers.emptymodels'] = nil
  package.loaded['chat.providers.emptymodels'] = nil
  package.preload['chat.providers.fakedisplay'] = nil
  package.loaded['chat.providers.fakedisplay'] = nil
end

--- Join everything the handler put on the notify channel.
--- @return string
function TestSkillsBuiltinExtra:notify_text()
  return table.concat(self.notified, '\n')
end

local function stub_fake_provider(name, models)
  package.preload['chat.providers.' .. name] = function()
    return {
      available_models = function()
        return models
      end,
    }
  end
end

-- /delete --------------------------------------------------------------

function TestSkillsBuiltinExtra:testDeleteOpensNextSession()
  local opened = {}
  sessions.delete = function(sid)
    lu.assertEquals('s1', sid)
    return 'next-session'
  end
  windows.open = function(opt)
    table.insert(opened, opt)
  end
  lu.assertNil(skills._builtin_delete.handler('', { session = 's1' }))
  lu.assertEquals(1, #opened)
  lu.assertEquals('next-session', opened[1].session)
end

function TestSkillsBuiltinExtra:testDeleteNoNextSessionDoesNotOpen()
  local opened = 0
  sessions.delete = function()
    return nil
  end
  windows.open = function()
    opened = opened + 1
  end
  lu.assertNil(skills._builtin_delete.handler('', { session = 's1' }))
  lu.assertEquals(0, opened)
end

function TestSkillsBuiltinExtra:testDeleteInProgressRefused()
  local deleted = false
  sessions.is_in_progress = function()
    return true
  end
  sessions.delete = function()
    deleted = true
    return 'x'
  end
  lu.assertNil(skills._builtin_delete.handler('', { session = 's1' }))
  lu.assertFalse(deleted)
  lu.assertStrContains(self:notify_text(), 'Request in progress')
end

-- /model (no args) -----------------------------------------------------

function TestSkillsBuiltinExtra:testModelNoArgsNoModelsReturnsHint()
  sessions.get_session_provider = function()
    return 'no-such-provider'
  end
  lu.assertNil(skills._builtin_model.handler('', { session = 's1' }))
  lu.assertStrContains(
    self:notify_text(),
    'No models available for provider: no-such-provider'
  )
end

function TestSkillsBuiltinExtra:testModelNoArgsSelectionSetsModel()
  stub_fake_provider('fakep', { 'fake-model-1', 'fake-model-2' })
  sessions.get_session_provider = function()
    return 'fakep'
  end
  local set_model
  sessions.set_session_model = function(sid, model)
    set_model = model
  end
  local seen_items
  vim.ui.select = function(items, _, on_choice)
    seen_items = items
    on_choice(items[1])
  end
  lu.assertNil(skills._builtin_model.handler('', { session = 's1' }))
  lu.assertEquals({ 'fake-model-1', 'fake-model-2' }, seen_items)
  lu.assertEquals('fake-model-1', set_model)
  lu.assertStrContains(self:notify_text(), 'fake-model-1')
end

function TestSkillsBuiltinExtra:testModelNoArgsAbortedSelection()
  stub_fake_provider('fakep', { 'm1' })
  sessions.get_session_provider = function()
    return 'fakep'
  end
  local set = false
  sessions.set_session_model = function()
    set = true
  end
  vim.ui.select = function(_, _, on_choice)
    on_choice(nil)
  end
  lu.assertNil(skills._builtin_model.handler('', { session = 's1' }))
  lu.assertFalse(set)
  lu.assertEquals(0, #self.notified)
end

function TestSkillsBuiltinExtra:testModelInProgressRefused()
  sessions.is_in_progress = function()
    return true
  end
  lu.assertNil(skills._builtin_model.handler('', { session = 's1' }))
  lu.assertStrContains(self:notify_text(), 'Request in progress')
end

-- /provider (no args) --------------------------------------------------

function TestSkillsBuiltinExtra:testProviderNoArgsSelectionFullFlow()
  stub_fake_provider('fakep', { 'fake-model-1', 'fake-model-2' })
  providers.list = function() return { 'fakep' } end
  local provider_set, model_set, redrawn = false, nil, false
  sessions.set_session_provider = function(sid, name)
    provider_set = name
  end
  sessions.set_session_model = function(_, model)
    model_set = model
  end
  windows.redraw_title = function()
    redrawn = true
  end
  local seen_items
  vim.ui.select = function(items, _, on_choice)
    seen_items = items
    for _, item in ipairs(items) do
      if item.name == 'fakep' then
        on_choice(item)
        return
      end
    end
  end
  lu.assertNil(skills._builtin_provider.handler('', { session = 's1' }))
  -- The rows are entry tables: the label is what the user reads, `name` is
  -- what the session stores. `fakep` declares no display_name, so both agree.
  lu.assertNotNil(seen_items[1].name, 'select rows carry the module name')
  lu.assertEquals('fakep', provider_set)
  lu.assertEquals('fake-model-1', model_set)
  lu.assertTrue(redrawn)
  lu.assertStrContains(self:notify_text(), 'Provider: fakep')
end

function TestSkillsBuiltinExtra:testProviderNoArgsNoModelsSkipsModel()
  stub_fake_provider('emptymodels', {})
  providers.list = function() return { 'emptymodels' } end
  local model_set = false
  sessions.set_session_provider = function() end
  sessions.set_session_model = function()
    model_set = true
  end
  windows.redraw_title = function() end
  vim.ui.select = function(items, _, on_choice)
    for _, item in ipairs(items) do
      if item.name == 'emptymodels' then
        on_choice(item)
        return
      end
    end
  end
  lu.assertNil(skills._builtin_provider.handler('', { session = 's1' }))
  lu.assertFalse(model_set)
end

function TestSkillsBuiltinExtra:testProviderNoArgsSelectionShowsDisplayName()
  -- The row reads the display name, the value written into the session stays
  -- the module name: the two must never be confused, or `api_key` and the
  -- protocol lookup would break for a provider that declares a display_name.
  package.preload['chat.providers.fakedisplay'] = function()
    return {
      display_name = 'Fake Display',
      available_models = function() return { 'fd-model' } end,
    }
  end
  providers.list = function() return { 'fakedisplay' } end
  local provider_set
  sessions.set_session_provider = function(_, name)
    provider_set = name
  end
  sessions.set_session_model = function() end
  windows.redraw_title = function() end
  local shown, picked
  vim.ui.select = function(items, opts, on_choice)
    for _, item in ipairs(items) do
      local label = opts.format_item(item)
      shown = shown or label
      if item.name == 'fakedisplay' then
        picked = label
        on_choice(item)
        return
      end
    end
  end
  lu.assertNil(skills._builtin_provider.handler('', { session = 's1' }))
  lu.assertEquals('Fake Display', picked, 'row renders the display name')
  lu.assertNotNil(shown)
  lu.assertEquals('fakedisplay', provider_set, 'session stores the module name')
  lu.assertStrContains(self:notify_text(), 'Provider: Fake Display (fakedisplay)')
  package.preload['chat.providers.fakedisplay'] = nil
  package.loaded['chat.providers.fakedisplay'] = nil
end

function TestSkillsBuiltinExtra:testProviderNoArgsUnknownChoiceStillSets()
  -- A provider whose module cannot be loaded has no display name to resolve,
  -- so its row is the raw module name and the session gets exactly that: the
  -- display layer must not invent a mapping for an unknown module.
  providers.list = function() return { 'definitely-not-a-provider' } end
  local provider_set
  sessions.set_session_provider = function(_, name)
    provider_set = name
  end
  local model_set = false
  sessions.set_session_model = function()
    model_set = true
  end
  windows.redraw_title = function() end
  local label
  vim.ui.select = function(items, opts, on_choice)
    label = opts.format_item(items[1])
    on_choice(items[1])
  end
  lu.assertNil(skills._builtin_provider.handler('', { session = 's1' }))
  lu.assertEquals(
    'definitely-not-a-provider',
    label,
    'unresolvable module falls back to the raw name'
  )
  lu.assertEquals('definitely-not-a-provider', provider_set)
  lu.assertFalse(model_set)
end

function TestSkillsBuiltinExtra:testProviderNoArgsAbortedSelection()
  local set = false
  sessions.set_session_provider = function()
    set = true
  end
  windows.redraw_title = function() end
  vim.ui.select = function(_, _, on_choice)
    on_choice(nil)
  end
  lu.assertNil(skills._builtin_provider.handler('', { session = 's1' }))
  lu.assertFalse(set)
end

function TestSkillsBuiltinExtra:testProviderInProgressRefused()
  sessions.is_in_progress = function()
    return true
  end
  lu.assertNil(skills._builtin_provider.handler('', { session = 's1' }))
  lu.assertStrContains(self:notify_text(), 'Request in progress')
end

-- /title (no args) ------------------------------------------------------

function TestSkillsBuiltinExtra:testTitleNoArgsInputSetsTitle()
  sessions.get_session_title = function()
    return 'Old Title'
  end
  local title_set, redrawn = nil, false
  sessions.set_session_title = function(sid, title)
    title_set = title
  end
  windows.redraw_title = function()
    redrawn = true
  end
  local prompt_opts
  vim.ui.input = function(opts, on_input)
    prompt_opts = opts
    on_input('Brand New')
  end
  lu.assertNil(skills._builtin_title.handler('', { session = 's1' }))
  lu.assertEquals('Brand New', title_set)
  lu.assertTrue(redrawn)
  lu.assertEquals('Old Title', prompt_opts.default)
  lu.assertStrContains(self:notify_text(), 'Title: Brand New')
end

function TestSkillsBuiltinExtra:testTitleNoArgsEmptyInputKeepsTitle()
  sessions.get_session_title = function()
    return 'Old Title'
  end
  local title_set = false
  sessions.set_session_title = function()
    title_set = true
  end
  windows.redraw_title = function() end
  vim.ui.input = function(_, on_input)
    on_input('')
  end
  lu.assertNil(skills._builtin_title.handler('', { session = 's1' }))
  lu.assertFalse(title_set)
  lu.assertEquals(0, #self.notified)
end

function TestSkillsBuiltinExtra:testTitleNoArgsNilInputKeepsTitle()
  sessions.get_session_title = function()
    return nil
  end
  local title_set = false
  sessions.set_session_title = function()
    title_set = true
  end
  windows.redraw_title = function() end
  vim.ui.input = function(_, on_input)
    on_input(nil)
  end
  lu.assertNil(skills._builtin_title.handler('', { session = 's1' }))
  lu.assertFalse(title_set)
  lu.assertEquals(0, #self.notified)
end

-- /retry ----------------------------------------------------------------

function TestSkillsBuiltinExtra:testRetryStartsSpinner()
  local started = 0
  spinners.start = function()
    started = started + 1
  end
  sessions.retry = function()
    return 42
  end
  lu.assertNil(skills._builtin_retry.handler('', { session = 's1' }))
  lu.assertEquals(1, started)
  lu.assertStrContains(self:notify_text(), 'Retrying')
end

-- /toggle-force-push ----------------------------------------------------

function TestSkillsBuiltinExtra:testToggleForcePushDisablesWhenEnabled()
  local toggle = require('chat.skills.toggle-force-push')
  local recorded = nil
  sessions.get_session_disable_force_push = function()
    return false
  end
  sessions.set_session_disable_force_push = function(sid, v)
    recorded = v
  end
  lu.assertNil(toggle.handler('', { session = 's1' }))
  lu.assertTrue(recorded)
  lu.assertStrContains(self:notify_text(), 'Force push disabled for this session')
end

function TestSkillsBuiltinExtra:testToggleForcePushEnablesWhenDisabled()
  local toggle = require('chat.skills.toggle-force-push')
  local recorded = nil
  sessions.get_session_disable_force_push = function()
    return true
  end
  sessions.set_session_disable_force_push = function(_, v)
    recorded = v
  end
  lu.assertNil(toggle.handler('', { session = 's1' }))
  lu.assertFalse(recorded)
  lu.assertStrContains(self:notify_text(), 'Force push enabled for this session')
end

-- /setup-nvim-plugin-test ------------------------------------------------

function TestSkillsBuiltinExtra:testSetupNvimPluginTestReturnsUserRequest()
  local skill = require('chat.skills.setup-nvim-plugin-test')
  local out = skill.handler('', {})
  lu.assertEquals('user', out.role)
  lu.assertTrue(out.request)
  lu.assertStrContains(out.content, 'AGENTS.md')
  lu.assertStrContains(out.content, 'release-please-manifest.json')
  lu.assertStrContains(out.content, 'https://raw.githubusercontent.com/wsdjeg/chat.nvim/master/Makefile')
  -- Content-type skill: it must not also notify.
  lu.assertEquals(0, #self.notified)
end

return TestSkillsBuiltinExtra

