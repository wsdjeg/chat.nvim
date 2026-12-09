-- Coverage for the builtin /restart skill in lua/chat/skills.lua.
--
-- The skill is origin-agnostic: chat.nvim is frequently driven from Feishu or
-- Nova over HTTP, and a restart requested from there is legitimate, so there is
-- no remote refusal. The only guard is an in-flight request, which a restart
-- would silently discard.
--
-- The receipt still goes through skills.notify(), which always returns nil and
-- only renders a popup for the local prompt. A remote caller therefore triggers
-- the restart without getting a message appended to the session.
--
-- `vim.defer_fn` is stubbed to capture the callback rather than to wait for
-- it: the real callback runs :restart, which would replace the headless test
-- instance. Tests invoke the captured callback themselves when they want to
-- assert what it does.

local lu = require('luaunit')

local skills = require('chat.skills')
local sessions = require('chat.sessions')
local log = require('chat.log')

TestSkillsRestart = {}

-- Saved originals live in file-local variables, never on the class table.
-- luaunit prettifies the class table between tests to build assertion
-- messages, and walking a Neovim metatable proxy (vim.cmd is one) from that
-- prettifier crashes inside vim/_core/editor.lua. Keeping the proxy out of
-- the class table keeps the runner away from it.
local orig_exists
local orig_defer_fn
local orig_log_notify
local orig_cmd
local orig_is_in_progress

function TestSkillsRestart:setUp()
  orig_exists = vim.fn.exists
  orig_defer_fn = vim.defer_fn
  orig_log_notify = log.notify
  orig_cmd = vim.cmd
  orig_is_in_progress = sessions.is_in_progress

  -- Assert against the state-type channel instead of a real popup.
  self.notified = {}
  log.notify = function(msg, _)
    table.insert(self.notified, msg)
  end

  -- Default: this Neovim has :restart and no request is in flight.
  vim.fn.exists = function(name)
    if name == ':restart' then
      return 2
    end
    return orig_exists(name)
  end
  sessions.is_in_progress = function()
    return false
  end

  self.deferred = {}
  vim.defer_fn = function(fn, delay)
    table.insert(self.deferred, { fn = fn, delay = delay })
  end

  -- Record commands instead of running them: `:restart` would replace this
  -- headless instance mid-test.
  self.commands = {}
  vim.cmd = function(cmd)
    table.insert(self.commands, cmd)
  end
end

function TestSkillsRestart:tearDown()
  sessions.is_in_progress = orig_is_in_progress
  vim.fn.exists = orig_exists
  vim.defer_fn = orig_defer_fn
  log.notify = orig_log_notify
  vim.cmd = orig_cmd
end

--- Join everything the handler put on the notify channel.
--- @return string
function TestSkillsRestart:notify_text()
  return table.concat(self.notified, '\n')
end

function TestSkillsRestart:testRegisteredAsBuiltin()
  skills.init()
  local skill = skills.get('restart')
  lu.assertNotNil(skill)
  lu.assertEquals('restart', skill.name)
  lu.assertEquals(true, skill.builtin)
  lu.assertEquals('function', type(skill.handler))
  lu.assertTrue(#skill.description > 0)
end

function TestSkillsRestart:testLocalSchedulesRestartAndReturnsNil()
  lu.assertNil(
    skills._builtin_restart.handler('', { session = 's1', origin = 'local' })
  )
  -- State-type: the receipt is a popup, never session content.
  lu.assertStrContains(self:notify_text(), 'Restarting Neovim')
  -- Nothing runs inline: the deferred callback owns the actual command.
  lu.assertEquals(0, #self.commands)
  lu.assertEquals(1, #self.deferred)
  lu.assertEquals(200, self.deferred[1].delay)
end

function TestSkillsRestart:testDeferredCallbackRunsRestartCommand()
  skills._builtin_restart.handler('', { session = 's1', origin = 'local' })
  self.deferred[1].fn()
  lu.assertEquals({ 'restart' }, self.commands)
end

function TestSkillsRestart:testDeferredCallbackReportsFailure()
  vim.cmd = function()
    error('restart not available')
  end
  skills._builtin_restart.handler('', { session = 's1', origin = 'local' })
  -- The error must not escape the deferred callback: a failure inside a
  -- timer would otherwise surface as an unhandled error after the fact.
  local ok = pcall(self.deferred[1].fn)
  lu.assertTrue(ok)
  lu.assertStrContains(self:notify_text(), 'Restart failed')
end

function TestSkillsRestart:testRemoteOriginStillSchedulesRestart()
  -- A remote caller is allowed to restart: no origin check, only the
  -- in-progress guard. The receipt stays off the session content channel.
  for _, origin in ipairs({ 'http', 'integration', 'scheduler' }) do
    self.notified = {}
    self.deferred = {}
    self.commands = {}

    local out = skills._builtin_restart.handler('', {
      session = 's1',
      origin = origin,
    })
    lu.assertNil(out)
    -- skills.notify() is popup-only, so nothing is appended to the session.
    lu.assertEquals(0, #self.notified)
    lu.assertEquals(1, #self.deferred)

    self.deferred[1].fn()
    lu.assertEquals({ 'restart' }, self.commands)
  end
end

function TestSkillsRestart:testRemoteOriginIsRefusedOnlyWhileInProgress()
  sessions.is_in_progress = function()
    return true
  end
  lu.assertNil(
    skills._builtin_restart.handler('', { session = 's1', origin = 'http' })
  )
  -- The guard is the in-flight request, not the caller's identity.
  lu.assertEquals(0, #self.deferred)
  lu.assertEquals(0, #self.notified)
end

function TestSkillsRestart:testMissingCommandReportsRequirement()
  -- Neovim < 0.12 has no :restart (exists() returns 0).
  vim.fn.exists = function()
    return 0
  end
  lu.assertNil(
    skills._builtin_restart.handler('', { session = 's1', origin = 'local' })
  )
  lu.assertStrContains(self:notify_text(), '0.12')
  lu.assertEquals(0, #self.deferred)
  lu.assertEquals(0, #self.commands)
end

function TestSkillsRestart:testAbbreviatedCommandIsAccepted()
  -- exists() answers 1 for an abbreviation; the command can still be run.
  vim.fn.exists = function()
    return 1
  end
  skills._builtin_restart.handler('', { session = 's1', origin = 'local' })
  lu.assertEquals(1, #self.deferred)
end

function TestSkillsRestart:testInProgressIsRefused()
  sessions.is_in_progress = function()
    return true
  end
  lu.assertNil(
    skills._builtin_restart.handler('', { session = 's1', origin = 'local' })
  )
  lu.assertStrContains(self:notify_text(), 'Request in progress')
  lu.assertEquals(0, #self.deferred)
end

return TestSkillsRestart

