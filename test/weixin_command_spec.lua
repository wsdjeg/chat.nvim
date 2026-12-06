-- Coverage for the `:Chat weixin login|status|logout` surface:
-- weixin.status(), the login re-entry guard, the failure path that has to
-- reset the flow (otherwise a failed fetch blocks every later attempt), and
-- the logout return value that lets the command report "was not logged in".

local lu = require('luaunit')
local job = require('job')
local config = require('chat.config')

local WX_MODS = {
  'chat.integrations.weixin',
  'chat.integrations.weixin.api',
  'chat.integrations.weixin.message',
  'chat.integrations.weixin.state',
  'chat.integrations.weixin.types',
  'chat.integrations.weixin.login',
}

local function fresh_weixin(storage_dir, wx_config)
  for _, m in ipairs(WX_MODS) do
    package.loaded[m] = nil
  end
  config.setup({
    storage_dir = storage_dir,
    integrations = wx_config,
  })
  return require('chat.integrations.weixin')
end

local function find_job(fragment)
  for id, j in pairs(job.jobs) do
    if table.concat(j.cmd, ' '):find(fragment, 1, true) then
      return id
    end
  end
end

TestWeixinCommand = {}

function TestWeixinCommand:setUp()
  job.reset()
  job.intercept()
  self.storage = vim.fn.tempname() .. '_wxcmd/'
  vim.fn.mkdir(self.storage, 'p')
  self.wx = fresh_weixin(self.storage, {
    weixin = { token = 'wx-tok', default_user_id = 'wx-user-1' },
  })
  self.State = require('chat.integrations.weixin.state')
  self.Login = require('chat.integrations.weixin.login')
  self.Login.clear()
end

function TestWeixinCommand:tearDown()
  self.Login.close_qrcode()
  self.Login.clear()
  job.intercept(false)
  vim.fn.delete(self.storage, 'rf')
end

-- ─── status ─────────────────────────────────────────────

function TestWeixinCommand:test_status_not_logged_in()
  local text = self.wx.status()
  lu.assertStrContains(text, 'state: not logged in')
  lu.assertStrContains(text, ':Chat weixin login')
  lu.assertStrContains(text, 'file: ')
  lu.assertNotStrContains(text, 'state: connected')
end

function TestWeixinCommand:test_status_connected()
  self.State.set_credentials({ bot_token = 'tok', account_id = 'acc-9' })
  self.State.set_running(true)

  local text = self.wx.status()
  lu.assertStrContains(text, 'state: connected')
  lu.assertStrContains(text, 'account: acc-9')
  lu.assertStrContains(text, 'polling: idle')
  lu.assertNotStrContains(text, 'not logged in')
end

function TestWeixinCommand:test_status_polling_states()
  self.State.set_credentials({ bot_token = 'tok', account_id = 'acc-1' })

  -- Credentials without a running timer: logged in, polling stopped
  self.State.set_running(false)
  lu.assertStrContains(self.wx.status(), 'polling: stopped')

  self.State.set_running(true)
  self.State.set_polling(true)
  lu.assertStrContains(self.wx.status(), 'polling: running')
end

function TestWeixinCommand:test_status_reports_pending_qr()
  -- A flow that has not received its QR image yet: status "wait",
  -- started_at nil. It must still read as pending, not as idle.
  self.wx.login(function() end)
  lu.assertStrContains(self.wx.status(), 'qr: waiting for scan')
end

function TestWeixinCommand:test_status_reports_binding_details()
  self.State.set_credentials({ bot_token = 'tok', account_id = 'acc-1' })
  self.State.set_session('wx-session-1')
  self.State.set_last_from_user_id('wx-user-1')
  self.State.set_context_token('wx-user-1', 'ctx-1')

  local text = self.wx.status()
  lu.assertStrContains(text, 'session: wx-session-1')
  lu.assertStrContains(text, 'conversations cached: 1')
  lu.assertStrContains(text, 'last sender: wx-user-1')
end

function TestWeixinCommand:test_get_state_exposes_account_and_path()
  self.State.set_credentials({ bot_token = 'tok', account_id = 'acc-7' })

  local info = self.wx.get_state()
  lu.assertEquals('acc-7', info.account_id)
  lu.assertEquals(self.State.get_path(), info.path)
  lu.assertStrContains(info.path, 'weixin.json')
end

-- ─── login guard ────────────────────────────────────────

function TestWeixinCommand:test_login_refuses_second_attempt()
  local started, err = self.wx.login(function() end)
  lu.assertTrue(started)
  lu.assertNil(err)

  -- A QR is pending; a second attempt would orphan the first flow.
  local started2, err2 = self.wx.login(function() end)
  lu.assertFalse(started2)
  lu.assertStrContains(err2, 'already in progress')
end

function TestWeixinCommand:test_login_failure_resets_the_flow()
  local result
  local started = self.wx.login(function(res, err)
    result = { res = res, err = err }
  end)
  lu.assertTrue(started)

  local id = find_job('get_bot_qrcode')
  lu.assertNotNil(id)
  job.emit_exit(id, 7, 0)

  lu.assertNil(result.res)
  lu.assertEquals('Failed to fetch QR code', result.err)

  -- The failed attempt must not leave a phantom pending QR behind
  local state = self.Login.get_state()
  lu.assertNil(state.status)
  lu.assertFalse(state.in_progress)

  -- ... and must not block the next attempt
  local again = self.wx.login(function() end)
  lu.assertTrue(again)
end

function TestWeixinCommand:test_login_state_exposes_in_progress()
  lu.assertFalse(self.Login.get_state().in_progress)

  self.wx.login(function() end)
  lu.assertTrue(self.Login.get_state().in_progress)
end

-- ─── logout ─────────────────────────────────────────────

function TestWeixinCommand:test_logout_reports_nothing_to_clear()
  lu.assertFalse(self.wx.logout(), 'was not logged in')
  lu.assertFalse(self.State.has_credentials())
end

function TestWeixinCommand:test_logout_reports_cleared_credentials()
  self.State.set_credentials({ bot_token = 'tok', account_id = 'acc-1' })
  self.State.save()

  lu.assertTrue(self.wx.logout(), 'there was a session to clear')
  lu.assertFalse(self.State.has_credentials())
  lu.assertFalse(require('chat.integrations.weixin.api').is_configured())
end

function TestWeixinCommand:test_logout_clears_pending_qr()
  self.wx.login(function() end)
  lu.assertTrue(self.Login.get_state().in_progress)

  self.wx.logout()

  local state = self.Login.get_state()
  lu.assertNil(state.status)
  lu.assertFalse(state.in_progress)
end

