-- test/lark_login_spec.lua
-- Covers lua/chat/integrations/lark/login.lua: the pollable state machine that
-- lets an external client (Nova) drive the Lark user authorization over HTTP.
--
-- The flow mirrors the WeChat one (GET /weixin/login/status) with one
-- difference: consent happens on the Feishu site, so the flow hands back an
-- `authorize_url` and the client submits the code through a second request.
local lu = require('luaunit')
local job = require('job')
local curl = require('chat.curl')
local config = require('chat.config')

local login = require('chat.integrations.lark.login')
local user_auth = require('chat.integrations.lark.user_auth')

local TOKEN_FRAGMENT = 'authen/v2/oauth/token'

--- Job whose command line contains `fragment`.
local function find_job(fragment)
  for id, j in pairs(job.jobs) do
    if table.concat(j.cmd, ' '):find(fragment, 1, true) then
      return j, id
    end
  end
end

--- A successful OAuth token response.
--- @param opts? table Field overrides
--- @return string JSON
local function token_json(opts)
  opts = opts or {}
  return vim.json.encode({
    code = 0,
    data = {
      access_token = opts.access_token or 'u-new',
      refresh_token = opts.refresh_token or 'r-new',
      expires_in = 7200,
      refresh_token_expires_in = 2592000,
      scope = opts.scope or 'bitable:app offline_access',
    },
  })
end

TestLarkLogin = {}

function TestLarkLogin:setUp()
  job.reset()
  job.intercept()
  login.clear()
  user_auth.reset()

  self.storage_dir = vim.fn.tempname() .. '_lark_login_test/'
  vim.fn.mkdir(self.storage_dir, 'p')
  config.setup({
    storage_dir = self.storage_dir,
    integrations = {
      lark = {
        app_id = 'cli_test_app',
        app_secret = 'secret_test',
      },
    },
  })

  self._orig_available = curl.is_available
  curl.is_available = function()
    return true
  end
end

function TestLarkLogin:tearDown()
  curl.is_available = self._orig_available
  job.reset()
  login.clear()
  user_auth.reset()
  vim.fn.delete(self.storage_dir, 'rf')
end

-- ─── start_login_flow ─────────────────────────────────────

function TestLarkLogin:test_start_login_flow_returns_waiting_state()
  local state = login.start_login_flow()

  lu.assertNotNil(state)
  lu.assertEquals(state.status, 'wait')
  lu.assertTrue(state.is_fresh)
  lu.assertStrContains(state.authorize_url, 'client_id=cli_test_app')
  lu.assertStrContains(state.authorize_url, 'response_type=code')
  -- No token exchange happens yet: the user has not consented.
  lu.assertNil(find_job(TOKEN_FRAGMENT))
end

function TestLarkLogin:test_start_login_flow_without_app_id_fails()
  config.config.integrations.lark.app_id = nil

  local state, err = login.start_login_flow()
  lu.assertNil(state)
  lu.assertStrContains(err, 'app_id')

  local current = login.get_state()
  lu.assertEquals(current.status, 'failed')
  lu.assertStrContains(current.error, 'app_id')
end

function TestLarkLogin:test_start_login_flow_carries_scope_and_redirect()
  local state = login.start_login_flow({
    scope = 'bitable:app',
    redirect_uri = 'https://example.com/cb',
  })

  -- `vim.uri_encode` keeps `:` literal, so the scope is matched as-is.
  lu.assertStrContains(state.authorize_url, 'scope=bitable:app')
  lu.assertStrContains(state.authorize_url, 'redirect_uri=https://example.com/cb')
  lu.assertEquals(state.redirect_uri, 'https://example.com/cb')
  lu.assertEquals(state.scope, 'bitable:app')
end

-- ─── submit_code ──────────────────────────────────────────

function TestLarkLogin:test_submit_code_rejects_empty_code()
  local started, err = login.submit_code('', function() end)
  lu.assertNil(started)
  lu.assertStrContains(err, 'empty')
  lu.assertNil(find_job(TOKEN_FRAGMENT), 'no request without a code')
end

function TestLarkLogin:test_submit_code_started_marks_exchanging()
  login.start_login_flow()

  local started, err = login.submit_code('code-1', function() end)
  lu.assertTrue(started)
  lu.assertNil(err)
  lu.assertEquals(login.get_state().status, 'exchanging')
  lu.assertNotNil(find_job(TOKEN_FRAGMENT), 'token request in flight')
end

function TestLarkLogin:test_submit_code_success_confirms_flow()
  login.start_login_flow()

  local captured
  login.submit_code('code-1', function(ok, err)
    captured = { ok = ok, err = err }
  end)

  local _, id = find_job(TOKEN_FRAGMENT)
  job.emit_stdout(id, { token_json() })
  job.emit_exit(id, 0)

  lu.assertTrue(captured.ok)
  lu.assertNil(captured.err)

  local state = login.get_state()
  lu.assertEquals(state.status, 'confirmed')
  lu.assertNil(state.error)
  -- The token has to be reachable through the normal authorization path.
  lu.assertTrue(user_auth.status().authorized)
end

function TestLarkLogin:test_submit_code_accepts_full_redirect_url()
  login.start_login_flow()

  login.submit_code(
    'https://localhost/callback?code=code-from-url&state=chat.nvim',
    function() end
  )

  local j = find_job(TOKEN_FRAGMENT)
  lu.assertNotNil(j)
  lu.assertEquals(vim.json.decode(j.stdin[1]).code, 'code-from-url')
end

function TestLarkLogin:test_submit_code_failure_marks_flow_failed()
  login.start_login_flow()

  local captured
  login.submit_code('bad-code', function(ok, err)
    captured = { ok = ok, err = err }
  end)

  local _, id = find_job(TOKEN_FRAGMENT)
  job.emit_stdout(id, {
    vim.json.encode({
      code = 20078,
      msg = 'code is invalid',
      error = { log_id = 'log-9' },
    }),
  })
  job.emit_exit(id, 0)

  lu.assertFalse(captured.ok)
  lu.assertStrContains(captured.err, '20078')

  local state = login.get_state()
  lu.assertEquals(state.status, 'failed')
  lu.assertStrContains(state.error, '20078')
  lu.assertFalse(user_auth.status().authorized)
end

function TestLarkLogin:test_submit_code_without_credentials_reports_synchronously()
  login.start_login_flow()
  config.config.integrations.lark.app_secret = nil

  local started, err = login.submit_code('code-1', function() end)
  -- `exchange` answers synchronously when it cannot run at all; the caller
  -- must be told instead of being left polling an empty flow.
  lu.assertNil(started)
  lu.assertNotNil(err)
  lu.assertStrContains(err, 'app_secret')
  lu.assertNil(find_job(TOKEN_FRAGMENT))
end

-- ─── get_state / clear ────────────────────────────────────

function TestLarkLogin:test_get_state_starts_empty()
  local state = login.get_state()
  lu.assertNil(state.status)
  lu.assertNil(state.authorize_url)
  lu.assertFalse(state.is_fresh)
end

function TestLarkLogin:test_clear_drops_the_flow()
  login.start_login_flow()
  login.clear()

  local state = login.get_state()
  lu.assertNil(state.status)
  lu.assertNil(state.authorize_url)
  lu.assertFalse(state.is_fresh)
end

function TestLarkLogin:test_state_expires_after_ttl()
  login.start_login_flow()
  lu.assertTrue(login.get_state().is_fresh)

  -- Age the flow past the TTL instead of waiting five minutes.
  login._set_started_at(vim.uv.now() - 600000)
  local state = login.get_state()
  lu.assertFalse(state.is_fresh, 'a five-minute-old flow is stale')
  -- The status is kept: the client still learns which flow it was looking at.
  lu.assertEquals(state.status, 'wait')
end

return TestLarkLogin

