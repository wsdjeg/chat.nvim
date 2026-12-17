-- test/quota_spec.lua
-- Subscription quota meters for the prompt window title (lua/chat/quota.lua).
--
-- The module is I/O-free in its read path (`label`) and asynchronous in its
-- write path (`refresh`), so the tests fake `vim.system` and the clock the same
-- way the provider specs do: no network, no sleeping.
local lu = require('luaunit')
local config = require('chat.config')
local quota = require('chat.quota')

TestQuota = {}

local real_vim_system = vim.system

--- Usage payload shaped like the OpenCode Go `/v1/usage` answer.
local function payload(rolling, weekly)
  return vim.json.encode({
    usage = {
      rolling = { status = 'ok', percent = rolling, resetsAt = '2026-11-21T15:00:00.000Z' },
      weekly = { status = 'ok', percent = weekly, resetsAt = '2026-11-23T00:00:00.000Z' },
      monthly = { status = 'ok', percent = 50, resetsAt = '2026-12-01T00:00:00.000Z' },
    },
  })
end

--- Let every queued `vim.schedule` callback run.
---
--- A successful fetch schedules a repaint, so callbacks pile up from one test
--- to the next. They resolve `chat.windows.redraw_title` when they finally
--- run, so a leftover from an earlier test would be counted by a later test's
--- stub. Draining in setUp keeps the count exact.
local function flush_schedule()
  vim.wait(50, function()
    return false
  end)
end

function TestQuota:setUp()
  -- Drain repaints queued by the previous test before this test installs any
  -- counter of its own.
  flush_schedule()
  self.now = 1000000
  self.saved_clock = quota._clock
  self.saved_ttl = quota.TTL
  self.saved_key = config.config.api_key.opencode_go
  quota._clock = function()
    return self.now
  end
  config.config.api_key.opencode_go = 'go-test-key'
  quota.reset()
end

function TestQuota:tearDown()
  quota._clock = self.saved_clock
  quota.TTL = self.saved_ttl
  config.config.api_key.opencode_go = self.saved_key
  vim.system = real_vim_system
  quota.reset()
end

--- Install a fake vim.system that answers immediately and records the calls.
--- @return table state { calls = number, cmds = string[] }
function TestQuota:fake_system(out)
  local state = { calls = 0, cmds = {} }
  vim.system = function(cmd, _, cb)
    state.calls = state.calls + 1
    table.insert(state.cmds, table.concat(cmd, ' '))
    if cb then
      cb(out)
      return {}
    end
    local handle = {}
    function handle:wait()
      return out
    end
    return handle
  end
  return state
end

--- Install a fake vim.system that holds the callback for a later answer.
--- @return table state { calls = number, respond = function }
function TestQuota:pending_system()
  local state = { calls = 0, cmds = {} }
  vim.system = function(cmd, _, cb)
    state.calls = state.calls + 1
    table.insert(state.cmds, table.concat(cmd, ' '))
    state.cb = cb
    return {}
  end
  function state:respond(out)
    self.cb(out)
  end
  return state
end

-- supported ------------------------------------------------------------------

function TestQuota:test_supported_for_opencode_go()
  lu.assertTrue(quota.supported('opencode_go'))
end

function TestQuota:test_unsupported_for_providers_without_usage_endpoint()
  lu.assertFalse(quota.supported('openai'))
  lu.assertFalse(quota.supported('opencode'))
  lu.assertFalse(quota.supported(''))
  lu.assertFalse(quota.supported(nil))
end

-- format ---------------------------------------------------------------------

local SPEC = {
  meters = {
    { key = 'rolling', label = '5h' },
    { key = 'weekly', label = '7d' },
  },
}

function TestQuota:test_format_reads_the_two_short_windows()
  lu.assertEquals(
    quota.format(SPEC, vim.json.decode(payload(30, 50))),
    '5h 30% | 7d 50%'
  )
end

function TestQuota:test_format_skips_missing_meter()
  local only_rolling = vim.json.decode('{"usage":{"rolling":{"percent":7}}}')
  lu.assertEquals(quota.format(SPEC, only_rolling), '5h 7%')
end

function TestQuota:test_format_returns_nil_when_nothing_readable()
  lu.assertNil(quota.format(SPEC, {}))
  lu.assertNil(quota.format(SPEC, { usage = {} }))
  lu.assertNil(quota.format(SPEC, { usage = { rolling = { status = 'ok' } } }))
  lu.assertNil(quota.format(SPEC, 'not a table'))
  lu.assertNil(quota.format(SPEC, nil))
end

function TestQuota:test_format_clamps_percent()
  local out = quota.format(SPEC, { usage = {
    rolling = { percent = -5 },
    weekly = { percent = 130 },
  } })
  lu.assertEquals(out, '5h 0% | 7d 100%')
end

function TestQuota:test_format_rounds_fractional_percent()
  local spec = { meters = { { key = 'rolling', label = '5h' } } }
  lu.assertEquals(
    quota.format(spec, { usage = { rolling = { percent = 29.6 } } }),
    '5h 30%'
  )
end

-- label / refresh ------------------------------------------------------------

function TestQuota:test_label_nil_before_first_fetch()
  lu.assertNil(quota.label('opencode_go'))
end

function TestQuota:test_label_nil_for_unsupported_provider()
  lu.assertNil(quota.label('openai'))
  lu.assertNil(quota.label(nil))
end

function TestQuota:test_refresh_fetches_and_stores_label()
  local state = self:fake_system({ code = 0, stdout = payload(30, 50) })
  lu.assertTrue(quota.refresh('opencode_go'))
  lu.assertEquals(state.calls, 1)
  lu.assertEquals(quota.label('opencode_go'), '5h 30% | 7d 50%')
  -- The request carries the Go key and the Go usage endpoint.
  lu.assertStrContains(state.cmds[1], 'opencode.ai/inference/go/v1/usage', false)
  lu.assertStrContains(state.cmds[1], 'Bearer go-test-key', false)
end

function TestQuota:test_refresh_is_noop_for_unsupported_provider()
  local state = self:fake_system({ code = 0, stdout = payload(1, 1) })
  lu.assertFalse(quota.refresh('openai'))
  lu.assertFalse(quota.refresh(nil))
  lu.assertEquals(state.calls, 0, 'no request for a provider without a usage endpoint')
end

function TestQuota:test_refresh_is_noop_without_api_key()
  config.config.api_key.opencode_go = nil
  local state = self:fake_system({ code = 0, stdout = payload(1, 1) })
  lu.assertFalse(quota.refresh('opencode_go'))
  lu.assertEquals(state.calls, 0)
  lu.assertNil(quota.label('opencode_go'))
end

function TestQuota:test_refresh_respects_ttl()
  quota.TTL = 60000
  local state = self:fake_system({ code = 0, stdout = payload(30, 50) })
  lu.assertTrue(quota.refresh('opencode_go'))
  lu.assertEquals(state.calls, 1)

  -- Inside the TTL window nothing is fetched again: a title rebuild (which
  -- happens on every provider/model/cwd change) must not spawn a curl.
  self.now = self.now + 30000
  lu.assertFalse(quota.refresh('opencode_go'))
  lu.assertEquals(state.calls, 1)
  lu.assertEquals(quota.label('opencode_go'), '5h 30% | 7d 50%')

  -- Once the snapshot is older than the TTL, it is refetched.
  self.now = self.now + 30001
  lu.assertTrue(quota.refresh('opencode_go'))
  lu.assertEquals(state.calls, 2)
end

function TestQuota:test_refresh_force_ignores_ttl()
  -- A finished request has just spent quota, so its numbers must be re-read
  -- even inside the TTL window.
  quota.TTL = 60000
  local state = self:fake_system({ code = 0, stdout = payload(30, 50) })
  quota.refresh('opencode_go')
  lu.assertEquals(state.calls, 1)

  lu.assertTrue(quota.refresh('opencode_go', true))
  lu.assertEquals(state.calls, 2)
end

function TestQuota:test_refresh_guards_against_concurrent_fetch()
  local state = self:pending_system()
  lu.assertTrue(quota.refresh('opencode_go'))
  lu.assertEquals(state.calls, 1)

  -- A second call while the first is in flight must not spawn another curl,
  -- even with force: the guard is about concurrency, not staleness.
  lu.assertFalse(quota.refresh('opencode_go'))
  lu.assertFalse(quota.refresh('opencode_go', true))
  lu.assertEquals(state.calls, 1)

  state:respond({ code = 0, stdout = payload(10, 20) })
  lu.assertEquals(quota.label('opencode_go'), '5h 10% | 7d 20%')
  -- The guard is released, so a later refresh is possible again.
  lu.assertTrue(quota.refresh('opencode_go', true))
end

function TestQuota:test_refresh_keeps_previous_label_on_failure()
  local state = self:fake_system({ code = 0, stdout = payload(30, 50) })
  quota.refresh('opencode_go')
  lu.assertEquals(quota.label('opencode_go'), '5h 30% | 7d 50%')

  -- A single transport hiccup must not make the pill flicker away.
  state = self:fake_system({ code = 7, stdout = '' })
  quota.refresh('opencode_go', true)
  lu.assertEquals(state.calls, 1)
  lu.assertEquals(quota.label('opencode_go'), '5h 30% | 7d 50%')
end

function TestQuota:test_refresh_tolerates_invalid_json()
  local state = self:fake_system({ code = 0, stdout = 'not json{{{' })
  quota.refresh('opencode_go')
  lu.assertEquals(state.calls, 1)
  lu.assertNil(quota.label('opencode_go'), 'garbage payload -> no pill')
end

function TestQuota:test_refresh_tolerates_payload_without_meters()
  local state = self:fake_system({ code = 0, stdout = '{"usage":{}}' })
  quota.refresh('opencode_go')
  lu.assertEquals(state.calls, 1)
  lu.assertNil(quota.label('opencode_go'))
end

function TestQuota:test_failed_fetch_is_still_stamped()
  -- Without stamping the attempt, a broken endpoint would be re-fetched on
  -- every single title rebuild.
  quota.TTL = 60000
  local state = self:fake_system({ code = 7, stdout = '' })
  quota.refresh('opencode_go')
  lu.assertEquals(state.calls, 1)
  lu.assertFalse(quota.refresh('opencode_go'))
  lu.assertEquals(state.calls, 1, 'failure is cached for the TTL')
end

--- Run `body` with chat.windows.redraw_title stubbed and return the call count.
--- @param body function
--- @return integer redraws
function TestQuota:count_repaints(body)
  local windows = require('chat.windows')
  local saved = windows.redraw_title
  local redraws = 0
  windows.redraw_title = function()
    redraws = redraws + 1
  end
  local ok, err = pcall(function()
    body()
    flush_schedule()
  end)
  windows.redraw_title = saved
  if not ok then
    error(err)
  end
  return redraws
end

function TestQuota:test_refresh_repaints_title_on_success()
  -- The fetch callback must ask for a repaint, otherwise the fresh numbers
  -- would only appear on the next unrelated redraw.
  local redraws = self:count_repaints(function()
    self:fake_system({ code = 0, stdout = payload(30, 50) })
    quota.refresh('opencode_go')
  end)
  lu.assertEquals(redraws, 1, 'fresh numbers trigger one repaint')
end

function TestQuota:test_refresh_does_not_repaint_on_failure()
  local redraws = self:count_repaints(function()
    self:fake_system({ code = 7, stdout = '' })
    quota.refresh('opencode_go')
  end)
  lu.assertEquals(redraws, 0, 'nothing visible changed, no repaint')
end

function TestQuota:test_reset_clears_cache()
  self:fake_system({ code = 0, stdout = payload(30, 50) })
  quota.refresh('opencode_go')
  lu.assertNotNil(quota.label('opencode_go'))

  quota.reset()
  lu.assertNil(quota.label('opencode_go'))
end

return TestQuota

