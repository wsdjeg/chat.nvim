-- test/picker_chat_container_spec.lua
-- The chat_container picker source: one row per platform chat, its bound
-- session, and whether polling it still works.
--
-- picker.nvim is not a test dependency, so its previewer module is stubbed.
-- preview() only writes into that module, so the assertions read `buflines`.
--
-- The source captures `chat.sessions` / `chat.formatter` at load time and
-- `chat.integrations` lazily inside each function: the first two are stubbed on
-- their module tables, the third through `package.loaded`.

local previewer_stub = { preview = function() end }
package.loaded['picker.previewer.buffer'] = previewer_stub

local lu = require('luaunit')

local source = require('picker.sources.chat_container')
local sessions = require('chat.sessions')
local config = require('chat.config')

TestPickerChatContainer = {}

--- Fake platform module exposing only the container API under test.
--- @param name string
--- @param containers table[]|fun()
--- @param opts? table { remove = fun(chat_id): boolean }
local function platform(name, containers, opts)
  opts = opts or {}
  local module = {
    name = name,
    get_containers = type(containers) == 'function' and containers
      or function()
        return containers
      end,
  }
  if opts.remove then
    module.remove_container = opts.remove
  end
  return module
end

function TestPickerChatContainer:setUp()
  -- Independent storage: nothing here may touch real user sessions.
  self.dir = vim.fn.tempname() .. '/sessions/'
  vim.fn.mkdir(self.dir, 'p')
  sessions.set_cache_dir(self.dir)
  config.setup({ provider = 'test-provider', model = 'test-model' })

  self.notified = {}
  self.log_notify = require('chat.log').notify
  require('chat.log').notify = function(msg, color)
    table.insert(self.notified, { msg = tostring(msg), color = color })
  end

  -- `chat.open()` would build real windows.
  self.chat = require('chat')
  self.chat_open = self.chat.open
  self.opened = {}
  self.chat.open = function(opt)
    table.insert(self.opened, opt)
  end

  -- Sessions: the source asks `exists()` / `get_messages()` on the module
  -- table it captured, so these are stubbed in place.
  self.exists = sessions.exists
  self.get_messages = sessions.get_messages
  sessions.exists = function()
    return false
  end
  sessions.get_messages = function()
    return {}
  end

  -- preview() renders the newest page through `generate_preview()`, so that
  -- is the function to stub; `generate_buffer` is no longer called here.
  self.generate_preview = require('chat.formatter').generate_preview
  require('chat.formatter').generate_preview = function()
    return { '## rendered session' }
  end

  -- The integration registry itself.
  self.integrations = package.loaded['chat.integrations']
  self.registry = nil
end

function TestPickerChatContainer:tearDown()
  sessions.exists = self.exists
  sessions.get_messages = self.get_messages
  require('chat.formatter').generate_preview = self.generate_preview
  require('chat.log').notify = self.log_notify
  self.chat.open = self.chat_open
  if self.integrations then
    package.loaded['chat.integrations'] = self.integrations
  else
    package.loaded['chat.integrations'] = nil
  end
  vim.fn.delete(self.dir, 'rf')
end

--- Install a fake registry: platform name -> module.
--- @param modules table<string, table>
local function install(modules)
  local names = {}
  for name in pairs(modules) do
    table.insert(names, name)
  end
  table.sort(names)
  package.loaded['chat.integrations'] = {
    list_platforms = function()
      return names
    end,
    platform = function(name)
      return modules[name]
    end,
  }
end

-- ===========================================================================
-- Listing
-- ===========================================================================

function TestPickerChatContainer:test_lists_containers_of_every_platform()
  install({
    lark = platform('lark', {
      { chat_id = 'oc_main', chat_type = 'group', main = true },
      { chat_id = 'oc_dm', chat_type = 'p2p', peer = 'ou_peer' },
    }),
    telegram = platform('telegram', {
      { chat_id = '-100', chat_type = 'group', title = 'team' },
    }),
  })

  local items = source.get()
  lu.assertEquals(3, #items)
  lu.assertEquals('[lark] [group] oc_main · main', items[1].str)
  lu.assertEquals('[lark] [p2p] ou_peer', items[2].str)
  lu.assertEquals('[telegram] [group] team', items[3].str)

  -- The chat id stays the entry value so an action can address the container.
  lu.assertEquals('oc_main', items[1].value)
  lu.assertEquals('lark', items[1].platform)
  lu.assertEquals('group', items[1].entry.chat_type)
end

function TestPickerChatContainer:test_skips_platform_without_get_containers()
  -- Slack / weixin / dingtalk have no container model: they must not appear,
  -- and must not raise either.
  install({
    lark = platform('lark', {
      { chat_id = 'oc_main', chat_type = 'group' },
    }),
    slack = { name = 'slack' },
  })

  local items = source.get()
  lu.assertEquals(1, #items)
  lu.assertEquals('lark', items[1].platform)
end

function TestPickerChatContainer:test_failing_platform_does_not_hide_the_others()
  -- One integration raising while listing must not blank the whole picker.
  install({
    lark = platform('lark', {
      { chat_id = 'oc_main', chat_type = 'group' },
    }),
    broken = platform('broken', function()
      error('boom')
    end),
  })

  local ok, items = pcall(source.get)
  lu.assertTrue(ok, 'get() must not raise')
  lu.assertEquals(1, #items, 'the healthy platform is still listed')
end

function TestPickerChatContainer:test_container_without_chat_id_is_skipped()
  install({
    lark = platform('lark', {
      { chat_type = 'group' },
      { chat_id = 'oc_main', chat_type = 'group' },
    }),
  })

  local items = source.get()
  lu.assertEquals(1, #items)
  lu.assertEquals('oc_main', items[1].value)
end

-- ===========================================================================
-- Health rendering
-- ===========================================================================

function TestPickerChatContainer:test_healthy_container_has_no_suffix()
  install({
    lark = platform('lark', {
      { chat_id = 'oc_main', chat_type = 'group' },
    }),
  })

  local item = source.get()[1]
  lu.assertEquals('[lark] [group] oc_main', item.str)
  -- Nothing to warn about: no FAILED / failing marker.
  lu.assertNotStrContains(item.str, 'failing')
  lu.assertNotStrContains(item.str, 'FAILED')
end

function TestPickerChatContainer:test_permanent_error_is_rendered_as_failed()
  install({
    lark = platform('lark', {
      {
        chat_id = 'oc_dead',
        chat_type = 'group',
        fail_count = 3,
        permanent_error = 'bot is not in the chat',
      },
    }),
  })

  local item = source.get()[1]
  lu.assertStrContains(item.str, 'FAILED · bot is not in the chat')
  -- A permanent error is the whole story: the count is not interesting next
  -- to it.
  lu.assertNotStrContains(item.str, '×3')

  local groups = {}
  for _, range in ipairs(item.highlight) do
    groups[range[3]] = true
  end
  lu.assertTrue(groups.ErrorMsg, 'permanent failure painted as an error')
end

function TestPickerChatContainer:test_transient_failure_shows_count_and_retry()
  install({
    lark = platform('lark', {
      {
        chat_id = 'oc_flaky',
        chat_type = 'group',
        fail_count = 3,
        last_error = 'request timeout',
        next_retry_at = os.time() * 1000 + 30000,
      },
    }),
  })

  local item = source.get()[1]
  lu.assertStrContains(item.str, 'failing ×3')
  lu.assertStrContains(item.str, 'retry in')
  lu.assertNotStrContains(item.str, 'FAILED')

  local groups = {}
  for _, range in ipairs(item.highlight) do
    groups[range[3]] = true
  end
  lu.assertTrue(groups.DiagnosticWarn, 'transient failure is a warning')
end

function TestPickerChatContainer:test_elapsed_retry_window_omits_countdown()
  -- `next_retry_at` already passed (the poller simply has not retried yet):
  -- showing "retry in -4s" would be worse than showing nothing.
  install({
    lark = platform('lark', {
      {
        chat_id = 'oc_flaky',
        chat_type = 'group',
        fail_count = 1,
        next_retry_at = os.time() * 1000 - 4000,
      },
    }),
  })

  local item = source.get()[1]
  lu.assertStrContains(item.str, 'failing ×1')
  lu.assertNotStrContains(item.str, 'retry in')
end

function TestPickerChatContainer:test_highlight_ranges_stay_inside_the_line()
  -- Offsets are computed while appending; an end past #str would make
  -- picker.nvim throw when it adds the highlight.
  install({
    lark = platform('lark', {
      {
        chat_id = 'oc_dead',
        chat_type = 'group',
        main = true,
        fail_count = 2,
        permanent_error = 'bot is not in the chat',
      },
    }),
  })

  local item = source.get()[1]
  for _, range in ipairs(item.highlight) do
    lu.assertEquals(3, #range)
    local start, stop = range[1], range[2]
    lu.assertTrue(start >= 0, 'range start is zero-based')
    lu.assertTrue(stop <= #item.str, 'range end is exclusive, inside the line')
    lu.assertTrue(start < stop, 'range is not empty')
  end
end

-- ===========================================================================
-- Dropping a container
-- ===========================================================================

function TestPickerChatContainer:test_drop_removes_container()
  local removed = {}
  install({
    lark = platform('lark', {
      { chat_id = 'oc_main', chat_type = 'group', main = true },
      { chat_id = 'oc_dead', chat_type = 'group' },
    }, {
      remove = function(chat_id)
        table.insert(removed, chat_id)
        return chat_id ~= 'oc_main'
      end,
    }),
  })

  local entry = {
    value = 'oc_dead',
    platform = 'lark',
    entry = { chat_id = 'oc_dead' },
  }
  lu.assertTrue(source.actions()['<C-d>'](entry))
  lu.assertEquals({ 'oc_dead' }, removed)
  lu.assertStrContains(self.notified[#self.notified].msg, 'Dropped lark oc_dead')

  -- The main container is refused by the integration, and the source reports
  -- that instead of pretending it worked.
  entry.value = 'oc_main'
  lu.assertFalse(source.actions()['<C-d>'](entry))
  lu.assertEquals('WarningMsg', self.notified[#self.notified].color)
end

function TestPickerChatContainer:test_drop_is_registered_for_both_tables()
  -- picker.nvim >= 1.7.0 prefers `redraw_actions()`, older versions only know
  -- `actions()`. Both must carry <C-d>, or the key silently disappears.
  lu.assertNotNil(source.actions()['<C-d>'])
  lu.assertNotNil(source.redraw_actions()['<C-d>'])
end

function TestPickerChatContainer:test_drop_refuses_platform_without_remove()
  install({
    telegram = { name = 'telegram', get_containers = function()
      return {}
    end },
  })

  local entry = { value = '123', platform = 'telegram' }
  lu.assertFalse(source.actions()['<C-d>'](entry))
  lu.assertStrContains(self.notified[#self.notified].msg, 'Cannot drop')
end

function TestPickerChatContainer:test_drop_without_entry_is_noop()
  -- redraw_actions() runs with an empty filtered list and calls the action
  -- with no argument at all.
  lu.assertFalse(source.actions()['<C-d>'](nil))
  lu.assertFalse(source.actions()['<C-d>']({}))
  lu.assertEquals(0, #self.notified)
end

-- ===========================================================================
-- Opening a container
-- ===========================================================================

function TestPickerChatContainer:test_default_action_opens_bound_session()
  sessions.exists = function(session)
    return session == 'lark-oc_dm'
  end

  source.default_action({
    value = 'oc_dm',
    platform = 'lark',
    entry = { chat_id = 'oc_dm', session = 'lark-oc_dm' },
  })

  lu.assertEquals(1, #self.opened)
  lu.assertEquals('lark-oc_dm', self.opened[1].session)
end

function TestPickerChatContainer:test_default_action_without_session_notifies()
  sessions.exists = function()
    return false
  end

  source.default_action({
    value = 'oc_dead',
    entry = { chat_id = 'oc_dead' },
  })

  lu.assertEquals(0, #self.opened)
  lu.assertStrContains(self.notified[#self.notified].msg, 'No session')
end

function TestPickerChatContainer:test_default_action_ignores_dead_session()
  -- A container can still point at a session that was deleted: opening it
  -- would fail, so the source treats it like "no session".
  sessions.exists = function()
    return false
  end

  source.default_action({
    value = 'oc_dead',
    entry = { chat_id = 'oc_dead', session = 'lark-oc_dead' },
  })

  lu.assertEquals(0, #self.opened)
end

-- ===========================================================================
-- Preview
-- ===========================================================================

function TestPickerChatContainer:test_preview_renders_bound_session()
  sessions.exists = function()
    return true
  end

  source.preview(
    { value = 'oc_dm', platform = 'lark', entry = { session = 'lark-oc_dm' } },
    1,
    nil
  )

  lu.assertEquals({ '## rendered session' }, previewer_stub.buflines)
  lu.assertEquals('markdown', previewer_stub.filetype)
end

function TestPickerChatContainer:test_preview_falls_back_for_unbound_container()
  sessions.exists = function()
    return false
  end

  source.preview({
    value = 'oc_dead',
    platform = 'lark',
    entry = { chat_id = 'oc_dead', chat_type = 'group' },
  }, 1, nil)

  local lines = previewer_stub.buflines
  lu.assertStrContains(lines[1], 'Container')
  local joined = table.concat(lines, '\n')
  lu.assertStrContains(joined, 'oc_dead')
  lu.assertStrContains(joined, '`lark`')
  lu.assertStrContains(joined, 'none', 'no session is spelled out')
end

return TestPickerChatContainer

