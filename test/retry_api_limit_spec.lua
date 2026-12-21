-- Coverage for the API rate-limit auto-retry path of chat.sessions.retry:
-- claim_api_retry / has_api_retry / consume_api_retry / clear_api_retry and
-- the per-attempt backoff.
--
-- The curl-exit-code path (schedule_retry / handle_exit_error) is covered by
-- test/retry_spec.lua and test/sessions/progress_retry_failover_extra_spec.lua.
local lu = require('luaunit')
local retry = require('chat.sessions.retry')
local config = require('chat.config')
local windows = require('chat.windows')
local spinners = require('chat.spinners')
local tokens = require('chat.tokens')

TestRetryApiLimit = {}

-- The error reported by providers when requests are too frequent. Kept
-- verbatim so the classification stays pinned to a real payload.
local RATE_ERROR_CODE = 'AccountRateLimitExceeded'
local RATE_ERROR_MSG = 'Requests are too frequent. Please reduce your '
  .. 'request frequency, wait a short moment, and retry your request.'

function TestRetryApiLimit:setUp()
  self._orig = {}
  self.sid = 'api-retry-' .. tostring(math.random(100000, 999999))

  self.retry_config_orig = config.config.retry
  config.config.retry = { max_retries = 3, retry_delay = 2000 }

  self.defer_orig = vim.defer_fn
  self.deferred = {}
  vim.defer_fn = function(fn, delay)
    table.insert(self.deferred, { fn = fn, delay = delay })
    return { stop = function() end }
  end

  -- Instance-scoped save list: tearDown restores exactly what setUp broke.
  local function save(module, name)
    table.insert(self._orig, {
      module = module,
      name = name,
      fn = module[name],
    })
  end

  save(windows, 'current_session')
  windows.current_session = function()
    return self.sid
  end
  save(spinners, 'start')
  self.spinner_starts = 0
  spinners.start = function()
    self.spinner_starts = self.spinner_starts + 1
  end

  retry.cancel_retry(self.sid)
end

function TestRetryApiLimit:tearDown()
  for _, entry in ipairs(self._orig or {}) do
    entry.module[entry.name] = entry.fn
  end
  vim.defer_fn = self.defer_orig
  config.config.retry = self.retry_config_orig
  retry.cancel_retry(self.sid)
end

-- ─── claim_api_retry ───────────────────────────────────────────

function TestRetryApiLimit:test_rate_limit_is_claimed_with_hint()
  local hint = retry.claim_api_retry(
    201,
    self.sid,
    RATE_ERROR_CODE,
    RATE_ERROR_MSG,
    false
  )
  lu.assertNotNil(hint)
  lu.assertStrContains(hint, 'Auto-retry 1/3')
  -- doubling from retry_delay: 2000ms -> "in 2s."
  lu.assertStrContains(hint, 'in 2s.')
  lu.assertEquals(1, retry.get_retry_count(self.sid))
  lu.assertTrue(retry.has_api_retry(201))
end

function TestRetryApiLimit:test_numeric_429_is_claimed()
  local hint = retry.claim_api_retry(202, self.sid, 429, 'slow down', false)
  lu.assertNotNil(hint)
  lu.assertTrue(retry.has_api_retry(202))
end

function TestRetryApiLimit:test_quota_error_is_not_claimed()
  -- Quota exhaustion does not clear on its own: the api key rotation or the
  -- plain error message owns it, never a timed retry.
  local hint = retry.claim_api_retry(
    203,
    self.sid,
    'AccountQuotaExceeded',
    'You have exceeded the 5-hour usage quota',
    false
  )
  lu.assertNil(hint)
  lu.assertFalse(retry.has_api_retry(203))
  lu.assertEquals(0, retry.get_retry_count(self.sid))
end

function TestRetryApiLimit:test_server_error_is_not_claimed()
  local hint = retry.claim_api_retry(204, self.sid, 500, 'internal error', false)
  lu.assertNil(hint)
  lu.assertFalse(retry.has_api_retry(204))
end

function TestRetryApiLimit:test_non_key_error_is_not_claimed()
  local hint =
    retry.claim_api_retry(205, self.sid, 400, 'invalid request', false)
  lu.assertNil(hint)
  lu.assertEquals(0, retry.get_retry_count(self.sid))
end

function TestRetryApiLimit:test_streamed_output_blocks_the_claim()
  -- Re-sending the same messages after output was shown duplicates the reply
  local hint = retry.claim_api_retry(
    206,
    self.sid,
    RATE_ERROR_CODE,
    RATE_ERROR_MSG,
    true
  )
  lu.assertNil(hint)
  lu.assertFalse(retry.has_api_retry(206))
  lu.assertEquals(0, retry.get_retry_count(self.sid))
end

function TestRetryApiLimit:test_nil_session_is_not_claimed()
  local hint = retry.claim_api_retry(
    207,
    nil,
    RATE_ERROR_CODE,
    RATE_ERROR_MSG,
    false
  )
  lu.assertNil(hint)
  lu.assertFalse(retry.has_api_retry(207))
end

function TestRetryApiLimit:test_duplicate_claim_replays_hint_without_advancing()
  -- The same job can report its error twice (stream chunk + buffered body)
  local first = retry.claim_api_retry(208, self.sid, 429, 'rate limit', false)
  local second = retry.claim_api_retry(208, self.sid, 429, 'rate limit', false)
  lu.assertEquals(first, second)
  lu.assertEquals(1, retry.get_retry_count(self.sid))
end

function TestRetryApiLimit:test_budget_exhaustion_reports_exhausted()
  for i = 1, 3 do
    lu.assertNotNil(
      retry.claim_api_retry(300 + i, self.sid, 429, 'rate limit', false)
    )
  end
  local hint = retry.claim_api_retry(310, self.sid, 429, 'rate limit', false)
  lu.assertNotNil(hint)
  lu.assertStrContains(hint, 'All 3 auto-retries exhausted')
  lu.assertStrContains(hint, 'Press r to retry manually')
  -- Counter resets the way schedule_retry() resets it, and the exhausted
  -- claim is inert so consuming it cannot arm anything.
  lu.assertEquals(0, retry.get_retry_count(self.sid))
  lu.assertFalse(retry.consume_api_retry(310, self.sid))
  lu.assertFalse(retry.has_api_retry(310))
  lu.assertEquals(0, #self.deferred)
end

-- ─── backoff ───────────────────────────────────────────────────

function TestRetryApiLimit:test_backoff_doubles_per_attempt()
  config.config.retry = { max_retries = 5, retry_delay = 1000 }
  local expected = { 1000, 2000, 4000, 8000, 16000 }
  for i = 1, 5 do
    local hint =
      retry.claim_api_retry(400 + i, self.sid, 429, 'rate limit', false)
    lu.assertNotNil(hint)
    lu.assertStrContains(hint, 'Auto-retry ' .. i .. '/5')
    retry.consume_api_retry(400 + i, self.sid)
    lu.assertEquals(expected[i], self.deferred[i].delay)
  end
end

function TestRetryApiLimit:test_backoff_is_capped_at_one_minute()
  config.config.retry = { max_retries = 12, retry_delay = 2000 }
  for i = 1, 12 do
    retry.claim_api_retry(500 + i, self.sid, 429, 'rate limit', false)
    retry.consume_api_retry(500 + i, self.sid)
  end
  lu.assertEquals(60000, self.deferred[12].delay)
  lu.assertTrue(self.deferred[6].delay <= 60000)
end

-- ─── consume_api_retry ─────────────────────────────────────────

function TestRetryApiLimit:test_consume_arms_timer_and_clears_claim()
  retry.claim_api_retry(210, self.sid, 429, 'rate limit', false)
  lu.assertTrue(retry.consume_api_retry(210, self.sid))
  lu.assertEquals(1, #self.deferred)
  lu.assertEquals(2000, self.deferred[1].delay)
  lu.assertEquals(1, self.spinner_starts)
  lu.assertFalse(retry.has_api_retry(210), 'claim consumed')
  -- a second consume of the same job is a no-op
  lu.assertFalse(retry.consume_api_retry(210, self.sid))
  lu.assertEquals(1, #self.deferred)
end

function TestRetryApiLimit:test_consume_without_claim_is_ignored()
  lu.assertFalse(retry.consume_api_retry(211, self.sid))
  lu.assertEquals(0, #self.deferred)
end

function TestRetryApiLimit:test_consume_wrong_session_is_ignored()
  retry.claim_api_retry(212, self.sid, 429, 'rate limit', false)
  lu.assertFalse(retry.consume_api_retry(212, 'another-session'))
  lu.assertEquals(0, #self.deferred)
  -- the claim is dropped either way: the right exit handler is gone
  lu.assertFalse(retry.has_api_retry(212))
end

function TestRetryApiLimit:test_consume_after_budget_reset_is_ignored()
  -- Manual retry / nudge reset the budget while the failed job was dying:
  -- that request owns the turn, never race a second one into it
  retry.claim_api_retry(213, self.sid, 429, 'rate limit', false)
  retry.reset_retry_count(self.sid)
  lu.assertFalse(retry.consume_api_retry(213, self.sid))
  lu.assertEquals(0, #self.deferred)
end

function TestRetryApiLimit:test_consume_other_session_no_spinner()
  windows.current_session = function()
    return 'other-session'
  end
  retry.claim_api_retry(214, self.sid, 429, 'rate limit', false)
  lu.assertTrue(retry.consume_api_retry(214, self.sid))
  lu.assertEquals(1, #self.deferred)
  lu.assertEquals(0, self.spinner_starts)
end

-- ─── clear / cancel ────────────────────────────────────────────

function TestRetryApiLimit:test_clear_api_retry_drops_the_claim()
  retry.claim_api_retry(215, self.sid, 429, 'rate limit', false)
  lu.assertTrue(retry.has_api_retry(215))
  retry.clear_api_retry(215)
  lu.assertFalse(retry.has_api_retry(215))
  lu.assertFalse(retry.consume_api_retry(215, self.sid))
  lu.assertEquals(0, #self.deferred)
end

function TestRetryApiLimit:test_cancel_retry_drops_pending_claims()
  retry.claim_api_retry(216, self.sid, 429, 'rate limit', false)
  retry.cancel_retry(self.sid)
  lu.assertFalse(retry.has_api_retry(216))
  lu.assertEquals(0, retry.get_retry_count(self.sid))
end

function TestRetryApiLimit:test_cancel_retry_only_touches_own_session()
  retry.claim_api_retry(217, 'other-session', 429, 'rate limit', false)
  retry.cancel_retry(self.sid)
  lu.assertTrue(retry.has_api_retry(217), 'the other session keeps its claim')
  retry.cancel_retry('other-session')
end

-- ─── the real error payload ────────────────────────────────────

function TestRetryApiLimit:test_reported_account_rate_limit_is_a_rate_limit()
  -- Regression: the error this path was written for must classify as a
  -- free rate limit, not as quota or server trouble.
  lu.assertEquals(
    'rate_limit',
    tokens.classify_error(RATE_ERROR_CODE, RATE_ERROR_MSG)
  )
end

return TestRetryApiLimit

