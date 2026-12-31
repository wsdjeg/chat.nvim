-- test/skills_session_allow_spec.lua
-- /session-allow <session-id>: the whitelist belongs to the session being
-- accessed, so the skill edits the current session's own allowed_sessions.
--
-- Without an argument (or with `status`) the listing is appended as a
-- UI-only `notice` record, not a popup receipt: the answer has to stay
-- readable in the result window and reachable through GET /messages and
-- @get_history.

local lu = require('luaunit')

local skills = require('chat.skills')
local sessions = require('chat.sessions')
local storage = require('chat.sessions.storage')
local windows = require('chat.windows')
local config = require('chat.config')
local log = require('chat.log')

TestSkillsSessionAllow = {}

function TestSkillsSessionAllow:setUp()
  self.dir = vim.fn.tempname() .. '/sessions/'
  vim.fn.mkdir(self.dir, 'p')
  sessions.set_cache_dir(self.dir)

  config.setup({ provider = 'test-provider', model = 'test-model' })

  self.write_cache_orig = storage.write_cache
  storage.write_cache = function()
    return true
  end

  self.sessions_orig = storage.sessions
  storage.sessions = {}

  -- The notice channel renders through windows.on_message; capture instead of
  -- touching a real result buffer.
  self.on_message_orig = windows.on_message
  self.win_messages = {}
  windows.on_message = function(_, msg)
    table.insert(self.win_messages, msg)
  end

  self.notified = {}
  self.log_notify_orig = log.notify
  log.notify = function(msg, color)
    if type(msg) == 'table' then
      msg = table.concat(msg, '\n')
    end
    table.insert(self.notified, { msg = tostring(msg), color = color })
  end
end

function TestSkillsSessionAllow:tearDown()
  storage.write_cache = self.write_cache_orig
  storage.sessions = self.sessions_orig
  windows.on_message = self.on_message_orig
  log.notify = self.log_notify_orig
  if vim.fn.isdirectory(self.dir) == 1 then
    vim.fn.delete(self.dir .. '..', 'rf')
  end
end

--- @param id string
--- @param title? string
local function add_session(id, title)
  storage.sessions[id] = {
    id = id,
    title = title,
    messages = {},
    provider = 'p',
    model = 'm',
    prompt = '',
    cwd = vim.fs.normalize(vim.fn.getcwd()),
    allowed_sessions = {},
  }
end

function TestSkillsSessionAllow:notifyText()
  return table.concat(
    vim.tbl_map(function(entry)
      return entry.msg
    end, self.notified),
    '\n'
  )
end

--- The notice records currently stored in a session's history.
--- @param id string
--- @return table[]
function TestSkillsSessionAllow:noticesOf(id)
  local list = {}
  for _, m in ipairs(storage.sessions[id].messages) do
    if m.notice ~= nil then
      table.insert(list, m)
    end
  end
  return list
end

function TestSkillsSessionAllow:testAllowedAddsTarget()
  add_session('current')
  add_session('target', 'Fix the API refactor')

  local out = skills._builtin_session_allow.handler('target', {
    session = 'current',
    origin = 'local',
  })
  lu.assertNil(out)
  lu.assertEquals({ 'target' }, sessions.get_session_allowed_sessions('current'))
  -- The confirmation is a notice record, not a popup receipt: it belongs next
  -- to the listing it changes and must survive the popup scrolling away.
  local notices = self:noticesOf('current')
  lu.assertEquals(1, #notices)
  lu.assertEquals(
    'Session allowed: Fix the API refactor (target)',
    notices[1].notice
  )
  lu.assertEquals(0, #self.notified)
  -- still no role, so the model is never billed for it
  lu.assertEquals(0, #sessions.get_request_messages('current'))
end

function TestSkillsSessionAllow:testAlreadyAllowedReportsIt()
  add_session('current')
  add_session('target')
  sessions.allow_session_access('current', 'target')

  skills._builtin_session_allow.handler('target', {
    session = 'current',
    origin = 'local',
  })
  local notices = self:noticesOf('current')
  lu.assertEquals(1, #notices)
  lu.assertEquals('Session already allowed: target', notices[1].notice)
end

function TestSkillsSessionAllow:testUnknownSessionRefused()
  add_session('current')

  skills._builtin_session_allow.handler('missing', {
    session = 'current',
    origin = 'local',
  })
  lu.assertEquals({}, sessions.get_session_allowed_sessions('current'))
  lu.assertStrContains(self:notifyText(), 'Unknown session: missing')
end

function TestSkillsSessionAllow:testSelfRefused()
  add_session('current')

  skills._builtin_session_allow.handler('current', {
    session = 'current',
    origin = 'local',
  })
  lu.assertEquals({}, sessions.get_session_allowed_sessions('current'))
  lu.assertStrContains(self:notifyText(), 'Cannot allow the current session')
end

function TestSkillsSessionAllow:testNoArgsAppendsNoticeListingWhitelist()
  add_session('current')
  add_session('target')
  sessions.allow_session_access('current', 'target')

  local out = skills._builtin_session_allow.handler('', {
    session = 'current',
    origin = 'local',
  })
  -- content channel stays clean: the notice record below is the display
  lu.assertNil(out)
  local notices = self:noticesOf('current')
  lu.assertEquals(1, #notices)
  lu.assertStrContains(notices[1].notice, 'Allowed sessions:')
  lu.assertStrContains(notices[1].notice, '- target')
  -- a notice record, not a receipt popup
  lu.assertEquals(0, #self.notified)
  -- and the result window is told to render it
  lu.assertEquals(1, #self.win_messages)
  lu.assertEquals(notices[1].notice, self.win_messages[1].notice)
end

function TestSkillsSessionAllow:testNoArgsEmptyWhitelistAppendsNotice()
  add_session('current')

  local out = skills._builtin_session_allow.handler('', {
    session = 'current',
    origin = 'local',
  })
  lu.assertNil(out)
  local notices = self:noticesOf('current')
  lu.assertEquals(1, #notices)
  lu.assertStrContains(notices[1].notice, 'whitelist is empty')
  lu.assertEquals(0, #self.notified)
end

function TestSkillsSessionAllow:testStatusArgumentListsWhitelist()
  add_session('current')
  add_session('target')
  sessions.allow_session_access('current', 'target')

  local out = skills._builtin_session_allow.handler('status', {
    session = 'current',
    origin = 'local',
  })
  lu.assertNil(out)
  local notices = self:noticesOf('current')
  lu.assertEquals(1, #notices)
  lu.assertStrContains(notices[1].notice, 'Allowed sessions:')
  lu.assertStrContains(notices[1].notice, '- target')
end

function TestSkillsSessionAllow:testStatusArgumentIsTrimmed()
  add_session('current')

  skills._builtin_session_allow.handler('  status  ', {
    session = 'current',
    origin = 'local',
  })
  local notices = self:noticesOf('current')
  lu.assertEquals(1, #notices)
  lu.assertStrContains(notices[1].notice, 'whitelist is empty')
end

function TestSkillsSessionAllow:testNoticeNeverReachesTheModel()
  add_session('current')
  add_session('target')
  sessions.allow_session_access('current', 'target')

  skills._builtin_session_allow.handler('status', {
    session = 'current',
    origin = 'local',
  })
  -- The notice carries no role, so it is dropped from the request messages:
  -- the model must not be billed for a UI listing.
  lu.assertEquals(0, #sessions.get_request_messages('current'))
end

function TestSkillsSessionAllow:testNoticeIsAppendedForRemoteOrigins()
  -- Unlike a receipt, the listing answers the caller: an HTTP/IM caller has
  -- no popup to read, so the notice record is how it learns the whitelist.
  add_session('current')
  add_session('target')
  sessions.allow_session_access('current', 'target')

  local out = skills._builtin_session_allow.handler('', {
    session = 'current',
    origin = 'http',
  })
  lu.assertNil(out)
  local notices = self:noticesOf('current')
  lu.assertEquals(1, #notices)
  lu.assertStrContains(notices[1].notice, 'Allowed sessions:')
  lu.assertStrContains(notices[1].notice, '- target')
  lu.assertEquals(0, #self.notified)
end

function TestSkillsSessionAllow:testListingCarriesSessionTitle()
  -- An id is a timestamp nobody can recognise: the title is the only handle
  -- the user has, so it leads the line and the id follows in parentheses.
  add_session('current')
  add_session('target', 'Fix the API refactor')
  sessions.allow_session_access('current', 'target')

  skills._builtin_session_allow.handler('', {
    session = 'current',
    origin = 'local',
  })
  local notices = self:noticesOf('current')
  lu.assertEquals(1, #notices)
  lu.assertEquals(
    'Allowed sessions:\n- Fix the API refactor (target)',
    notices[1].notice
  )
end

function TestSkillsSessionAllow:testListingSkipsTitleForUntitledSession()
  -- Untitled sessions must not render an empty "()" - the bare id says
  -- everything there is to say.
  add_session('current')
  add_session('target', '')
  sessions.allow_session_access('current', 'target')

  skills._builtin_session_allow.handler('status', {
    session = 'current',
    origin = 'local',
  })
  local notices = self:noticesOf('current')
  lu.assertEquals('Allowed sessions:\n- target', notices[1].notice)
end

function TestSkillsSessionAllow:testListingFlattensTitleNewlines()
  -- A multi-line title (pasted text or a model-generated one) would split
  -- the entry across lines, so it is folded onto one line first.
  add_session('current')
  add_session('target', '  line one\nline two  ')
  sessions.allow_session_access('current', 'target')

  skills._builtin_session_allow.handler('', {
    session = 'current',
    origin = 'local',
  })
  local notices = self:noticesOf('current')
  lu.assertEquals(
    'Allowed sessions:\n- line one line two (target)',
    notices[1].notice
  )
end

function TestSkillsSessionAllow:testListingTitlesEveryAllowedSession()
  -- One entry per line: the listing stops being readable as soon as titles
  -- are added and everything is comma-joined into a single line.
  add_session('current')
  add_session('a', 'Alpha')
  add_session('b', 'Beta')
  sessions.allow_session_access('current', 'a')
  sessions.allow_session_access('current', 'b')

  skills._builtin_session_allow.handler('', {
    session = 'current',
    origin = 'local',
  })
  local notices = self:noticesOf('current')
  lu.assertEquals(
    'Allowed sessions:\n- Alpha (a)\n- Beta (b)',
    notices[1].notice
  )
end

function TestSkillsSessionAllow:testCompleteListsSessionIds()
  add_session('a')
  add_session('b')

  local ids = skills._builtin_session_allow.complete()
  lu.assertEquals({ 'a', 'b' }, ids)
end

function TestSkillsSessionAllow:testIsRegisteredByInit()
  skills.init()
  lu.assertNotNil(skills.get('session-allow'))
end

return TestSkillsSessionAllow

