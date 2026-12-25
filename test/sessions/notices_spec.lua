-- test/sessions/notices_spec.lua
-- chat.sessions.notices: a UI-only notice line.
--
-- A notice is stored in the history and rendered in the result window, but it
-- has no `role`, so get_request_messages drops it and the model never sees it.

local lu = require('luaunit')

local sessions = require('chat.sessions')
local storage = require('chat.sessions.storage')
local windows = require('chat.windows')
local notices = require('chat.sessions.notices')
local config = require('chat.config')

TestSessionNotices = {}

function TestSessionNotices:setUp()
  self.dir = vim.fn.tempname() .. '/sessions/'
  vim.fn.mkdir(self.dir, 'p')
  sessions.set_cache_dir(self.dir)

  config.setup({ provider = 'test-provider', model = 'test-model' })

  self.sessions_orig = storage.sessions
  storage.sessions = {}

  self.write_cache_orig = storage.write_cache
  self.writes = {}
  storage.write_cache = function(id)
    table.insert(self.writes, id)
    return true
  end

  self.on_message_orig = windows.on_message
  self.win_messages = {}
  windows.on_message = function(session, msg)
    table.insert(self.win_messages, { session = session, msg = msg })
  end

  storage.sessions['s1'] = {
    id = 's1',
    messages = {},
    provider = 'p',
    model = 'm',
    prompt = '',
    cwd = vim.fs.normalize(vim.fn.getcwd()),
    allowed_sessions = {},
  }
end

function TestSessionNotices:tearDown()
  storage.sessions = self.sessions_orig
  storage.write_cache = self.write_cache_orig
  windows.on_message = self.on_message_orig
  if vim.fn.isdirectory(self.dir) == 1 then
    vim.fn.delete(self.dir .. '..', 'rf')
  end
end

function TestSessionNotices:testAppendStoresNoticeRecord()
  local msg = notices.append('s1', 'Allowed sessions: other')
  lu.assertNotNil(msg)
  lu.assertEquals('Allowed sessions: other', msg.notice)
  lu.assertNotNil(msg.created)
  -- a notice carries neither a role nor content: that is what keeps it out of
  -- the request messages
  lu.assertNil(msg.role)
  lu.assertNil(msg.content)

  local stored = storage.sessions['s1'].messages
  lu.assertEquals(1, #stored)
  lu.assertEquals('Allowed sessions: other', stored[1].notice)
end

function TestSessionNotices:testAppendRendersAndPersists()
  notices.append('s1', 'hello')
  -- the result window is told to render the same record ...
  lu.assertEquals(1, #self.win_messages)
  lu.assertEquals('s1', self.win_messages[1].session)
  lu.assertEquals('hello', self.win_messages[1].msg.notice)
  -- ... and the cache is written once
  lu.assertEquals({ 's1' }, self.writes)
end

function TestSessionNotices:testAppendSkipsUnknownSession()
  lu.assertNil(notices.append('nope', 'hello'))
  lu.assertEquals(0, #self.win_messages)
  lu.assertEquals(0, #self.writes)
end

function TestSessionNotices:testAppendIgnoresEmptyOrInvalidText()
  -- An empty notice would render as a bare timestamp line: refuse it rather
  -- than polluting the history.
  lu.assertNil(notices.append('s1', ''))
  lu.assertNil(notices.append('s1', nil))
  lu.assertNil(notices.append('s1', 42))
  lu.assertEquals(0, #storage.sessions['s1'].messages)
  lu.assertEquals(0, #self.win_messages)
end

function TestSessionNotices:testNoticeNeverReachesTheModel()
  notices.append('s1', 'Allowed sessions: other')
  -- No role, so get_request_messages skips it: a UI listing must not be
  -- billed as a conversation turn.
  lu.assertEquals(0, #sessions.get_request_messages('s1'))
end

function TestSessionNotices:testGetMessagesPreservesNotice()
  notices.append('s1', 'allowed: other')
  local msgs = sessions.get_messages('s1')
  lu.assertEquals(1, #msgs)
  lu.assertEquals('allowed: other', msgs[1].notice)
  lu.assertNil(msgs[1].role)
end

return TestSessionNotices

