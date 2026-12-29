-- Auto-retry for LLM requests on connection errors, timeouts, API
-- rate limits and reasoning-only replies.
--
-- Three entry points share one per-session budget (`retry_counts`):
--   * a retryable curl exit code is handled straight from the job's exit
--     handler via handle_exit_error()
--   * an API-level rate-limit error (429, "requests too frequent", ...) is
--     claimed where the error payload is decoded (claim_api_retry) and
--     consumed at the very end of the exit handler (consume_api_retry): the
--     claim has to outlive the dying job, otherwise the deferred request
--     races the progress / spinner cleanup of the failed one
--   * a reply that carried nothing but reasoning content (no content, no tool
--     call) is handled at the end of the exit handler via
--     handle_reasoning_only(): nothing was committed to the history, so the
--     identical request is re-sent
local M = {}

local curl = require('chat.curl')
local log = require('chat.log')
local tokens = require('chat.tokens')

--- Error text for a reply that streamed nothing but reasoning content.
--- The auto-retry hint is appended by whoever reports the turn.
M.REASONING_ONLY_TEXT =
  'Empty response: reasoning content only (no content, no tool call).'

-- Per-session retry state
-- retry_counts[session_id] = number of retries attempted so far
local retry_counts = {}

-- Sessions currently waiting for auto-retry (during delay period)
-- retrying_sessions[session_id] = true
local retrying_sessions = {}

-- Pending retry timers per session
local timers = {}

-- jobid -> { session = string, armed = boolean, hint = string }
-- An API rate-limit error was seen on this job and the retry is waiting for
-- the job to finish exiting. `armed` is false when the budget was already
-- spent: the mark is kept so a second error payload of the same job (stream
-- chunk + buffered body) cannot restart the chain, and `hint` is replayed
-- instead of computing a second one against the advanced counter.
local api_pending = {}

-- Ceiling for the rate-limit backoff, in milliseconds. The wait doubles per
-- attempt starting at `retry_delay`, so an ambitious `max_retries` cannot
-- push the retry hours into the future.
local MAX_BACKOFF = 60000

--- Read the retry budget from the config.
--- @return integer max_retries
--- @return integer retry_delay Milliseconds
local function retry_settings()
  local config = require('chat.config')
  local retry = config.config.retry or {}
  return retry.max_retries or 3, retry.retry_delay or 2000
end

--- Wait before the n-th rate-limit retry: doubling from `retry_delay`.
--- A rate limit means the server explicitly asked to slow down, so waiting
--- the same short delay for every attempt would just be throttled again.
--- @param count integer Retry number (1-based)
--- @param retry_delay integer Configured base delay in milliseconds
--- @return integer delay Milliseconds
local function backoff_delay(count, retry_delay)
  local delay = retry_delay * (2 ^ (count - 1))
  if delay > MAX_BACKOFF then
    delay = MAX_BACKOFF
  end
  return math.floor(delay)
end

--- Check if a curl exit code is retryable
--- @param code integer The curl exit code
--- @return boolean True if the error is retryable
function M.is_retryable_error(code)
  return curl.is_retryable_error(code)
end

--- Check if a session is currently waiting for auto-retry
--- @param session_id string The session identifier
--- @return boolean True if session is in retry delay period
function M.is_retrying(session_id)
  return retrying_sessions[session_id] == true
end

--- Get the current retry count for a session
--- @param session_id string The session identifier
--- @return integer The number of retries attempted
function M.get_retry_count(session_id)
  return retry_counts[session_id] or 0
end

--- Reset retry count and cancel any pending retry for a session
--- Called when a new user message is sent or session is deleted
--- @param session_id string The session identifier
function M.reset_retry_count(session_id)
  if timers[session_id] then
    timers[session_id]:stop()
    timers[session_id] = nil
  end
  retrying_sessions[session_id] = nil
  retry_counts[session_id] = 0
end

--- Start the spinner, arm the timer and re-send the session's current
--- request messages once it fires.
---
--- Shared tail of both retry paths. The re-send goes through
--- protocol.request, so it picks up whatever the caller left in the
--- history (the failed turn's error message has no role and is therefore
--- not part of the request).
--- @param session_id string The session identifier
--- @param count integer Retry number being started (1-based, for the log)
--- @param max_retries integer Configured retry budget (for the log)
--- @param delay integer Delay in milliseconds
local function arm_request(session_id, count, max_retries, delay)
  retrying_sessions[session_id] = true

  -- Cancel any existing timer for this session
  if timers[session_id] then
    timers[session_id]:stop()
    timers[session_id] = nil
  end

  -- Keep spinner running for current session
  if session_id == require('chat.windows').current_session() then
    require('chat.spinners').start()
  end

  -- Schedule the retry after delay
  timers[session_id] = vim.defer_fn(function()
    timers[session_id] = nil
    retrying_sessions[session_id] = nil

    -- Check if session still exists
    local sessions = require('chat.sessions')
    if not sessions.exists(session_id) then
      retry_counts[session_id] = 0
      return
    end

    -- Re-send the request with current messages
    local messages = sessions.get_request_messages(session_id)
    local protocol = require('chat.protocol')
    local jobid, err = protocol.request({
      session = session_id,
      messages = messages,
    })

    if jobid and jobid > 0 then
      log.info(string.format(
        'Auto-retry %d/%d started, jobid: %d',
        count, max_retries, jobid
      ))
      return
    end

    -- The retry never started: no job will ever report back, so the reason
    -- has to reach the history or the turn ends in silence.
    log.error('Auto-retry failed to start request: ' .. tostring(err))
    retry_counts[session_id] = 0
    if session_id == require('chat.windows').current_session() then
      require('chat.spinners').stop()
    end
    require('chat.sessions.errors').append(session_id, err)
  end, delay)
end

--- Attempt to schedule an auto-retry for a session
--- Uses get_request_messages to re-send the same messages
--- @param session_id string The session identifier
--- @return string|nil Hint message if retryable, nil if not retryable
function M.schedule_retry(session_id)
  local max_retries, retry_delay = retry_settings()

  local count = retry_counts[session_id] or 0
  if count >= max_retries then
    -- Max retries reached, reset state
    retry_counts[session_id] = 0
    retrying_sessions[session_id] = nil
    return string.format(
      'All %d auto-retries exhausted. Press r to retry manually.',
      max_retries
    )
  end

  count = count + 1
  retry_counts[session_id] = count
  arm_request(session_id, count, max_retries, retry_delay)

  local remaining = max_retries - count
  return string.format(
    'Auto-retry %d/%d (%d remaining).',
    count, max_retries, remaining
  )
end

--- Claim an auto-retry for an API-level rate-limit error.
---
--- Called where the error payload is decoded (a stream chunk in on_stdout or
--- a buffered body in on_exit): only free rate limits qualify, because they
--- clear on their own while a quota exhaustion (a long window) or a server
--- error (5xx) does not. Those two keep the existing answer - rotate to the
--- next api key when one is configured, otherwise show the error.
---
--- The retry itself is scheduled later by consume_api_retry(), so it cannot
--- race the dying job's progress / spinner cleanup. Because the retried
--- request re-sends the same messages, an error that already streamed
--- output is never claimed: that would duplicate what the user can see.
--- @param jobid integer The failing job id
--- @param session string|nil Session id of the failing job
--- @param code number|string|nil Error code from the API response
--- @param msg string|nil Error message from the API response
--- @param streamed boolean True when any content / tool delta was received
--- @return string|nil hint Text to append to the error message; nil when
---   this is not a rate limit or nothing can be retried
function M.claim_api_retry(jobid, session, code, msg, streamed)
  local existing = api_pending[jobid]
  if existing then
    -- Duplicate error event for the same job (stream chunk + buffered
    -- body): replay the first hint, never advance the budget twice
    return existing.hint
  end
  if session == nil or streamed then
    return nil
  end
  if tokens.classify_error(code, msg) ~= 'rate_limit' then
    return nil
  end

  local max_retries, retry_delay = retry_settings()
  local count = retry_counts[session] or 0
  if count >= max_retries then
    -- Out of budget: keep the mark (armed = false) so the same job cannot
    -- restart the chain, and reset the counter the way schedule_retry does
    local hint = string.format(
      'All %d auto-retries exhausted. Press r to retry manually.',
      max_retries
    )
    api_pending[jobid] = { session = session, armed = false, hint = hint }
    retry_counts[session] = 0
    retrying_sessions[session] = nil
    return hint
  end

  count = count + 1
  retry_counts[session] = count
  local delay = backoff_delay(count, retry_delay)
  local hint = string.format(
    'Auto-retry %d/%d in %gs.',
    count,
    max_retries,
    delay / 1000
  )
  api_pending[jobid] = { session = session, armed = true, hint = hint }
  return hint
end

--- Check whether a job carries a pending API rate-limit retry claim.
--- Used by the protocol exit handlers to suppress the curl-level error path
--- that would otherwise append a second failure message for the same turn.
--- @param jobid integer The job id
--- @return boolean
function M.has_api_retry(jobid)
  return api_pending[jobid] ~= nil
end

--- Consume an API rate-limit claim and schedule the retried request.
---
--- Called at the very end of the job's exit handler, after the failed job's
--- bookkeeping is cleaned up and the spinner is stopped. The wait doubles
--- per attempt (see backoff_delay) so the server is left alone for longer
--- each round while the api key's cooldown has time to expire.
--- @param jobid integer The failing job id
--- @param session string|nil Session id of the failing job
--- @return boolean True when a retry was scheduled
function M.consume_api_retry(jobid, session)
  local entry = api_pending[jobid]
  api_pending[jobid] = nil
  if not entry or entry.session ~= session or not entry.armed then
    return false
  end

  local count = retry_counts[session] or 0
  if count == 0 then
    -- The budget was reset while the job was dying (manual retry, nudge):
    -- that request owns the turn now, never race it into a second one
    return false
  end

  local max_retries, retry_delay = retry_settings()
  local delay = backoff_delay(count, retry_delay)
  log.info(string.format(
    'Auto-retry %d/%d armed after an api rate limit (session %s, %dms)',
    count,
    max_retries,
    tostring(session),
    delay
  ))
  arm_request(session, count, max_retries, delay)
  return true
end

--- Drop an API rate-limit claim (user cancelled, or session vanished).
--- @param jobid integer The failing job id
function M.clear_api_retry(jobid)
  api_pending[jobid] = nil
end

--- Handle a curl exit error, potentially scheduling an auto-retry
--- @param session_id string The session identifier
--- @param code integer The curl exit code
--- @return string|nil Hint message if retryable, nil if not retryable
function M.handle_exit_error(session_id, code)
  if not M.is_retryable_error(code) then
    return nil
  end
  return M.schedule_retry(session_id)
end

--- Handle a reply that carried nothing but reasoning content.
---
--- The model streamed its thinking and then stopped without producing any
--- content and without calling a tool. Nothing was committed to the history
--- either, so re-sending the identical request is safe - the same answer the
--- connection-failure path gives, on the same per-session budget
--- (`max_retries`) and with the same reset after a normal reply.
--- @param session_id string|nil The session identifier
--- @return string|nil Hint message to append to the session, nil when the
---   session is unknown
function M.handle_reasoning_only(session_id)
  if session_id == nil then
    return nil
  end
  log.info(
    'Auto-retry: reply carried reasoning content only (no content, '
      .. 'no tool call)'
  )
  return M.schedule_retry(session_id)
end

--- Cancel any pending retry for a session
--- @param session_id string The session identifier
function M.cancel_retry(session_id)
  if timers[session_id] then
    timers[session_id]:stop()
    timers[session_id] = nil
  end
  retrying_sessions[session_id] = nil
  retry_counts[session_id] = 0
  -- A cancelled turn must not arm a retry that is still waiting for its job
  -- to exit
  for jobid, entry in pairs(api_pending) do
    if entry.session == session_id then
      api_pending[jobid] = nil
    end
  end
end

return M

