-- test/skills_session_allow_spec.lua
-- /session-allow <session-id>: the whitelist belongs to the session being
-- accessed, so the skill edits the current session's own allowed_sessions.

local lu = require('luaunit')

local skills = require('chat.skills')
local sessions = require('chat.sessions')
local storage = require('chat.sessions.storage')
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
  log.notify = self.log_notify_orig
  if vim.fn.isdirectory(self.dir) == 1 then
    vim.fn.delete(self.dir .. '..', 'rf')
  end
end

--- @param id string
local function add_session(id)
  storage.sessions[id] = {
    id = id,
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

function TestSkillsSessionAllow:testAllowedAddsTarget()
  add_session('current')
  add_session('target')

  local out = skills._builtin_session_allow.handler('target', {
    session = 'current',
    origin = 'local',
  })
  lu.assertNil(out)
  lu.assertEquals({ 'target' }, sessions.get_session_allowed_sessions('current'))
  lu.assertStrContains(self:notifyText(), 'Session allowed: target')
end

function TestSkillsSessionAllow:testAlreadyAllowedReportsIt()
  add_session('current')
  add_session('target')
  sessions.allow_session_access('current', 'target')

  skills._builtin_session_allow.handler('target', {
    session = 'current',
    origin = 'local',
  })
  lu.assertStrContains(self:notifyText(), 'Session already allowed: target')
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

function TestSkillsSessionAllow:testNoArgsListsCurrentWhitelist()
  add_session('current')
  add_session('target')
  sessions.allow_session_access('current', 'target')

  skills._builtin_session_allow.handler('', {
    session = 'current',
    origin = 'local',
  })
  lu.assertStrContains(self:notifyText(), 'Allowed sessions: target')
end

function TestSkillsSessionAllow:testNoArgsEmptyWhitelist()
  add_session('current')

  skills._builtin_session_allow.handler('', {
    session = 'current',
    origin = 'local',
  })
  lu.assertStrContains(self:notifyText(), 'whitelist is empty')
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

