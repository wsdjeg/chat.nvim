-- lua/chat/integrations/weixin.lua
-- WeChat integration via OpenClaw gateway

local M = {}

local log = require('chat.log')
local uv = vim.uv
local chunker = require('chat.utils.chunker')

local State = require('chat.integrations.weixin.state')
local Api = require('chat.integrations.weixin.api')
local Message = require('chat.integrations.weixin.message')
local Types = require('chat.integrations.weixin.types')

--------------------------------------------------
-- Polling safety timeout (ms)
-- Slightly longer than LONG_POLL timeout to ensure
-- is_polling never gets stuck forever
--------------------------------------------------
local POLL_SAFETY_TIMEOUT_MS = Types.Timeout.LONG_POLL + 10000 -- 45s

--------------------------------------------------
-- Message queue for sending
--------------------------------------------------
local message_queue = {}
local send_jobid = -1

-- Safety timer reference (prevents is_polling from getting stuck)
local poll_safety_timer = nil

--------------------------------------------------
-- Stop the polling safety timer
--------------------------------------------------
local function stop_poll_safety_timer()
  if poll_safety_timer then
    poll_safety_timer:stop()
    poll_safety_timer:close()
    poll_safety_timer = nil
  end
end

--------------------------------------------------
-- Stop the polling timer and safety timer
-- Internal helper used by handle_session_expired and reconnect
--------------------------------------------------
local function stop_all_timers()
  local timer = State.get_timer()
  if timer then
    timer:stop()
    timer:close()
    State.set_timer(nil)
  end
  stop_poll_safety_timer()
end

--------------------------------------------------
-- Clear credentials on session expiry
-- Stops polling, clears credentials, and resets login state
-- so the frontend knows to re-login.
-- Preserves callback for seamless reconnect.
-- Resets sync cursor (get_updates_buf) since it's invalid for
-- a new session.
--------------------------------------------------
local function handle_session_expired()
  log.warn('[Weixin] Session expired, please re-login')

  -- Stop all timers
  stop_all_timers()

  State.set_running(false)
  State.set_polling(false)

  -- Clear credentials (both State and API)
  State.clear_credentials()
  Api.clear_credentials()

  -- Reset sync data: old get_updates_buf is invalid for new session
  State.reset_sync_data()

  -- Clear login state so frontend knows to re-login
  local Login = require('chat.integrations.weixin.login')
  Login.clear()

  -- Session expired: clear queue so remaining messages don't
  -- keep failing with cleared credentials (each failure would
  -- trigger another synchronous callback, wasting resources)
  local dropped = #message_queue
  message_queue = {}
  send_jobid = -1

  log.info(
    string.format(
      '[Weixin] Polling stopped, %d queued message(s) dropped, waiting for re-login',
      dropped
    )
  )
end

--------------------------------------------------
-- Process message queue
--------------------------------------------------
local function process_queue()
  if #message_queue == 0 then
    return
  end

  if send_jobid > 0 then
    return
  end

  local msg_data = table.remove(message_queue, 1)
  local default_user_id = Api.get_default_user_id()
  -- 优先使用 last_from_user_id
  local to_user_id = msg_data.to_user_id
    or State.get_last_from_user_id()
    or default_user_id

  if not to_user_id then
    log.error('[Weixin] No user_id to send to')
    -- Process next message
    vim.schedule(process_queue)
    return
  end

  local context_token = msg_data.context_token
    or State.get_context_token(to_user_id)

  log.debug(
    string.format(
      '[Weixin] Getting context_token for user %s: %s',
      to_user_id,
      context_token and (context_token:sub(1, 20) .. '...') or 'nil'
    )
  )
  -- Api.send_message may return nil when:
  --   - context_token is missing (callback called synchronously)
  --   - job.start fails (callback called synchronously via safe_callback)
  --   - credentials were cleared by handle_session_expired
  -- In all these cases, the callback already set send_jobid = -1,
  -- but the nil return value would overwrite it, causing
  -- `nil > 0` crash on the next process_queue call.
  -- Using `or -1` ensures send_jobid is always a valid number.
  send_jobid = Api.send_message(
    to_user_id,
    context_token,
    msg_data.content,
    function(result, err)
      -- Reset job ID in callback
      send_jobid = -1

      log.debug(vim.inspect(result))

      -- Collect failure reason (nil = success)
      local failed
      if err then
        failed = err
      elseif not result then
        failed = 'empty response'
      elseif result.ret and result.ret ~= 0 then
        failed = string.format(
          'ret=%s, errcode=%s, errmsg=%s',
          result.ret or '?',
          result.errcode or '?',
          result.errmsg or 'unknown'
        )
      end

      if failed then
        -- Session expired: credentials get cleared by the expiry
        -- flow below, retrying is pointless. Record error and
        -- run the expiry flow.
        if
          result
          and (result.ret == -14
            or result.errcode == Types.ErrorCode.SESSION_EXPIRED)
        then
          log.error('[Weixin] Failed to send message: ' .. failed)
          log.error('  Full response: ' .. vim.json.encode(result))
          handle_session_expired()
          return
        end

        -- First attempt failed: record warn and retry once.
        -- The message is re-queued at the head to preserve order.
        -- Use vim.schedule (not a direct call) so the retry jobid
        -- cannot be overwritten by the `or -1` below in the
        -- synchronous-callback case.
        if not msg_data.retried then
          msg_data.retried = true
          log.warn('[Weixin] Send failed, retrying once: ' .. failed)
          table.insert(message_queue, 1, msg_data)
          vim.schedule(process_queue)
          return
        end

        -- Retry also failed: final error
        log.error(
          '[Weixin] Failed to send message (after 1 retry): ' .. failed
        )
        if result then
          log.error('  Full response: ' .. vim.json.encode(result))
        end
      else
        log.debug(string.format('[Weixin] Message sent to %s', to_user_id))
      end

      -- Process next message in queue
      if #message_queue > 0 then
        vim.schedule(process_queue)
      end
    end
  ) or -1
end

--------------------------------------------------
-- Long-poll for updates
--------------------------------------------------
local function poll_updates()
  if State.is_polling() then
    return
  end

  State.set_polling(true)

  -- Start safety timer: if the API callback doesn't fire within
  -- POLL_SAFETY_TIMEOUT_MS, force-reset is_polling so the next
  -- timer tick can start a new poll. This prevents the polling
  -- from getting permanently stuck if the callback is somehow lost.
  stop_poll_safety_timer()
  poll_safety_timer = uv.new_timer()
  poll_safety_timer:start(POLL_SAFETY_TIMEOUT_MS, 0, function()
    vim.schedule(function()
      if State.is_polling() then
        log.warn('[Weixin] Poll safety timeout fired, resetting is_polling')
        State.set_polling(false)
      end
      stop_poll_safety_timer()
    end)
  end)

  Api.get_updates(State.get_updates_buf(), function(result, err)
    -- Stop safety timer and reset polling flag
    stop_poll_safety_timer()
    State.set_polling(false)

    if err then
      log.error('[Weixin] getupdates error: ' .. err)
      -- Timer will retry in 3 seconds
      return
    end

    if not result then
      log.error('[Weixin] Empty response from getupdates')
      return
    end

    -- Check for errors (ret is optional, nil or 0 means success)
    if result.ret and result.ret ~= 0 then
      log.error('[Weixin] getupdates failed:')
      log.error('  ret=' .. (result.ret or '?'))
      log.error('  errcode=' .. (result.errcode or '?'))
      log.error('  errmsg=' .. (result.errmsg or 'unknown'))

      -- Session expired
      if
        result.ret == -14
        or result.errcode == Types.ErrorCode.SESSION_EXPIRED
      then
        handle_session_expired()
      end
      return
    end

    -- Update sync cursor
    if result.get_updates_buf then
      State.set_updates_buf(result.get_updates_buf)
      State.save()
    end

    -- Process messages
    if result.msgs and #result.msgs > 0 then
      local state = State.get()
      local inbound =
        Message.extract_inbound(result.msgs, state.context_tokens)

      -- Update last sender
      if #inbound > 0 then
        State.set_last_from_user_id(inbound[#inbound].user_id)
      end

      -- Save context tokens
      State.save()

      -- Trigger callbacks
      local callback = State.get_callback()
      if callback then
        for _, msg in ipairs(inbound) do
          vim.schedule(function()
            callback(msg)
          end)
        end
      end
    end
  end)
end

--------------------------------------------------
-- Get typing ticket (lazy load)
--------------------------------------------------
local function ensure_typing_ticket(user_id, callback)
  local ticket = State.get_typing_ticket(user_id)
  if ticket then
    callback(ticket)
    return
  end

  Api.get_config(user_id, function(new_ticket, err)
    if err then
      log.warn('[Weixin] Failed to get typing ticket: ' .. err)
      return
    end

    State.set_typing_ticket(user_id, new_ticket)
    callback(new_ticket)
  end)
end

--------------------------------------------------
-- Public API: Connect
--------------------------------------------------
function M.connect(callback)
  -- Always store callback (even if not yet configured) so that
  -- reconnect() after login can use it.
  State.set_callback(callback)

  if State.is_running() then
    return
  end

  -- Load saved state first
  State.load()

  -- 检查是否有缓存的登录凭证
  if State.has_credentials() then
    local creds = State.get_credentials()
    log.info('[Weixin] Found cached credentials, using token...')

    -- 设置 API 使用缓存的 token
    Api.set_credentials(creds.bot_token, creds.account_id, creds.base_url)
  end

  -- Now check config (after setting cached credentials)
  local configured, err = Api.is_configured()
  if not configured then
    log.error('[Weixin] Configuration error: ' .. (err or 'unknown'))
    return
  end

  State.set_running(true)

  log.info('[Weixin] Starting long-polling...')

  -- Start polling timer
  local timer = uv.new_timer()
  State.set_timer(timer)

  timer:start(
    0,
    3000,
    vim.schedule_wrap(function()
      if State.is_running() then
        poll_updates()
      end
    end)
  )

  log.info('[Weixin] Connected')
end

--------------------------------------------------
-- Public API: Reconnect after re-login
-- Restarts long-polling with stored callback.
-- Called after re-login via HTTP API when session had expired.
-- Force-stops any lingering timer to ensure clean restart.
--------------------------------------------------
function M.reconnect()
  -- Force-stop any lingering timer (in case is_running is stale)
  stop_all_timers()
  State.set_running(false)
  State.set_polling(false)

  local callback = State.get_callback()
  if not callback then
    log.warn('[Weixin] No callback stored, cannot reconnect')
    return false
  end

  if not State.has_credentials() then
    log.warn('[Weixin] No credentials, cannot reconnect')
    return false
  end

  -- Apply stored credentials to API
  local creds = State.get_credentials()
  Api.set_credentials(creds.bot_token, creds.account_id, creds.base_url)

  State.set_running(true)

  log.info('[Weixin] Reconnecting (restarting long-polling)...')

  local timer = uv.new_timer()
  State.set_timer(timer)

  timer:start(
    0,
    3000,
    vim.schedule_wrap(function()
      if State.is_running() then
        poll_updates()
      end
    end)
  )

  log.info('[Weixin] Reconnected')
  return true
end

--------------------------------------------------
-- Public API: Disconnect
--------------------------------------------------
function M.disconnect()
  local timer = State.get_timer()
  if timer then
    timer:stop()
    timer:close()
    State.set_timer(nil)
  end

  stop_poll_safety_timer()

  State.set_running(false)
  State.set_polling(false)
  State.set_callback(nil)

  State.save()

  log.info('[Weixin] Disconnected')
end

--------------------------------------------------
-- Public API: Send message
--------------------------------------------------
function M.send_message(content, user_id)
  if not content or content == '' then
    return
  end

  -- Split long messages (Markdown-aware)
  local chunks = chunker.chunk(content, Types.Limits.MAX_MESSAGE_LENGTH)

  for _, chunk in ipairs(chunks) do
    if #message_queue < Types.Limits.MAX_QUEUE_SIZE then
      table.insert(message_queue, {
        content = chunk,
        to_user_id = user_id,
      })
    else
      log.warn('[Weixin] Message queue full, dropping message')
    end
  end

  process_queue()
end

--------------------------------------------------
-- Public API: Send typing indicator
--------------------------------------------------
function M.send_typing(user_id, is_typing)
  if not user_id then
    return
  end

  ensure_typing_ticket(user_id, function(ticket)
    if ticket then
      Api.send_typing(user_id, ticket, is_typing)
    end
  end)
end

--------------------------------------------------
-- Public API: Current session
--------------------------------------------------
function M.current_session()
  return State.get_session()
end

--------------------------------------------------
-- Public API: Set session
--------------------------------------------------
function M.set_session(session)
  State.set_session(session)
end

--------------------------------------------------
-- Public API: Get state info
--------------------------------------------------
function M.get_state()
  return State.get_info()
end

--------------------------------------------------
-- Public API: Clear state
--------------------------------------------------
function M.clear_state()
  State.clear()
  message_queue = {}
  log.info('[Weixin] State cleared')
end

--------------------------------------------------
-- Public API: Cleanup
--------------------------------------------------
function M.cleanup()
  M.disconnect()
end

--------------------------------------------------
-- Login support
--------------------------------------------------
local Login = require('chat.integrations.weixin.login')

--------------------------------------------------
-- Public API: Start QR code login
--
-- Returns `(started, err)` so the command layer can report a refusal instead
-- of silently doing nothing:
--   true   QR flow started; the outcome arrives through `callback`
--   false  refused (a QR is already pending) or the request never started
--------------------------------------------------
function M.login(callback)
  local login_state = Login.get_state()
  if login_state.in_progress then
    return false, 'a login is already in progress, scan the QR code on screen'
  end

  log.info('[Weixin] Starting QR code login...')

  local jobid = Login.start_qr_login({
    callback = function(result, err)
      if err then
        log.error('[Weixin] Login failed: ' .. err)
        -- Reset the flow. A failed fetch leaves `status` at "wait" with no
        -- started_at, which in_progress() would read as pending forever and
        -- block every later login attempt.
        Login.clear()
        if callback then
          callback(nil, err)
        end
        return
      end

      -- Start waiting for login (QR already displayed by start_qr_login)
      Login.wait_for_login({
        timeout_ms = 480000, -- 8 minutes
        on_qr_refresh = function(new_qr_url)
          Login.display_qrcode(new_qr_url)
        end,
        callback = function(login_result, login_err)
          if login_err then
            log.error('[Weixin] ' .. login_err)
            if callback then
              callback(nil, login_err)
            end
            return
          end

          -- Login successful
          log.info('')
          log.info('✅ ' .. login_result.message)
          log.info('Bot Token: ' .. (login_result.bot_token or 'N/A'))
          log.info('Account ID: ' .. login_result.account_id)

          -- 保存登录凭证到 state
          State.set_credentials({
            bot_token = login_result.bot_token,
            account_id = login_result.account_id,
            base_url = login_result.base_url,
            user_id = login_result.user_id,
          })
          State.save()
          log.info('[Weixin] Credentials saved')

          -- 同时更新 API 配置
          Api.set_credentials(
            login_result.bot_token,
            login_result.account_id,
            login_result.base_url
          )

          -- 重连（启动 long-polling）
          M.reconnect()

          if callback then
            callback(login_result, nil)
          end
        end,
      })
    end,
  })

  if not jobid or jobid <= 0 then
    Login.clear()
    log.error('[Weixin] Failed to request the QR code')
    return false, 'failed to request the QR code'
  end

  return true
end

--------------------------------------------------
-- Public API: Get login state
--------------------------------------------------
function M.get_login_state()
  return Login.get_state()
end

--------------------------------------------------
-- Public API: Human-readable status (used by `:Chat weixin status`)
--
-- One string, so the command layer stays a single `log.notify` call and the
-- wording is testable without driving a user command.
--------------------------------------------------
function M.status()
  local info = State.get_info()
  local login = Login.get_state()
  local lines = { 'Weixin (personal WeChat)' }

  if info.has_credentials then
    lines[#lines + 1] = '  state: connected'
    if info.account_id then
      lines[#lines + 1] = '  account: ' .. info.account_id
    end
    local polling = 'idle'
    if not info.is_running then
      polling = 'stopped'
    elseif info.is_polling then
      polling = 'running'
    end
    lines[#lines + 1] = '  polling: ' .. polling
  else
    lines[#lines + 1] = '  state: not logged in'
    if login.in_progress then
      if login.status == 'scaned' then
        lines[#lines + 1] = '  qr: scanned, waiting for confirmation'
      else
        lines[#lines + 1] = '  qr: waiting for scan'
      end
    end
    lines[#lines + 1] = '  run :Chat weixin login to sign in'
  end

  if info.session then
    lines[#lines + 1] = '  session: ' .. info.session
  end
  if info.context_token_count > 0 then
    lines[#lines + 1] = string.format(
      '  conversations cached: %d',
      info.context_token_count
    )
  end
  if info.last_from_user_id then
    lines[#lines + 1] = '  last sender: ' .. info.last_from_user_id
  end
  lines[#lines + 1] = '  file: ' .. info.path

  return table.concat(lines, '\n')
end

--------------------------------------------------
-- Public API: Logout
--
-- Returns whether there was anything to log out from, so `:Chat weixin
-- logout` can say "was not logged in" instead of claiming success.
--------------------------------------------------
function M.logout()
  local had_credentials = State.has_credentials()

  M.disconnect()

  -- Drop queued messages: without credentials every send would fail
  local dropped = #message_queue
  message_queue = {}
  send_jobid = -1
  if dropped > 0 then
    log.info(
      string.format('[Weixin] Logout dropped %d queued message(s)', dropped)
    )
  end

  State.clear()
  Api.clear_credentials()

  -- Drop any pending QR flow so a stale code cannot be confirmed afterwards
  Login.clear()
  Login.close_qrcode()

  log.info('[Weixin] Logged out, credentials cleared')
  return had_credentials
end

return M

