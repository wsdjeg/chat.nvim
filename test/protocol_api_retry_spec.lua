-- Coverage for the API rate-limit auto-retry wiring in the protocol
-- handlers (lua/chat/protocol/{openai,anthropic,gemini}.lua).
--
-- Unlike test/protocol_stream_spec.lua, `chat.sessions.retry` is the REAL
-- module here: the point is that a free rate limit with nowhere to rotate
-- the api key to is claimed for a timed retry, surfaced with its hint, and
-- armed at the very end of the job's exit handler.
--
-- The provider under test has a SINGLE key, so failover.should() is false
-- and the rotation branch is never taken.
local lu = require('luaunit')

local real_sessions = package.loaded['chat.sessions']
  or require('chat.sessions')
local real_windows = package.loaded['chat.windows'] or require('chat.windows')
local real_spinners = package.loaded['chat.spinners']
  or require('chat.spinners')
local real_retry = package.loaded['chat.sessions.retry']
  or require('chat.sessions.retry')
local real_continue = package.loaded['chat.sessions.continue']
  or require('chat.sessions.continue')
local real_protocol = package.loaded['chat.protocol']
  or require('chat.protocol')

local config = require('chat.config')
local tokens = require('chat.tokens')
local failover = require('chat.sessions.failover')

local S = {}

local function sessions_stub()
  return {
    on_progress = function() end,
    on_progress_reasoning_content = function() end,
    on_progress_tool_call = function() end,
    on_progress_tool_call_done = function()
      S.tool_done = true
    end,
    set_progress_finish_reason = function(_, r)
      S.finish_reason = r
    end,
    get_progress_finish_reason = function()
      return S.finish_reason
    end,
    set_progress_usage = function() end,
    get_progress_session = function()
      return S.session
    end,
    append_message = function(_, msg)
      table.insert(S.appended, msg)
    end,
    write_cache = function()
      S.cache_writes = (S.cache_writes or 0) + 1
    end,
    on_progress_exit = function() end,
    on_progress_partial = function() end,
    on_progress_done = function()
      S.done = true
    end,
    on_complete = function()
      S.complete = true
    end,
    get_progress_message = function()
      return S.progress_text
    end,
    get_progress_reasoning_content = function()
      return S.reasoning_text
    end,
    -- reasoning-only detection: off unless a test opts in
    is_reasoning_only = function()
      return S.reasoning_only == true
    end,
    has_pending_async_tools = function()
      return false
    end,
    send_tool_results = function() end,
    nudge_if_dirty = function() end,
    get_messages = function()
      return {}
    end,
    get_request_messages = function()
      return { { role = 'user', content = 'hi' } }
    end,
    -- required by chat.sessions.retry's deferred callback
    exists = function()
      return true
    end,
  }
end

local function windows_stub()
  return {
    on_message = function(_, msg)
      table.insert(S.ui_messages, msg)
    end,
    current_session = function()
      return S.session
    end,
  }
end

local function spinners_stub()
  return {
    stop = function() end,
    start = function()
      S.spinner_starts = S.spinner_starts + 1
    end,
  }
end

local function continue_stub()
  return {
    continue = function()
      return nil, nil
    end,
  }
end

--- chat.protocol.request is what the deferred retry calls to re-send.
local function protocol_stub()
  return {
    request = function(opts)
      table.insert(S.protocol_calls, opts)
      return 4242
    end,
  }
end

local function load_openai_fresh()
  package.loaded['chat.sessions'] = sessions_stub()
  package.loaded['chat.windows'] = windows_stub()
  package.loaded['chat.spinners'] = spinners_stub()
  package.loaded['chat.sessions.retry'] = real_retry
  package.loaded['chat.sessions.continue'] = continue_stub()
  package.loaded['chat.protocol'] = protocol_stub()
  package.loaded['chat.protocol.openai'] = nil
  return require('chat.protocol.openai')
end

local function restore_modules()
  package.loaded['chat.sessions'] = real_sessions
  package.loaded['chat.windows'] = real_windows
  package.loaded['chat.spinners'] = real_spinners
  package.loaded['chat.sessions.retry'] = real_retry
  package.loaded['chat.sessions.continue'] = real_continue
  package.loaded['chat.protocol'] = real_protocol
  package.loaded['chat.protocol.openai'] = nil
end

local function reset_state()
  S = {
    session = 'sess-api-retry',
    appended = {},
    ui_messages = {},
    deferred = {},
    protocol_calls = {},
    spinner_starts = 0,
    cache_writes = 0,
    finish_reason = nil,
    progress_text = nil,
    reasoning_text = nil,
    done = false,
    complete = false,
    -- reasoning-only reply detection: off unless a test opts in
    reasoning_only = false,
  }
end

--- Trigger on_stdout and let vim.schedule callbacks run.
local function flush()
  vim.wait(200, function()
    return false
  end, 20)
end

TestProtocolApiRetry = {}

function TestProtocolApiRetry:setUp()
  reset_state()
  self.saved_api_key = config.config.api_key
  -- ONE key: failover.should() is false, so the rate-limit retry owns it
  config.config.api_key = { testprov = 'only-key' }
  self.saved_retry = config.config.retry
  config.config.retry = { max_retries = 3, retry_delay = 2000 }
  tokens.reset()
  failover.cancel(S.session)
  real_retry.cancel_retry(S.session)

  self.defer_orig = vim.defer_fn
  vim.defer_fn = function(fn, delay)
    table.insert(S.deferred, { fn = fn, delay = delay })
    return { stop = function() end }
  end

  self.proto = load_openai_fresh()
end

function TestProtocolApiRetry:tearDown()
  restore_modules()
  vim.defer_fn = self.defer_orig
  config.config.api_key = self.saved_api_key
  config.config.retry = self.saved_retry
  tokens.reset()
  failover.cancel(S.session)
  real_retry.cancel_retry(S.session)
end

--- The error a provider returns when requests are too frequent.
local RATE_LIMIT_BODY =
  'data: {"error":{"code":"AccountRateLimitExceeded","message":"Requests are too frequent. Please reduce your request frequency, wait a short moment, and retry your request."}}'

function TestProtocolApiRetry:test_sse_rate_limit_is_claimed_and_hinted()
  self.proto.on_stdout(501, { RATE_LIMIT_BODY, '' })
  flush()
  lu.assertEquals(#S.appended, 1)
  lu.assertStrContains(S.appended[1].error, 'AccountRateLimitExceeded')
  lu.assertStrContains(S.appended[1].error, 'Auto-retry 1/3 in 2s.')
  lu.assertEquals(1, real_retry.get_retry_count(S.session))
  lu.assertTrue(real_retry.has_api_retry(501))
  -- nothing is armed until the job actually exits
  lu.assertEquals(0, #S.deferred)
end

function TestProtocolApiRetry:test_exit_arms_the_retry_timer()
  self.proto.on_stdout(502, { RATE_LIMIT_BODY, '' })
  flush()
  self.proto.on_exit(502, 0, 0)
  flush()
  lu.assertEquals(1, #S.deferred)
  lu.assertEquals(2000, S.deferred[1].delay)
  lu.assertFalse(real_retry.has_api_retry(502), 'claim consumed on exit')
  -- the claim is spent: no nudge / tool-result follow-up raced into it
  lu.assertEquals(1, #S.appended)
end

function TestProtocolApiRetry:test_deferred_retry_resends_the_request()
  self.proto.on_stdout(503, { RATE_LIMIT_BODY, '' })
  flush()
  self.proto.on_exit(503, 0, 0)
  flush()
  S.deferred[1].fn()
  lu.assertEquals(1, #S.protocol_calls)
  lu.assertEquals(S.session, S.protocol_calls[1].session)
  lu.assertEquals(
    { { role = 'user', content = 'hi' } },
    S.protocol_calls[1].messages
  )
  lu.assertEquals(1, S.spinner_starts)
end

function TestProtocolApiRetry:test_buffered_body_rate_limit_is_claimed_on_exit()
  -- Same error, but with no SSE framing: it lands in the body buffer and is
  -- decoded when the job exits.
  self.proto.on_stdout(504, {
    '{"error":{"code":"AccountRateLimitExceeded","message":"Requests are too frequent."}}',
    '',
  })
  flush()
  lu.assertEquals(0, #S.appended, 'nothing decided until the body is decoded')
  self.proto.on_exit(504, 0, 0)
  flush()
  lu.assertEquals(1, #S.appended)
  lu.assertStrContains(S.appended[1].error, 'Auto-retry 1/3')
  lu.assertEquals(1, #S.deferred)
end

function TestProtocolApiRetry:test_quota_error_is_not_retried_on_a_timer()
  -- Only free rate limits clear on their own. A quota exhaustion keeps the
  -- plain error message (no auto-retry hint) and arms nothing.
  self.proto.on_stdout(505, {
    'data: {"error":{"code":"AccountQuotaExceeded","message":"You have exceeded the 5-hour usage quota"}}',
    '',
  })
  flush()
  self.proto.on_exit(505, 0, 0)
  flush()
  lu.assertEquals(1, #S.appended)
  lu.assertNotStrContains(S.appended[1].error, 'Auto-retry')
  lu.assertEquals(0, #S.deferred)
  lu.assertEquals(0, real_retry.get_retry_count(S.session))
end

function TestProtocolApiRetry:test_server_error_is_not_retried_on_a_timer()
  self.proto.on_stdout(506, {
    'data: {"error":{"code":503,"message":"service unavailable"}}',
    '',
  })
  flush()
  self.proto.on_exit(506, 0, 0)
  flush()
  lu.assertEquals(1, #S.appended)
  lu.assertNotStrContains(S.appended[1].error, 'Auto-retry')
  lu.assertEquals(0, #S.deferred)
end

function TestProtocolApiRetry:test_streamed_output_blocks_the_retry()
  -- The reply was already visible: re-sending the same messages would
  -- duplicate it, so the error stands on its own.
  self.proto.on_stdout(507, {
    'data: {"choices":[{"delta":{"content":"partial"}}]}',
    '',
    RATE_LIMIT_BODY,
    '',
  })
  flush()
  self.proto.on_exit(507, 0, 3800)
  flush()
  lu.assertEquals(1, #S.appended)
  lu.assertNotStrContains(S.appended[1].error, 'Auto-retry')
  lu.assertEquals(0, #S.deferred)
end

function TestProtocolApiRetry:test_user_cancel_drops_the_claim()
  self.proto.on_stdout(508, { RATE_LIMIT_BODY, '' })
  flush()
  lu.assertTrue(real_retry.has_api_retry(508))
  -- signal 2 = user cancelled
  self.proto.on_exit(508, 0, 2)
  flush()
  lu.assertFalse(real_retry.has_api_retry(508))
  lu.assertEquals(0, #S.deferred)
  local cancelled = {}
  for _, m in ipairs(S.appended) do
    if m.error and m.error:find('cancelled') then
      table.insert(cancelled, m)
    end
  end
  lu.assertEquals(1, #cancelled)
end

function TestProtocolApiRetry:test_budget_exhaustion_shows_exhausted_hint()
  -- Three claimed retries, then the fourth error reports the budget is gone
  for i = 1, 3 do
    local jid = 600 + i
    self.proto.on_stdout(jid, { RATE_LIMIT_BODY, '' })
    flush()
    self.proto.on_exit(jid, 0, 0)
    flush()
    S.appended = {}
  end
  self.proto.on_stdout(610, { RATE_LIMIT_BODY, '' })
  flush()
  lu.assertEquals(1, #S.appended)
  lu.assertStrContains(S.appended[1].error, 'All 3 auto-retries exhausted')
  lu.assertStrContains(S.appended[1].error, 'Press r to retry manually')
  -- and nothing more is armed
  local before = #S.deferred
  self.proto.on_exit(610, 0, 0)
  flush()
  lu.assertEquals(before, #S.deferred)
end

--------------------------------------------------------------------------------
-- Reasoning-only replies: the model streamed thinking and stopped without
-- any content and without a tool call. Nothing reached the history, so the
-- identical request is re-tried on the same budget as a connection failure.
--------------------------------------------------------------------------------

--- A reply that streamed only a reasoning delta and then finished with stop.
local REASONING_ONLY_STREAM = {
  'data: {"choices":[{"delta":{"reasoning_content":"thinking hard"}}]}',
  '',
  'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}',
  '',
}

function TestProtocolApiRetry:test_reasoning_only_reply_is_retried()
  S.reasoning_only = true
  self.proto.on_stdout(701, REASONING_ONLY_STREAM)
  flush()
  self.proto.on_exit(701, 0, 0)
  flush()
  -- the reasoning-only turn is NOT committed to the history: nothing usable
  -- streamed, so nothing may become an assistant message
  lu.assertFalse(S.done, 'no assistant message is flushed')
  lu.assertFalse(S.complete)
  lu.assertEquals(1, #S.deferred, 'a retry is armed')
  lu.assertEquals(2000, S.deferred[1].delay)
  lu.assertEquals(1, real_retry.get_retry_count(S.session))
  -- the user is told why the turn restarted
  lu.assertEquals(1, #S.appended)
  lu.assertStrContains(S.appended[1].error, 'reasoning content only')
  lu.assertStrContains(S.appended[1].error, 'Auto-retry 1/3')
end

function TestProtocolApiRetry:test_reasoning_only_retry_resends_the_request()
  S.reasoning_only = true
  self.proto.on_stdout(702, REASONING_ONLY_STREAM)
  flush()
  self.proto.on_exit(702, 0, 0)
  flush()
  S.deferred[1].fn()
  lu.assertEquals(1, #S.protocol_calls)
  lu.assertEquals(S.session, S.protocol_calls[1].session)
  lu.assertEquals(
    { { role = 'user', content = 'hi' } },
    S.protocol_calls[1].messages
  )
end

function TestProtocolApiRetry:test_reasoning_only_budget_is_bounded()
  -- Same budget as a connection failure: three retries, then the exhausted
  -- message, and nothing more is armed.
  S.reasoning_only = true
  for i = 1, 3 do
    local jid = 710 + i
    self.proto.on_stdout(jid, REASONING_ONLY_STREAM)
    flush()
    self.proto.on_exit(jid, 0, 0)
    flush()
    S.appended = {}
  end
  lu.assertEquals(3, real_retry.get_retry_count(S.session))
  local jid = 720
  self.proto.on_stdout(jid, REASONING_ONLY_STREAM)
  flush()
  local before = #S.deferred
  self.proto.on_exit(jid, 0, 0)
  flush()
  lu.assertEquals(1, #S.appended)
  lu.assertStrContains(S.appended[1].error, 'All 3 auto-retries exhausted')
  lu.assertStrContains(S.appended[1].error, 'Press r to retry manually')
  lu.assertEquals(before, #S.deferred, 'nothing more is armed')
end

function TestProtocolApiRetry:test_reasoning_only_shares_the_connection_budget()
  -- A connection failure and a reasoning-only reply draw on one counter.
  S.retry_hint = nil
  real_retry.handle_exit_error(S.session, 7)
  S.reasoning_only = true
  self.proto.on_stdout(730, REASONING_ONLY_STREAM)
  flush()
  self.proto.on_exit(730, 0, 0)
  flush()
  lu.assertEquals(2, real_retry.get_retry_count(S.session))
end

function TestProtocolApiRetry:test_reasoning_only_is_not_retried_on_cancel()
  -- Ctrl-C means the user took over the turn: never spawn a request behind
  -- their back.
  S.reasoning_only = true
  self.proto.on_stdout(740, REASONING_ONLY_STREAM)
  flush()
  self.proto.on_exit(740, 0, 2)
  flush()
  lu.assertEquals(0, #S.deferred)
  lu.assertEquals(0, real_retry.get_retry_count(S.session))
end

function TestProtocolApiRetry:test_reasoning_only_is_not_retried_on_failed_exit()
  -- A curl failure keeps its own retry path (handle_exit_error).
  S.reasoning_only = true
  real_retry.cancel_retry(S.session)
  self.proto.on_stdout(741, REASONING_ONLY_STREAM)
  flush()
  self.proto.on_exit(741, 28, 0)
  flush()
  -- the connection-failure path armed exactly one retry, with its own hint
  lu.assertEquals(1, #S.deferred)
  lu.assertStrContains(S.appended[1].error, 'Operation timeout')
  lu.assertEquals(1, real_retry.get_retry_count(S.session))
end

function TestProtocolApiRetry:test_reasoning_only_truncated_reply_still_continues()
  -- finish_reason == "length" keeps the auto-continuation path: truncation
  -- is not an empty reply.
  S.reasoning_only = true
  self.proto.on_stdout(750, {
    'data: {"choices":[{"delta":{"reasoning_content":"thinking hard"}}]}',
    '',
    'data: {"choices":[{"delta":{},"finish_reason":"length"}]}',
    '',
  })
  flush()
  self.proto.on_exit(750, 0, 0)
  flush()
  lu.assertEquals(0, #S.deferred, 'no retry: continuation owns this turn')
  lu.assertEquals(0, real_retry.get_retry_count(S.session))
end

return TestProtocolApiRetry

