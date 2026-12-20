-- test/quota_spec.lua
-- Subscription quota meters for the prompt window title (lua/chat/quota.lua).
--
-- The module is I/O-free in its read path (`label`) and asynchronous in its
-- write path (`refresh`), so the tests fake `vim.system` and the clock the same
-- way the provider specs do: no network, no sleeping.
--
-- Which endpoint to read and how to read it is the provider's own declaration
-- (`M.usage`), so `quota.lua` keeps no provider list: the injected providers
-- below reach it only through `package.loaded`.
local lu = require('luaunit')
local config = require('chat.config')
local quota = require('chat.quota')

TestQuota = {}

local real_vim_system = vim.system

-- Provider modules injected by the discovery tests, so tearDown can drop both
-- the module and any api key they needed.
local INJECTED = { 'quota_fake', 'quota_nourl', 'quota_broken' }

--- Usage payload shaped like the OpenCode Go `/v1/usage` answer.
--- @param rolling number rolling (5-hour) window used percent
--- @param weekly number weekly window used percent
--- @param monthly? number monthly window used percent (default 50)
local function payload(rolling, weekly, monthly)
  return vim.json.encode({
    usage = {
      rolling = { status = 'ok', percent = rolling, resetsAt = '2026-11-21T15:00:00.000Z' },
      weekly = { status = 'ok', percent = weekly, resetsAt = '2026-11-23T00:00:00.000Z' },
      monthly = {
        status = 'ok',
        percent = monthly or 50,
        resetsAt = '2026-12-01T00:00:00.000Z',
      },
    },
  })
end

--- Usage payload shaped like the MiniMax M Plan
--- `backend/account/token_plan/remains_percent` answer.
--- @param interval string|nil 5-hour window used percent, e.g. "8%"
--- @param weekly string|nil weekly window used percent, e.g. "19%"
--- @param opt? table { interval_status, weekly_status, extra }
local function minimax_payload(interval, weekly, opt)
  opt = opt or {}
  local general = {
    model_name = opt.model_name or 'general',
    current_interval_used_percent = interval,
    current_interval_total_percent = '100%',
    current_interval_status = opt.interval_status or 1,
    current_weekly_used_percent = weekly,
    current_weekly_total_percent = '100%',
    current_weekly_status = opt.weekly_status or 1,
  }
  local remains = { general }
  if opt.extra then
    table.insert(remains, opt.extra)
  end
  return vim.json.encode({
    model_remains = remains,
    base_resp = { status_code = opt.status_code or 0, status_msg = 'success' },
  })
end

--- Usage payload shaped like the BigModel `api/monitor/usage/quota/limit`
--- answer: one entry per allowance pool, told apart by `type`/`unit`/`number`.
--- @param interval number|nil 5-hour prompt pool used percent
--- @param weekly number|nil weekly prompt pool used percent
--- @param opt? table { level, success, code, omit_interval, omit_weekly }
local function glm_payload(interval, weekly, opt)
  opt = opt or {}
  local limits = {}
  if not opt.omit_interval then
    table.insert(limits, {
      type = 'TOKENS_LIMIT',
      unit = 3,
      number = 5,
      percentage = interval or 0,
      nextResetTime = 1778753640304,
    })
  end
  if not opt.omit_weekly then
    table.insert(limits, {
      type = 'TOKENS_LIMIT',
      unit = 6,
      number = 1,
      percentage = weekly or 0,
      nextResetTime = 1781345721976,
    })
  end
  -- The monthly MCP / tool allowance arrives in the same list.
  table.insert(limits, {
    type = 'TIME_LIMIT',
    unit = 5,
    number = 1,
    usage = 100,
    currentValue = 12,
    remaining = 88,
    percentage = 12,
    usageDetails = { { modelCode = 'search-prime', usage = 12 } },
  })
  return vim.json.encode({
    code = opt.code or 200,
    msg = opt.success == false and 'not a coding plan' or '操作成功',
    data = { limits = limits, level = opt.level or 'pro' },
    success = opt.success ~= false,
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

--- Register a fake provider module under `chat.providers.<name>`.
--- @param name string provider name
--- @param mod table module table (typically only `usage`)
--- @return string name
local function register_provider(name, mod)
  package.loaded['chat.providers.' .. name] = mod
  return name
end

function TestQuota:setUp()
  -- Drain repaints queued by the previous test before this test installs any
  -- counter of its own.
  flush_schedule()
  self.now = 1000000
  self.saved_clock = quota._clock
  self.saved_ttl = quota.TTL
  self.saved_go_key = config.config.api_key.opencode_go
  self.saved_minimax_key = config.config.api_key.minimax_m_plan
  self.saved_glm_key = config.config.api_key.bigmodel_coding_plan
  quota._clock = function()
    return self.now
  end
  config.config.api_key.opencode_go = 'go-test-key'
  config.config.api_key.minimax_m_plan = 'mm-test-key'
  config.config.api_key.bigmodel_coding_plan = 'glm-test-key'
  quota.reset()
end

function TestQuota:tearDown()
  quota._clock = self.saved_clock
  quota.TTL = self.saved_ttl
  config.config.api_key.opencode_go = self.saved_go_key
  config.config.api_key.minimax_m_plan = self.saved_minimax_key
  config.config.api_key.bigmodel_coding_plan = self.saved_glm_key
  for _, name in ipairs(INJECTED) do
    package.loaded['chat.providers.' .. name] = nil
    package.preload['chat.providers.' .. name] = nil
    config.config.api_key[name] = nil
  end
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

function TestQuota:test_supported_for_minimax_m_plan()
  lu.assertTrue(quota.supported('minimax_m_plan'))
end

function TestQuota:test_supported_for_bigmodel_coding_plan()
  lu.assertTrue(quota.supported('bigmodel_coding_plan'))
end

function TestQuota:test_unsupported_for_providers_without_usage_endpoint()
  lu.assertFalse(quota.supported('openai'))
  lu.assertFalse(quota.supported('opencode'))
  -- The pay-as-you-go MiniMax key class bills the account balance and has no
  -- allowance to report, so it stays out.
  lu.assertFalse(quota.supported('minimax'))
  -- Likewise for BigModel: the standard key bills the account balance and the
  -- monitor route answers "no coding plan" for it.
  lu.assertFalse(quota.supported('bigmodel'))
  lu.assertFalse(quota.supported(''))
  lu.assertFalse(quota.supported(nil))
end

-- provider-declared usage ----------------------------------------------------
--
-- Discovery is dynamic: a provider that declares `M.usage` is picked up without
-- anything in quota.lua knowing its name.

function TestQuota:test_supported_for_provider_declaring_usage()
  local name = register_provider('quota_fake', {
    usage = {
      url = 'https://example.com/usage',
      meters = { { key = 'rolling', label = '5h' } },
    },
  })
  lu.assertTrue(quota.supported(name))
end

function TestQuota:test_usage_without_url_is_not_supported()
  local name = register_provider('quota_nourl', { usage = { meters = {} } })
  lu.assertFalse(quota.supported(name))
end

function TestQuota:test_unknown_provider_module_is_not_supported()
  lu.assertFalse(quota.supported('quota_does_not_exist'))
end

function TestQuota:test_provider_that_raises_on_load_is_not_supported()
  -- A broken user provider must not break the title rebuild.
  package.preload['chat.providers.quota_broken'] = function()
    error('boom')
  end
  lu.assertFalse(quota.supported('quota_broken'))
end

function TestQuota:test_refresh_uses_the_url_the_provider_declares()
  local name = register_provider('quota_fake', {
    usage = {
      url = 'https://example.com/usage',
      meters = {
        { key = 'rolling', label = '5h' },
        { key = 'weekly', label = '7d' },
      },
    },
  })
  config.config.api_key[name] = 'fake-key'
  local state = self:fake_system({ code = 0, stdout = payload(30, 50) })
  lu.assertTrue(quota.refresh(name))
  lu.assertStrContains(state.cmds[1], 'example.com/usage', false)
  lu.assertStrContains(state.cmds[1], 'Bearer fake-key', false)
  lu.assertEquals(quota.label(name), '5h 30% · 7d 50%')
end

function TestQuota:test_built_in_subscription_providers_declare_usage()
  for _, name in ipairs({ 'opencode_go', 'minimax_m_plan', 'bigmodel_coding_plan' }) do
    local mod = require('chat.providers.' .. name)
    lu.assertNotNil(mod.usage, name .. ' declares a usage spec')
    lu.assertStrContains(mod.usage.url, 'https://', false)
  end
  -- The pay-as-you-go keys bill the account balance: no meter.
  lu.assertNil(require('chat.providers.minimax').usage)
  lu.assertNil(require('chat.providers.bigmodel').usage)
end

-- header declaration ---------------------------------------------------------
--
-- Bearer is the default, but an endpoint that rejects the prefix can declare
-- its own headers. BigModel's monitor route answers a `Bearer` key with 401.

function TestQuota:test_refresh_sends_bearer_by_default()
  local state = self:fake_system({ code = 0, stdout = payload(30, 50) })
  quota.refresh('opencode_go')
  lu.assertStrContains(state.cmds[1], 'Authorization: Bearer go-test-key', false)
end

function TestQuota:test_declared_headers_replace_the_bearer_default()
  local name = register_provider('quota_fake', {
    usage = {
      url = 'https://example.com/usage',
      headers = function(api_key)
        return { 'Authorization: ' .. api_key, 'X-Trace: 1' }
      end,
      meters = { { key = 'rolling', label = '5h' } },
    },
  })
  config.config.api_key[name] = 'fake-key'
  local state = self:fake_system({ code = 0, stdout = payload(30, 50) })
  lu.assertTrue(quota.refresh(name))
  lu.assertStrContains(state.cmds[1], 'Authorization: fake-key', false)
  lu.assertStrContains(state.cmds[1], 'X-Trace: 1', false)
  lu.assertNotStrContains(state.cmds[1], 'Bearer', false)
  -- The JSON content type is always sent, not something a provider repeats.
  lu.assertStrContains(state.cmds[1], 'Content-Type: application/json', false)
end

function TestQuota:test_header_declaration_that_raises_does_not_break_refresh()
  local name = register_provider('quota_fake', {
    usage = {
      url = 'https://example.com/usage',
      headers = function()
        error('unexpected')
      end,
      meters = { { key = 'rolling', label = '5h' } },
    },
  })
  config.config.api_key[name] = 'fake-key'
  local state = self:fake_system({ code = 0, stdout = payload(30, 50) })
  lu.assertTrue(quota.refresh(name))
  lu.assertEquals(state.calls, 1)
  lu.assertEquals(quota.label(name), '5h 30%')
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
    '5h 30% · 7d 50%'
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
  lu.assertEquals(out, '5h 0% · 7d 100%')
end

function TestQuota:test_format_rounds_fractional_percent()
  local spec = { meters = { { key = 'rolling', label = '5h' } } }
  lu.assertEquals(
    quota.format(spec, { usage = { rolling = { percent = 29.6 } } }),
    '5h 30%'
  )
end

-- parse readers --------------------------------------------------------------
--
-- A provider whose payload does not fit the `usage[key].percent` layout ships
-- a `parse(payload)` that returns the same { label, percent } entries.

function TestQuota:test_format_uses_the_parse_reader_when_given()
  local spec = {
    url = 'https://example.com/usage',
    parse = function(p)
      return {
        { label = '5h', percent = p.five_hour },
        { label = '7d', percent = p.seven_day },
      }
    end,
  }
  lu.assertEquals(
    quota.format(spec, { five_hour = 12, seven_day = 34 }),
    '5h 12% · 7d 34%'
  )
end

function TestQuota:test_parse_reader_that_raises_yields_no_label()
  local spec = {
    url = 'https://example.com/usage',
    parse = function()
      error('unexpected shape')
    end,
  }
  lu.assertNil(quota.format(spec, {}))
end

function TestQuota:test_parse_reader_without_meters_yields_no_label()
  local spec = {
    url = 'https://example.com/usage',
    parse = function()
      return nil
    end,
  }
  lu.assertNil(quota.format(spec, {}))
end

function TestQuota:test_usage_without_reader_yields_no_label()
  lu.assertNil(quota.format({ url = 'https://example.com/usage' }, { usage = {} }))
end

function TestQuota:test_format_skips_meters_without_label_or_percent()
  local spec = {
    url = 'https://example.com/usage',
    parse = function()
      return {
        { label = '5h', percent = 30 },
        { percent = 50 }, -- no label
        { label = '7d', percent = 'n/a' }, -- unreadable percent
        'garbage',
      }
    end,
  }
  lu.assertEquals(quota.format(spec, {}), '5h 30%')
end

-- MiniMax parsing ------------------------------------------------------------
--
-- The MiniMax reader is declared by the provider module itself, so these cases
-- drive the public `refresh()` path and assert on the resulting pill label.

function TestQuota:test_minimax_reads_both_windows_from_percent_strings()
  -- MiniMax sends "8%" / "19%" as strings, not numbers: the percent sign has
  -- to be stripped before the label can be built.
  self:fake_system({ code = 0, stdout = minimax_payload('8%', '19%') })
  lu.assertTrue(quota.refresh('minimax_m_plan'))
  lu.assertEquals(quota.label('minimax_m_plan'), '5h 8% · 7d 19%')
end

function TestQuota:test_minimax_request_uses_the_token_plan_endpoint()
  local state = self:fake_system({ code = 0, stdout = minimax_payload('8%', '19%') })
  quota.refresh('minimax_m_plan')
  lu.assertStrContains(
    state.cmds[1],
    'api.minimax.cn/backend/account/token_plan/remains_percent',
    false
  )
  lu.assertStrContains(state.cmds[1], 'Bearer mm-test-key', false)
end

function TestQuota:test_minimax_prefers_the_general_quota_pool()
  local state = self:fake_system({ code = 0, stdout = minimax_payload('8%', '19%', {
    extra = {
      model_name = 'video',
      current_interval_used_percent = '90%',
      current_interval_status = 1,
      current_weekly_used_percent = '95%',
      current_weekly_status = 1,
    },
  }) })
  quota.refresh('minimax_m_plan')
  lu.assertEquals(state.calls, 1)
  -- `general` is the text pool this plugin spends; the video pool in the same
  -- list must not hijack the pill.
  lu.assertEquals(quota.label('minimax_m_plan'), '5h 8% · 7d 19%')
end

function TestQuota:test_minimax_falls_back_to_the_first_pool()
  self:fake_system({ code = 0, stdout = minimax_payload('4%', '11%', {
    model_name = 'text',
  }) })
  quota.refresh('minimax_m_plan')
  lu.assertEquals(quota.label('minimax_m_plan'), '5h 4% · 7d 11%')
end

function TestQuota:test_minimax_skips_the_window_that_does_not_apply()
  -- status 3 means "no such window" (a Scale plan has weekly only), which has
  -- to be dropped from the pill instead of being read as 0%.
  self:fake_system({ code = 0, stdout = minimax_payload('8%', '19%', {
    interval_status = 3,
  }) })
  quota.refresh('minimax_m_plan')
  lu.assertEquals(quota.label('minimax_m_plan'), '7d 19%')
end

function TestQuota:test_minimax_nil_when_both_windows_do_not_apply()
  self:fake_system({ code = 0, stdout = minimax_payload('8%', '19%', {
    interval_status = 3,
    weekly_status = 3,
  }) })
  quota.refresh('minimax_m_plan')
  lu.assertNil(quota.label('minimax_m_plan'))
end

function TestQuota:test_minimax_business_error_yields_no_pill()
  -- 1016 invalid key / 1003 key without permission come back as HTTP 200 with
  -- a non-zero status_code, so the body has to be checked, not just curl exit.
  self:fake_system({ code = 0, stdout = minimax_payload('8%', '19%', {
    status_code = 1016,
  }) })
  quota.refresh('minimax_m_plan')
  lu.assertNil(quota.label('minimax_m_plan'))
end

function TestQuota:test_minimax_tolerates_unreadable_percent_strings()
  self:fake_system({ code = 0, stdout = minimax_payload('n/a', '19%') })
  quota.refresh('minimax_m_plan')
  lu.assertEquals(quota.label('minimax_m_plan'), '7d 19%')
end

function TestQuota:test_minimax_tolerates_empty_pool_list()
  self:fake_system({
    code = 0,
    stdout = vim.json.encode({ model_remains = {}, base_resp = { status_code = 0 } }),
  })
  quota.refresh('minimax_m_plan')
  lu.assertNil(quota.label('minimax_m_plan'))
end

function TestQuota:test_minimax_is_noop_without_api_key()
  config.config.api_key.minimax_m_plan = nil
  local state = self:fake_system({ code = 0, stdout = minimax_payload('8%', '19%') })
  lu.assertFalse(quota.refresh('minimax_m_plan'))
  lu.assertEquals(state.calls, 0)
  lu.assertNil(quota.label('minimax_m_plan'))
end

function TestQuota:test_minimax_and_go_cache_independently()
  self:fake_system({ code = 0, stdout = minimax_payload('8%', '19%') })
  quota.refresh('minimax_m_plan')
  lu.assertEquals(quota.label('minimax_m_plan'), '5h 8% · 7d 19%')
  lu.assertNil(quota.label('opencode_go'), 'one provider does not fill the other')
end

-- BigModel Coding Plan parsing -----------------------------------------------
--
-- The GLM monitor route answers one entry per allowance pool and tells the
-- windows apart by `type` + `unit` + `number`, so nothing may be read by
-- array index.

function TestQuota:test_glm_reads_both_windows_by_type_unit_and_number()
  self:fake_system({ code = 0, stdout = glm_payload(22, 41) })
  lu.assertTrue(quota.refresh('bigmodel_coding_plan'))
  lu.assertEquals(quota.label('bigmodel_coding_plan'), '5h 22% · 7d 41%')
end

function TestQuota:test_glm_request_uses_the_monitor_endpoint_and_raw_key()
  -- The monitor route is not the chat endpoint: it authenticates with the raw
  -- api key and answers a `Bearer` prefix with 401.
  local state = self:fake_system({ code = 0, stdout = glm_payload(22, 41) })
  quota.refresh('bigmodel_coding_plan')
  lu.assertStrContains(
    state.cmds[1],
    'open.bigmodel.cn/api/monitor/usage/quota/limit',
    false
  )
  lu.assertStrContains(state.cmds[1], 'Authorization: glm-test-key', false)
  lu.assertNotStrContains(state.cmds[1], 'Bearer', false)
end

function TestQuota:test_glm_ignores_the_mcp_tool_allowance()
  -- `TIME_LIMIT` is the monthly MCP / tool pool, not a token window: it must
  -- not show up in the pill even though it sits in the same `limits` list.
  self:fake_system({ code = 0, stdout = glm_payload(22, 41) })
  quota.refresh('bigmodel_coding_plan')
  lu.assertNotStrContains(quota.label('bigmodel_coding_plan'), '12', false)
end

function TestQuota:test_glm_drops_the_window_missing_from_the_list()
  -- Some accounts get no weekly pool. The missing window has to disappear
  -- instead of being filled in from the neighbouring entry.
  self:fake_system({ code = 0, stdout = glm_payload(22, nil, { omit_weekly = true }) })
  quota.refresh('bigmodel_coding_plan')
  lu.assertEquals(quota.label('bigmodel_coding_plan'), '5h 22%')
end

function TestQuota:test_glm_nil_when_no_token_window_is_listed()
  self:fake_system({
    code = 0,
    stdout = glm_payload(22, 41, { omit_interval = true, omit_weekly = true }),
  })
  quota.refresh('bigmodel_coding_plan')
  lu.assertNil(quota.label('bigmodel_coding_plan'))
end

function TestQuota:test_glm_business_error_yields_no_pill()
  -- "Not a coding plan" answers HTTP 200 with `success = false`, so the body
  -- has to be checked and not just the curl exit code.
  self:fake_system({ code = 0, stdout = glm_payload(22, 41, { success = false, code = 401 }) })
  quota.refresh('bigmodel_coding_plan')
  lu.assertNil(quota.label('bigmodel_coding_plan'))
end

function TestQuota:test_glm_tolerates_payload_without_limits()
  self:fake_system({ code = 0, stdout = vim.json.encode({ code = 200, success = true }) })
  quota.refresh('bigmodel_coding_plan')
  lu.assertNil(quota.label('bigmodel_coding_plan'))
end

function TestQuota:test_glm_is_noop_without_api_key()
  config.config.api_key.bigmodel_coding_plan = nil
  local state = self:fake_system({ code = 0, stdout = glm_payload(22, 41) })
  lu.assertFalse(quota.refresh('bigmodel_coding_plan'))
  lu.assertEquals(state.calls, 0)
  lu.assertNil(quota.label('bigmodel_coding_plan'))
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
  local state = self:fake_system({ code = 0, stdout = payload(30, 50, 62) })
  lu.assertTrue(quota.refresh('opencode_go'))
  lu.assertEquals(state.calls, 1)
  lu.assertEquals(quota.label('opencode_go'), '5h 30% · 7d 50% · 1m 62%')
  -- The request carries the Go key and the Go usage endpoint.
  lu.assertStrContains(state.cmds[1], 'opencode.ai/inference/go/v1/usage', false)
  lu.assertStrContains(state.cmds[1], 'Bearer go-test-key', false)
end

function TestQuota:test_go_shows_the_monthly_window()
  -- The plan reports three windows and all three belong in the pill: the two
  -- short slices sit inside the monthly ceiling (5h is 20% and the weekly one
  -- 50% of it), so the ceiling is what a long stretch of work eventually hits.
  self:fake_system({ code = 0, stdout = payload(30, 50, 62) })
  quota.refresh('opencode_go')
  lu.assertEquals(quota.label('opencode_go'), '5h 30% · 7d 50% · 1m 62%')
end

function TestQuota:test_go_drops_the_monthly_window_when_absent()
  -- A limit missing from the answer drops out of the pill instead of being
  -- filled in from a neighbour.
  local without_monthly = vim.json.encode({
    usage = {
      rolling = { status = 'ok', percent = 30 },
      weekly = { status = 'ok', percent = 50 },
    },
  })
  self:fake_system({ code = 0, stdout = without_monthly })
  quota.refresh('opencode_go')
  lu.assertEquals(quota.label('opencode_go'), '5h 30% · 7d 50%')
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
  lu.assertEquals(quota.label('opencode_go'), '5h 30% · 7d 50% · 1m 50%')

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
  lu.assertEquals(quota.label('opencode_go'), '5h 10% · 7d 20% · 1m 50%')
  -- The guard is released, so a later refresh is possible again.
  lu.assertTrue(quota.refresh('opencode_go', true))
end

function TestQuota:test_refresh_keeps_previous_label_on_failure()
  local state = self:fake_system({ code = 0, stdout = payload(30, 50) })
  quota.refresh('opencode_go')
  lu.assertEquals(quota.label('opencode_go'), '5h 30% · 7d 50% · 1m 50%')

  -- A single transport hiccup must not make the pill flicker away.
  state = self:fake_system({ code = 7, stdout = '' })
  quota.refresh('opencode_go', true)
  lu.assertEquals(state.calls, 1)
  lu.assertEquals(quota.label('opencode_go'), '5h 30% · 7d 50% · 1m 50%')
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

