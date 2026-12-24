-- test/sessions/session_access_spec.lua
-- Session access whitelist: a session lists the ids that may read it
-- (get_accessible_sessions) and message it (send_message_to_session). The
-- list starts empty so nothing reaches a fresh session until it opts in.

local lu = require('luaunit')

local sessions = require('chat.sessions')
local storage = require('chat.sessions.storage')
local config = require('chat.config')

TestSessionAccess = {}

function TestSessionAccess:setUp()
  self.dir = vim.fn.tempname() .. '/sessions/'
  vim.fn.mkdir(self.dir, 'p')
  sessions.set_cache_dir(self.dir)

  config.setup({ provider = 'test-provider', model = 'test-model' })

  -- write_cache is not exercised here: the whitelist logic is pure state.
  self.write_cache_orig = storage.write_cache
  self.writes = {}
  storage.write_cache = function(id)
    table.insert(self.writes, id)
    return true
  end

  self.sessions_orig = storage.sessions
  storage.sessions = {}
end

function TestSessionAccess:tearDown()
  storage.write_cache = self.write_cache_orig
  storage.sessions = self.sessions_orig
  if vim.fn.isdirectory(self.dir) == 1 then
    vim.fn.delete(self.dir .. '..', 'rf')
  end
end

--- @param id string
--- @return table session
local function add_session(id)
  storage.sessions[id] = {
    id = id,
    messages = {},
    provider = 'p',
    model = 'm',
    prompt = '',
    cwd = vim.fs.normalize(vim.fn.getcwd()),
  }
  return storage.sessions[id]
end

-- ─── whitelist defaults ─────────────────────────────────────────

function TestSessionAccess:testFreshSessionHasEmptyWhitelist()
  add_session('a')
  lu.assertEquals({}, sessions.get_session_allowed_sessions('a'))
  lu.assertFalse(sessions.is_session_allowed('a', 'b'))
  lu.assertEquals({}, sessions.list_accessible_sessions('b'))
end

function TestSessionAccess:testNewCreatesEmptyWhitelist()
  local id = sessions.new()
  lu.assertNotNil(id)
  lu.assertEquals({}, sessions.get_session_allowed_sessions(id))
end

function TestSessionAccess:testNewWithIdCreatesEmptyWhitelist()
  sessions.new_with_id('explicit-id')
  lu.assertEquals({}, sessions.get_session_allowed_sessions('explicit-id'))
end

function TestSessionAccess:testMissingSessionReturnsNil()
  lu.assertNil(sessions.get_session_allowed_sessions('nope'))
end

-- ─── allow / revoke ─────────────────────────────────────────────

function TestSessionAccess:testAllowAddsIdAndPersists()
  add_session('a')
  lu.assertTrue(sessions.allow_session_access('a', 'b'))
  lu.assertEquals({ 'b' }, sessions.get_session_allowed_sessions('a'))
  lu.assertTrue(sessions.is_session_allowed('a', 'b'))
  lu.assertEquals({ 'a' }, self.writes)
end

function TestSessionAccess:testAllowIsIdempotent()
  add_session('a')
  lu.assertTrue(sessions.allow_session_access('a', 'b'))
  local writes_after_first = #self.writes
  lu.assertTrue(sessions.allow_session_access('a', 'b'))
  lu.assertEquals({ 'b' }, sessions.get_session_allowed_sessions('a'))
  -- already allowed: no second cache write
  lu.assertEquals(writes_after_first, #self.writes)
end

function TestSessionAccess:testAllowValidation()
  add_session('a')
  lu.assertFalse(sessions.allow_session_access('a', ''))
  lu.assertFalse(sessions.allow_session_access('a', 42))
  lu.assertFalse(sessions.allow_session_access('a', nil))
  lu.assertFalse(sessions.allow_session_access('missing', 'b'))
end

function TestSessionAccess:testAllowSelfRefused()
  add_session('a')
  lu.assertFalse(sessions.allow_session_access('a', 'a'))
  lu.assertEquals({}, sessions.get_session_allowed_sessions('a'))
end

function TestSessionAccess:testRevoke()
  add_session('a')
  sessions.allow_session_access('a', 'b')
  sessions.allow_session_access('a', 'c')
  lu.assertTrue(sessions.revoke_session_access('a', 'b'))
  lu.assertEquals({ 'c' }, sessions.get_session_allowed_sessions('a'))
  lu.assertFalse(sessions.is_session_allowed('a', 'b'))
  -- revoking an id that is not listed is a miss
  lu.assertFalse(sessions.revoke_session_access('a', 'b'))
  lu.assertFalse(sessions.revoke_session_access('missing', 'c'))
end

-- ─── access direction ───────────────────────────────────────────

function TestSessionAccess:testAccessReadsTargetWhitelist()
  add_session('target')
  add_session('reader')
  -- reader allows target: that does NOT give reader access to target
  sessions.allow_session_access('reader', 'target')
  lu.assertFalse(sessions.is_session_allowed('target', 'reader'))
  lu.assertEquals({}, sessions.list_accessible_sessions('reader'))

  -- target allowing reader is what grants access
  sessions.allow_session_access('target', 'reader')
  lu.assertTrue(sessions.is_session_allowed('target', 'reader'))
  lu.assertEquals({ 'target' }, sessions.list_accessible_sessions('reader'))
end

function TestSessionAccess:testListAccessibleSessionsSorted()
  add_session('a')
  add_session('b')
  add_session('reader')
  sessions.allow_session_access('b', 'reader')
  sessions.allow_session_access('a', 'reader')
  lu.assertEquals({ 'a', 'b' }, sessions.list_accessible_sessions('reader'))
end

function TestSessionAccess:testListNeverIncludesRequester()
  add_session('reader')
  lu.assertEquals({}, sessions.list_accessible_sessions('reader'))
  lu.assertEquals({}, sessions.list_accessible_sessions(''))
  lu.assertEquals({}, sessions.list_accessible_sessions(nil))
end

function TestSessionAccess:testIsSessionAllowedValidation()
  add_session('a')
  sessions.allow_session_access('a', 'b')
  lu.assertFalse(sessions.is_session_allowed('a', ''))
  lu.assertFalse(sessions.is_session_allowed('a', nil))
  lu.assertFalse(sessions.is_session_allowed('missing', 'b'))
end

-- ─── storage backfill ───────────────────────────────────────────

function TestSessionAccess:testLegacyCacheBackfillsEmptyWhitelist()
  -- A cache file written before the field existed grants nobody access.
  vim.fn.writefile({
    vim.json.encode({
      id = 'legacy-access',
      messages = {},
      cwd = '/tmp',
      prompt = 'sys',
      allowed_paths = {},
    }),
  }, self.dir .. 'legacy-access.json')

  storage.sessions = {}
  local seen
  for id, data in storage.iter_sessions() do
    if id == 'legacy-access' then
      seen = data
    end
  end
  lu.assertNotNil(seen)
  lu.assertEquals({}, seen.allowed_sessions)
end

function TestSessionAccess:testNullWhitelistBackfillsEmpty()
  -- JSON null decodes to vim.NIL (truthy, not a table): same repair.
  vim.fn.writefile({
    vim.json.encode({
      id = 'null-access',
      messages = {},
      cwd = '/tmp',
      prompt = 'sys',
      allowed_paths = {},
      allowed_sessions = vim.NIL,
    }),
  }, self.dir .. 'null-access.json')

  storage.sessions = {}
  for _, data in storage.iter_sessions() do
    if data.id == 'null-access' then
      lu.assertEquals({}, data.allowed_sessions)
    end
  end
end

function TestSessionAccess:testExistingWhitelistIsKept()
  vim.fn.writefile({
    vim.json.encode({
      id = 'kept-access',
      messages = {},
      cwd = '/tmp',
      prompt = 'sys',
      allowed_paths = {},
      allowed_sessions = { 'reader-1' },
    }),
  }, self.dir .. 'kept-access.json')

  storage.sessions = {}
  for _, data in storage.iter_sessions() do
    if data.id == 'kept-access' then
      lu.assertEquals({ 'reader-1' }, data.allowed_sessions)
    end
  end
end

return TestSessionAccess

