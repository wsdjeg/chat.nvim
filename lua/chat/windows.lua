local M = {}

local config = require('chat.config')
local sessions = require('chat.sessions')
local log = require('chat.log')
local spinners = require('chat.spinners')
local protocol = require('chat.protocol')
local queue = require('chat.queue')

-- Submodules
local result = require('chat.windows.result')
local prompt = require('chat.windows.prompt')
local keymaps = require('chat.windows.keymaps')

-- Session state
local current_session
local services_started = false

--- Ensure current_session is valid.
--- If it was deleted (e.g. via HTTP API), find an available session or create one.
--- On first open (current_session is nil), always create a new session.
--- @return string session_id
local function ensure_session()
  if current_session and sessions.exists(current_session) then
    return current_session
  end

  if current_session then
    -- Session was deleted externally, find an available one
    local all = sessions.get()
    local s = {}
    for id, _ in pairs(all) do
      table.insert(s, id)
    end
    table.sort(s)
    if #s > 0 then
      current_session = s[1]
    else
      current_session = sessions.new()
    end
  else
    -- First open: always create a new session
    current_session = sessions.new()
  end
  return current_session
end

-- Validate API key before opening
local function validate_api_key()
  if
    (
      type(config.config.api_key) == 'table'
      and vim.tbl_isempty(config.config.api_key)
    )
    or (
      type(config.config.api_key) == 'string'
      and #config.config.api_key == 0
    )
  then
    log.notify('api_key is required!', 'WarningMsg')
    return false
  end
  return true
end

--- Start a request, and when it cannot start, show the reason in the chat.
---
--- A request that never starts used to be reported by a single log line: the
--- session stayed empty, no reply ever arrived, and a remote client kept its
--- in-progress indicator forever. The reason now becomes an error message in
--- the history (visible in the result window, `GET /messages` and the IM
--- integrations) plus a `done` frame for SSE subscribers.
--- @param session string Session ID
--- @param messages table Request messages
--- @return integer|nil jobid Job id that was started, nil on failure
local function start_request(session, messages)
  local jobid, err = protocol.request({
    session = session,
    messages = messages,
  })
  if jobid and jobid > 0 then
    return jobid
  end

  log.error('Failed to start request: ' .. tostring(err or 'jobid is nil'))
  require('chat.sessions.errors').append(session, err)
  return nil
end

-- Start background services (queue, http, integrations, mcp)
-- Idempotent: safe to call multiple times
local function start_services()
  if services_started then
    return
  end
  services_started = true

  queue.start()
  if config.config.http.api_key ~= '' then
    require('chat.http').start()
  end

  require('chat.integrations').on_message(function(message)
    queue.push(message.session, {
      content = message.content,
      origin = 'integration',
    })
  end)
  require('chat.mcp').connect()
end

--- Dispatch a skill command and append its output as a message.
---
--- Only the *content* channel lands in the session: a string return or a
--- ChatSkillResult table. State-type receipts come back as nil from
--- skills.notify() for every origin, so a state change (/title, /model, /cwd,
--- /pin, /retry) never appends anything — the receipt is a transient popup
--- for the local prompt and pure silence for remote callers.
---
--- Handler return convention:
---   nil      -> no output
---   string   -> append as assistant message (backward compatible)
---   table    -> { content=string, role="user"|"assistant", request=boolean }
--- @param session string Session ID
--- @param text string Raw input starting with /
--- @param origin? 'local'|'http'|'integration'|'scheduler'|'tool' Who sent it
local function dispatch_skill(session, text, origin)
  local skills = require('chat.skills')
  local output = skills.dispatch(text, session, origin)

  if not sessions.exists(session) then
    return
  end

  -- Table return: full control over message role and LLM request
  if type(output) == 'table' and (output.content or output.images) then
    local msg = {
      role = output.role or 'assistant',
      content = output.content or '',
      -- Image references travel with the message; the bytes are read and
      -- encoded by the protocol layer when the request body is built.
      images = output.images,
      created = os.time(),
    }
    sessions.append_message(session, msg)
    M.on_message(session, msg)
    require('chat.sessions.storage').write_cache(session)

    -- Optionally trigger LLM request
    if output.request then
      sessions.reset_retry_count(session)
      local jobid = start_request(
        session,
        sessions.get_request_messages(session)
      )
      if jobid and session == current_session then
        spinners.start()
      end
    end
  -- String return: append as assistant message (backward compatible)
  elseif type(output) == 'string' then
    local msg = {
      role = 'assistant',
      content = output,
      created = os.time(),
    }
    sessions.append_message(session, msg)
    M.on_message(session, msg)
    require('chat.sessions.storage').write_cache(session)
  end
  -- nil or false: no output
end

-- Close all windows
function M.close()
  result.close()
  prompt.close()
end

-- Rename current session title via vim.ui.input
function M.rename_title()
  if not current_session then
    return
  end
  local old_title = sessions.get_session_title(current_session) or ''
  vim.ui.input({
    prompt = 'Session title: ',
    default = old_title,
  }, function(input)
    if input and input ~= '' then
      sessions.set_session_title(current_session, input)
      M.redraw_title()
    end
  end)
end

--- Start backend services without opening UI windows.
--- Starts queue, http, integrations, mcp.
--- Does NOT create a session — in headless mode, sessions are created
--- on demand via HTTP API (POST /session/new).
--- @param opt? table optional config, supports `cwd`
--- @return string|nil session_id
function M.start(opt)
  if not validate_api_key() then
    return
  end

  -- In headless mode, don't auto-create a session.
  -- Sessions are created on demand via HTTP API.
  -- Only restore existing session if available.
  if current_session and sessions.exists(current_session) then
    -- Handle cwd option for existing session
    if opt and opt.cwd then
      if sessions.is_in_progress(current_session) then
        log.notify('session is in progress, can not change cwd.', 'WarningMsg')
      else
        sessions.change_cwd(current_session, opt.cwd)
      end
    end
  end

  start_services()

  return current_session
end

-- Open chat windows
function M.open(opt)
  if not validate_api_key() then
    return
  end

  -- Initialize or restore session (handles externally deleted sessions)
  ensure_session()
  if not current_session then
    log.notify('创建会话过于频繁，请稍后重试', 'ErrorMsg')
    return
  end

  -- Handle cwd option
  if opt and opt.cwd then
    if sessions.is_in_progress(current_session) then
      log.notify('session is in progress, can not change cwd.', 'WarningMsg')
    else
      sessions.change_cwd(current_session, opt.cwd)
    end
  end

  -- Handle session switch or redraw
  if
    (opt and opt.redraw)
    or (opt and opt.session and opt.session ~= current_session)
  then
    current_session = (opt.session or current_session)
    M.render_result_buf()
  end

  -- Calculate window position
  local start_row = math.floor(vim.o.lines * (1 - config.config.height) / 2)
  local start_col = math.floor(vim.o.columns * (1 - config.config.width) / 2)
  local screen_height = math.floor(vim.o.lines * config.config.height)
  local screen_width = math.floor(vim.o.columns * config.config.width)

  -- Create or restore result window
  if not result.is_buf_valid() then
    result.create_buffer(current_session)
    keymaps.setup_result_keymaps(result.get_buf(), {
      close_fn = M.close,
      focus_prompt_fn = prompt.focus,
      delete_message_fn = function()
        if not current_session or not sessions.exists(current_session) then
          return
        end
        result.delete_message_at_cursor(current_session)
      end,
      load_more_fn = function()
        if not current_session or not sessions.exists(current_session) then
          return
        end
        result.load_more(current_session)
      end,
    })
  end

  if not vim.api.nvim_win_is_valid(result.get_win()) then
    result.open_window(
      result.get_buf(),
      start_row,
      start_col,
      screen_height,
      screen_width
    )
  end

  -- Create or restore prompt window
  if not prompt.is_buf_valid() then
    prompt.create_buffer()
    keymaps.setup_prompt_keymaps(prompt.get_buf(), {
      close_fn = M.close,
      focus_result_fn = function()
        if vim.api.nvim_win_is_valid(result.get_win()) then
          vim.api.nvim_set_current_win(result.get_win())
        end
      end,
      cancel_progress_fn = function()
        if current_session and sessions.exists(current_session) then
          sessions.cancel_progress(current_session)
        end
      end,
      scroll_to_bottom_fn = result.scroll_to_bottom,
      send_message_fn = function()
        if not current_session or not sessions.exists(current_session) then
          log.notify('No active session. Please create or select a session.', 'ErrorMsg')
          return
        end
        local content = prompt.get_content()
        if sessions.is_in_progress(current_session) then
          log.notify(
            { 'Request in progress.', 'Press Ctrl-C to cancel.' },
            'WarningMsg'
          )
          return
        end

        local text = table.concat(content, '\n')

        -- Refuse whitespace-only input: pressing <Enter> on an empty prompt
        -- must not append an empty user message or hit the provider.
        if vim.trim(text) == '' then
          log.notify('Empty message, nothing to send.', 'WarningMsg')
          return
        end

        -- Skill invocation: /name [args]
        if text:sub(1, 1) == '/' then
          dispatch_skill(current_session, text, 'local')
          prompt.clear()
          return
        end

        local message = {
          role = 'user',
          content = text,
          created = os.time(),
        }
        sessions.append_message(current_session, message)
        M.on_message(current_session, message)
        prompt.clear()
        require('chat.sessions.storage').write_cache(current_session)

        sessions.reset_retry_count(current_session)
        local jobid = start_request(
          current_session,
          sessions.get_request_messages(current_session)
        )

        if jobid then
          spinners.start()
          log.debug('curl request jobid is ' .. tostring(jobid))
        end
      end,
      retry_message_fn = function()
        if not current_session or not sessions.exists(current_session) then
          log.notify('No active session. Please create or select a session.', 'ErrorMsg')
          return
        end
        if sessions.is_in_progress(current_session) then
          log.notify('Request is in progress.')
          return
        end
        local messages = sessions.get_request_messages(current_session)
        -- The request ends with the context notice: judge by the real
        -- last message whether this turn can be retried.
        local stripped =
          require('chat.context').strip_trailing_notice(messages)
        if #stripped > 0 and stripped[#stripped].role ~= 'assistant' then
          sessions.reset_retry_count(current_session)
          local jobid = start_request(current_session, messages)
          if jobid then
            spinners.start()
          end
        end
      end,

      rename_title_fn = M.rename_title,
    })
  end

  if not prompt.is_valid() then
    prompt.open_window(
      prompt.get_buf(),
      start_col,
      start_row + screen_height - 3,
      screen_width,
      current_session
    )
  else
    if vim.api.nvim_win_get_buf(prompt.get_win()) ~= prompt.get_buf() then
      vim.api.nvim_win_set_buf(prompt.get_win(), prompt.get_buf())
    end
    prompt.focus()
    M.redraw_title()
  end

  -- Start spinner if request in progress
  if sessions.is_in_progress(current_session) then
    spinners.start()
  else
    spinners.stop()
  end

  -- Start background services (idempotent)
  start_services()
end

-- Get current session ID
function M.current_session()
  return current_session
end

--- Check if TUI windows are open
--- @return boolean
function M.is_open()
  return vim.api.nvim_win_is_valid(result.get_win())
end

--- Deliver a message to a session.
---
--- `content` stays a plain string: every caller (queue, HTTP, integrations,
--- tests) already speaks in strings, and the routing information travels in
--- the third argument instead of being smuggled into the payload.
--- @param session string Session ID
--- @param content string Message content
--- @param entry? ChatQueueEntry The queue entry this message came from
--- @return boolean|nil true when the message is fully handled (skill, empty
---   input, or a request that could not start), nil when an LLM request is
---   running or nothing happened
function M.send_message(session, content, entry)
  if not content or not sessions.exists(session) then
    return
  end

  -- Who asked for this message: the queue entry carries the origin, direct
  -- callers (no entry) are local by definition.
  local origin = entry and entry.origin or 'local'

  -- Whitespace-only content would append an empty user message and start a
  -- pointless request. Report it as handled so the queue drops it instead of
  -- retrying. A message carrying image references is never empty, even when
  -- the caption is blank: the picture is the message.
  local images = entry and entry.images or nil
  local has_images = type(images) == 'table' and #images > 0
  if vim.trim(content) == '' and not has_images then
    log.debug('Skip empty message for session: ' .. session)
    return true
  end

  -- Skill invocation: /name [args]
  -- Returns true so the queue knows the message was handled (no LLM request)
  if content:sub(1, 1) == '/' then
    dispatch_skill(session, content, origin)
    return true
  end

  sessions.clear_cancelled(session)
  sessions.nudge_reset(session)
  local msg = {
    role = 'user',
    content = content,
    -- Image references ride along with the user turn; the protocol layer
    -- reads and base64-encodes the files when it builds the request body.
    images = has_images and images or nil,
    created = os.time(),
  }
  sessions.append_message(session, msg)
  M.on_message(session, msg)
  require('chat.sessions.storage').write_cache(session)

  sessions.reset_retry_count(session)
  local jobid = start_request(session, sessions.get_request_messages(session))

  if jobid then
    if session == current_session then
      spinners.start()
    end
    log.debug(
      string.format(
        'curl request jobid is %s (origin=%s)',
        tostring(jobid),
        origin
      )
    )
    return
  end

  -- The request never started, so the turn is over: report it as handled.
  -- Leaving it pending would keep the session listed as `in_progress` for
  -- remote clients forever (the queue never drains) and requeue the user
  -- message a few more times, duplicating the error on every attempt.
  log.debug(
    string.format('curl request was not started (origin=%s)', origin)
  )
  return true
end

-- Message handling - forward to result module
function M.on_message(session, message)
  result.on_message(session, current_session, message)
end

function M.on_tool_call_done(session, messages)
  result.on_tool_call_done(session, current_session, messages)
end

function M.on_tool_call_start(session, message)
  result.on_tool_call_start(session, current_session, message)
end

-- Update window titles
---
--- Both title builders read session state (provider/model, cwd, title, token
--- usage), so the session has to travel with the call: a skill invoked
--- remotely (HTTP / POST) may touch session A while the desktop window shows
--- session B. Passing the session explicitly keeps the pills in sync with
--- what changed instead of repainting the wrong session.
---
--- The desktop windows only ever display `current_session`, so any other
--- session is a no-op here — the new state is already persisted and shows up
--- as soon as the user switches to that session.
---
--- @param session? string Session whose title should be rebuilt (default: current)
function M.redraw_title(session)
  session = session or M.current_session()
  if not session or session ~= M.current_session() then
    return
  end
  prompt.redraw_title(session)
end

--- Rebuild the result window title.
--- The title text stays the literal `text` argument; the session is used for
--- the session pill (session title, token usage, spinner frame).
--- @param text string Fallback label for the session pill
--- @param session? string Session whose title should be rebuilt (default: current)
function M.set_result_win_title(text, session)
  session = session or M.current_session()
  if not session or session ~= M.current_session() then
    return
  end
  result.set_title(text, session)
end

-- Render result buffer content
function M.render_result_buf()
  result.render(current_session)
end

-- Push streaming text to result window
function M.push_text(chunk)
  result.push_text(chunk)
end

return M

