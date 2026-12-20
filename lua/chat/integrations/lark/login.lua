-- lua/chat/integrations/lark/login.lua
-- HTTP-friendly Lark user authorization flow.
--
-- `user_auth.lua` owns the OAuth mechanics (authorize URL, code exchange,
-- refresh). Driving them from an external client (Nova) needs one extra
-- thing: a *state machine* the client can poll, because the browser consent
-- happens outside chat.nvim and the answer arrives as an HTTP request later.
--
-- The shape mirrors `integrations/weixin/login.lua` deliberately, so a client
-- that already speaks the WeChat flow can drive this one with the same loop:
--
--   GET  /lark/login/status   -> wait (authorize_url) | exchanging
--                                | failed | connected
--   POST /lark/login/code     -> exchange the pasted code, then poll again
--
-- States:
--   nil         no flow yet (status endpoint starts one)
--   wait        URL issued, waiting for the user to consent and paste a code
--   exchanging  code received, token request in flight
--   failed      the token request answered an error; reported once, then the
--               next status poll starts a fresh flow
--   confirmed   token stored (the status endpoint reports `connected`)
--
-- `confirmed` is deliberately distinct from `connected`: the former is this
-- flow's own outcome, the latter is the persisted authorization state
-- (`user_auth.status().authorized`). Losing the token file between two polls
-- therefore reads as "not connected" again instead of a stale success.
local M = {}

local log = require('chat.log')
local user_auth = require('chat.integrations.lark.user_auth')

local uv = vim.uv

--------------------------------------------------
-- Constants
--------------------------------------------------

-- How long an issued authorize URL stays valid. The consent page itself does
-- not expire, but a flow that sat untouched for minutes is a stale attempt:
-- the client should look at a fresh URL instead of a forgotten one.
local LOGIN_TTL = 300000 -- 5 minutes

--------------------------------------------------
-- Login state
--------------------------------------------------
local login_state = {
  authorize_url = nil,
  started_at = nil,
  status = nil, -- wait, exchanging, failed, confirmed, nil
  error = nil, -- reason of the last failure
  scope = nil,
  redirect_uri = nil,
}

--------------------------------------------------
-- Helpers
--------------------------------------------------

--- Whether the issued authorize URL is still considered active.
--- @return boolean
local function is_login_fresh()
  if not login_state.started_at then
    return false
  end
  return (uv.now() - login_state.started_at) < LOGIN_TTL
end

--------------------------------------------------
-- Start a login flow
--
-- Returns the state table so the HTTP layer can answer in one step: unlike
-- the WeChat flow (which has to fetch a QR image first), the authorize URL is
-- built locally, so there is no `init` round trip.
--------------------------------------------------
function M.start_login_flow(opts)
  opts = opts or {}

  local url, err = user_auth.authorize_url({
    redirect_uri = opts.redirect_uri,
    scope = opts.scope,
    state = opts.state,
  })
  if not url then
    log.error('[Lark] Cannot build the authorize URL: ' .. (err or 'unknown'))
    login_state.status = 'failed'
    login_state.error = err
    return nil, err
  end

  login_state.authorize_url = url
  login_state.started_at = uv.now()
  login_state.status = 'wait'
  login_state.error = nil
  login_state.scope = opts.scope
  login_state.redirect_uri = opts.redirect_uri

  log.info('[Lark] Login flow started, waiting for the authorization code')

  return M.get_state()
end

--------------------------------------------------
-- Exchange an authorization code
--
-- The code comes from the redirect URL, so it is normalized by
-- `user_auth.extract_code` first (a whole pasted URL works as well).
--
-- Returns `(started, err)`: `true` when the token request is in flight (the
-- outcome arrives through `callback`), `nil, err` when it could not even be
-- sent — a failed exchange before the request ran reports synchronously.
--------------------------------------------------
function M.submit_code(code, callback)
  callback = callback or function() end

  local normalized = user_auth.extract_code(code)
  if not normalized then
    return nil, 'authorization code is empty'
  end

  login_state.status = 'exchanging'
  login_state.error = nil

  local jobid = user_auth.exchange(normalized, {
    redirect_uri = login_state.redirect_uri,
  }, function(ok, err)
    if ok then
      login_state.status = 'confirmed'
      login_state.error = nil
      log.info('[Lark] User authorization completed')
    else
      login_state.status = 'failed'
      login_state.error = err
      log.error('[Lark] User authorization failed: ' .. (err or 'unknown'))
    end
    callback(ok, err)
  end)

  if not jobid then
    -- `exchange` answers synchronously when it cannot run at all (curl
    -- missing, app credentials absent); `login_state` already carries the
    -- reason, so hand it back instead of pretending a request is in flight.
    return nil, login_state.error or 'failed to start the token exchange'
  end

  return true
end

--------------------------------------------------
-- Current login state
--------------------------------------------------
function M.get_state()
  return {
    status = login_state.status,
    authorize_url = login_state.authorize_url,
    started_at = login_state.started_at,
    scope = login_state.scope,
    redirect_uri = login_state.redirect_uri,
    is_fresh = is_login_fresh(),
    error = login_state.error,
  }
end

--------------------------------------------------
-- Drop the flow (logout, or a stale attempt)
--------------------------------------------------
function M.clear()
  login_state = {
    authorize_url = nil,
    started_at = nil,
    status = nil,
    error = nil,
    scope = nil,
    redirect_uri = nil,
  }
end

--- Pin the flow timestamp for tests (nil restores the real clock).
--- @param ms? integer Started-at in milliseconds
function M._set_started_at(ms)
  login_state.started_at = ms
end

return M

