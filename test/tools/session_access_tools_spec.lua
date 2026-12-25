-- test/tools/session_access_tools_spec.lua
-- get_accessible_sessions and send_message_to_session: the whitelist gate is
-- the target session's own `allowed_sessions` list, never the caller's claim.

local lu = require('luaunit')

local tools = require('chat.tools')
local sessions = require('chat.sessions')
local storage = require('chat.sessions.storage')
local config = require('chat.config')
local queue = require('chat.queue')

TestSessionAccessTools = {}

function TestSessionAccessTools:setUp()
  self.dir = vim.fn.tempname() .. '/sessions/'
  vim.fn.mkdir(self.dir, 'p')
  sessions.set_cache_dir(self.dir)

  config.setup({
    provider = 'test-provider',
    model = 'test-model',
    allowed_path = vim.fs.normalize(vim.fn.getcwd()),
  })

  self.write_cache_orig = storage.write_cache
  storage.write_cache = function()
    return true
  end

  self.queue_push_orig = queue.push
  self.pushed = {}
  queue.push = function(session, entry)
    table.insert(self.pushed, { session = session, entry = entry })
  end

  self.sessions_orig = storage.sessions
  storage.sessions = {}
end

function TestSessionAccessTools:tearDown()
  storage.write_cache = self.write_cache_orig
  queue.push = self.queue_push_orig
  storage.sessions = self.sessions_orig
  if vim.fn.isdirectory(self.dir) == 1 then
    vim.fn.delete(self.dir .. '..', 'rf')
  end
end

--- @param id string
--- @param opts? table
local function add_session(id, opts)
  opts = opts or {}
  storage.sessions[id] = {
    id = id,
    messages = opts.messages or {},
    provider = 'p',
    model = 'm',
    prompt = '',
    title = opts.title,
    cwd = opts.cwd or vim.fs.normalize(vim.fn.getcwd()),
    allowed_sessions = opts.allowed_sessions or {},
  }
end

-- ─── get_accessible_sessions ────────────────────────────────────

function TestSessionAccessTools:testAccessibleEmptyByDefault()
  add_session('reader')
  add_session('target')

  local result = tools.call('get_accessible_sessions', {}, {
    session = 'reader',
    cwd = vim.fn.getcwd(),
  })
  lu.assertNotNil(result.content)
  local decoded = vim.json.decode(result.content)
  lu.assertEquals(0, decoded.total)
  lu.assertEquals({}, decoded.sessions)
end

function TestSessionAccessTools:testAccessibleListsOnlyWhitelisted()
  add_session('reader')
  add_session('friend', { allowed_sessions = { 'reader' } })
  add_session('stranger', { allowed_sessions = { 'someone-else' } })

  local result = tools.call('get_accessible_sessions', {}, {
    session = 'reader',
    cwd = vim.fn.getcwd(),
  })
  local decoded = vim.json.decode(result.content)
  lu.assertEquals(1, decoded.total)
  lu.assertEquals(1, #decoded.sessions)
  lu.assertEquals('friend', decoded.sessions[1].id)
end

function TestSessionAccessTools:testAccessibleEntryFields()
  add_session('reader')
  add_session('friend', {
    title = 'My Chat',
    allowed_sessions = { 'reader' },
    messages = {
      { role = 'user', content = 'hello' },
      { role = 'assistant', content = 'hi there' },
    },
  })

  local result = tools.call('get_accessible_sessions', {}, {
    session = 'reader',
    cwd = vim.fn.getcwd(),
  })
  local entry = vim.json.decode(result.content).sessions[1]
  lu.assertEquals('friend', entry.id)
  lu.assertEquals('My Chat', entry.title)
  lu.assertEquals(2, entry.message_count)
  lu.assertEquals('hi there', entry.last_message.preview)
end

function TestSessionAccessTools:testAccessibleIncludePreviewFalse()
  add_session('reader')
  add_session('friend', {
    allowed_sessions = { 'reader' },
    messages = { { role = 'user', content = 'hello' } },
  })

  local result = tools.call('get_accessible_sessions', {
    include_preview = false,
  }, { session = 'reader', cwd = vim.fn.getcwd() })
  local entry = vim.json.decode(result.content).sessions[1]
  lu.assertEquals('friend', entry.id)
  lu.assertNil(entry.last_message)
end

function TestSessionAccessTools:testAccessibleLimit()
  add_session('reader')
  for i = 1, 5 do
    add_session('friend-' .. i, { allowed_sessions = { 'reader' } })
  end

  local result = tools.call('get_accessible_sessions', { limit = 2 }, {
    session = 'reader',
    cwd = vim.fn.getcwd(),
  })
  local decoded = vim.json.decode(result.content)
  lu.assertEquals(5, decoded.total)
  lu.assertEquals(2, decoded.returned)
  lu.assertEquals(2, #decoded.sessions)
end

function TestSessionAccessTools:testAccessibleWithoutSessionErrors()
  local result = tools.call('get_accessible_sessions', {}, {
    cwd = vim.fn.getcwd(),
  })
  lu.assertNotNil(result.error)
  lu.assertStrContains(result.error, 'No active session')
end

-- ─── send_message_to_session ────────────────────────────────────

function TestSessionAccessTools:testSendRequiresWhitelist()
  add_session('sender')
  add_session('target')

  local result = tools.call('send_message_to_session', {
    session_id = 'target',
    content = 'hello',
  }, { session = 'sender', cwd = vim.fn.getcwd() })

  lu.assertNotNil(result.error)
  lu.assertStrContains(result.error, 'does not allow this session')
  lu.assertEquals(0, #self.pushed)
end

function TestSessionAccessTools:testSendSucceedsWhenWhitelisted()
  add_session('sender')
  add_session('target', { allowed_sessions = { 'sender' } })

  local result = tools.call('send_message_to_session', {
    session_id = 'target',
    content = 'hello target',
  }, { session = 'sender', cwd = vim.fn.getcwd() })

  lu.assertNotNil(result.content)
  local decoded = vim.json.decode(result.content)
  lu.assertEquals('target', decoded.session_id)
  lu.assertEquals(true, decoded.queued)
  lu.assertEquals(false, decoded.in_progress)
  lu.assertEquals(0, decoded.message_count)
  lu.assertStrContains(decoded.note, 'after_index=0')

  lu.assertEquals(1, #self.pushed)
  lu.assertEquals('target', self.pushed[1].session)
  lu.assertEquals('hello target', self.pushed[1].entry.content)
  lu.assertEquals('tool', self.pushed[1].entry.origin)
end

--- The baseline must be the target's message count *before* the push, so a
--- follow-up `get_session_reply after_index=<message_count>` reads the answer
--- to this message. A busy target is reported as such.
function TestSessionAccessTools:testSendReportsBaselineAndBusyState()
  add_session('sender')
  add_session('target', {
    allowed_sessions = { 'sender' },
    messages = {
      { role = 'user', content = 'q1' },
      { role = 'assistant', content = 'a1' },
    },
  })

  local is_in_progress_orig = sessions.is_in_progress
  sessions.is_in_progress = function(id)
    if id == 'target' then
      return true
    end
    return is_in_progress_orig(id)
  end

  local result = tools.call('send_message_to_session', {
    session_id = 'target',
    content = 'hello target',
  }, { session = 'sender', cwd = vim.fn.getcwd() })

  sessions.is_in_progress = is_in_progress_orig

  local decoded = vim.json.decode(result.content)
  lu.assertEquals(2, decoded.message_count)
  lu.assertEquals(true, decoded.in_progress)
  lu.assertStrContains(decoded.note, 'in progress')
end

function TestSessionAccessTools:testSendValidation()
  add_session('sender')
  add_session('target', { allowed_sessions = { 'sender' } })

  local missing_id = tools.call('send_message_to_session', {
    content = 'x',
  }, { session = 'sender', cwd = vim.fn.getcwd() })
  lu.assertNotNil(missing_id.error)
  lu.assertStrContains(missing_id.error, 'session_id is required')

  local missing_content = tools.call('send_message_to_session', {
    session_id = 'target',
  }, { session = 'sender', cwd = vim.fn.getcwd() })
  lu.assertNotNil(missing_content.error)
  lu.assertStrContains(missing_content.error, 'content is required')

  local unknown = tools.call('send_message_to_session', {
    session_id = 'nope',
    content = 'x',
  }, { session = 'sender', cwd = vim.fn.getcwd() })
  lu.assertNotNil(unknown.error)
  lu.assertStrContains(unknown.error, 'not found')

  local self_send = tools.call('send_message_to_session', {
    session_id = 'sender',
    content = 'x',
  }, { session = 'sender', cwd = vim.fn.getcwd() })
  lu.assertNotNil(self_send.error)
  lu.assertStrContains(self_send.error, 'current session')

  lu.assertEquals(0, #self.pushed)
end

function TestSessionAccessTools:testSendWithoutSessionErrors()
  add_session('target')
  local result = tools.call('send_message_to_session', {
    session_id = 'target',
    content = 'x',
  }, { cwd = vim.fn.getcwd() })
  lu.assertNotNil(result.error)
  lu.assertStrContains(result.error, 'No active session')
end

function TestSessionAccessTools:testSchemesValidate()
  for _, name in ipairs({ 'get_accessible_sessions', 'send_message_to_session' }) do
    local tool = require('chat.tools.' .. name)
    local errors = tools.validate_scheme(tool.scheme())
    lu.assertEquals(0, #errors, table.concat(errors, '\n  '))
  end
end

return TestSessionAccessTools

