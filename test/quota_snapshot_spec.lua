-- test/quota_snapshot_spec.lua
-- The read-only view of the quota cache (lua/chat/quota.lua) and the
-- GET /quota route that serves it (lua/chat/http/routes.lua).
--
-- The cache stores normalised meters, not the rendered label, so the title
-- pill and the HTTP snapshot are derived from the same single source: these
-- tests pin the structured shape and the three states a client has to tell
-- apart (never fetched / fetched / failed with a stale value).
local lu = require('luaunit')
local config = require('chat.config')
local quota = require('chat.quota')
local routes = require('chat.http.routes')

TestQuotaSnapshot = {}

local real_vim_system = vim.system

--- Usage payload shaped like the OpenCode Go `/v1/usage` answer.
local function payload(rolling, weekly)
  return vim.json.encode({
    usage = {
      rolling = { status = 'ok', percent = rolling },
      weekly = { status = 'ok', percent = weekly },
    },
  })
end

--- Balance payload shaped like the DeepSeek `/user/balance` answer.
--- @param total string|nil total balance, e.g. "110.00"
--- @param opt? table { currency, granted, topped_up, is_available }
local function balance_payload(total, opt)
  opt = opt or {}
  local info = {
    currency = opt.currency or 'CNY',
    total_balance = total or '110.00',
  }
  if opt.granted ~= false then
    info.granted_balance = opt.granted or '10.00'
  end
  if opt.topped_up ~= false then
    info.topped_up_balance = opt.topped_up or '100.00'
  end
  return vim.json.encode({
    is_available = opt.is_available ~= false,
    balance_infos = { info },
  })
end

--- A fake uv client recording everything written to it.
local function make_client()
  return {
    written = {},
    closed = false,
    is_closing = function()
      return false
    end,
    write = function(self, data, cb)
      self.written[#self.written + 1] = data
      if cb then
        cb()
      end
      return true
    end,
    close = function(self)
      self.closed = true
    end,
  }
end

--- Dispatch a request and return (status, decoded body).
local function req(method, path)
  local c = make_client()
  routes.handle_request(c, method, path, { ['x-api-key'] = 'quota-test-key' }, '', 0)
  if #c.written == 0 then
    return nil, nil
  end
  local head, body_text = c.written[1]:match('^(.-)\r\n\r\n(.*)$')
  local status = tonumber(head:match('^HTTP/1%.1 (%d+)'))
  local ok, decoded = pcall(vim.json.decode, body_text or '')
  return status, ok and decoded or body_text
end

--- Register a fake provider module under `chat.providers.<name>`.
local function register_provider(name, mod)
  package.loaded['chat.providers.' .. name] = mod
  return name
end

function TestQuotaSnapshot:setUp()
  self.now = 500000
  self.saved_clock = quota._clock
  self.saved_ttl = quota.TTL
  self.saved_go_key = config.config.api_key.opencode_go
  self.saved_minimax_key = config.config.api_key.minimax_m_plan
  self.saved_glm_key = config.config.api_key.bigmodel_coding_plan
  self.saved_http = config.config.http
  quota._clock = function()
    return self.now
  end
  config.config.api_key.opencode_go = 'go-test-key'
  config.config.api_key.minimax_m_plan = 'mm-test-key'
  config.config.api_key.bigmodel_coding_plan = 'glm-test-key'
  config.config.http = vim.tbl_extend('force', {}, self.saved_http or {}, {
    api_key = 'quota-test-key',
  })
  quota.reset()
end

function TestQuotaSnapshot:tearDown()
  quota._clock = self.saved_clock
  quota.TTL = self.saved_ttl
  config.config.api_key.opencode_go = self.saved_go_key
  config.config.api_key.minimax_m_plan = self.saved_minimax_key
  config.config.api_key.bigmodel_coding_plan = self.saved_glm_key
  config.config.http = self.saved_http
  for _, name in ipairs({ 'quota_fake', 'quota_pending', 'quota_balance', 'quota_both' }) do
    package.loaded['chat.providers.' .. name] = nil
    config.config.api_key[name] = nil
  end
  vim.system = real_vim_system
  quota.reset()
end

--- Install a fake vim.system that answers immediately.
function TestQuotaSnapshot:fake_system(out)
  local state = { calls = 0 }
  vim.system = function(_, _, cb)
    state.calls = state.calls + 1
    if cb then
      cb(out)
      return {}
    end
    return {
      wait = function()
        return out
      end,
    }
  end
  return state
end

--- Install a fake vim.system that answers immediately and records the URLs.
--- @return table state { calls = number, cmds = string[] }
function TestQuotaSnapshot:recording_system(out)
  local state = { calls = 0, cmds = {} }
  vim.system = function(cmd, _, cb)
    state.calls = state.calls + 1
    table.insert(state.cmds, table.concat(cmd, ' '))
    if cb then
      cb(out)
      return {}
    end
    return {
      wait = function()
        return out
      end,
    }
  end
  return state
end

--- Install a fake vim.system answering per endpoint.
---
--- A provider may declare both kinds of meter, and the two endpoints answer
--- different payloads, so the answer is chosen by the URL the command carries.
--- @param by_url table<string, table> url fragment -> curl result
--- @return table state { calls = number, cmds = string[] }
function TestQuotaSnapshot:routed_system(by_url)
  local state = { calls = 0, cmds = {} }
  vim.system = function(cmd, _, cb)
    state.calls = state.calls + 1
    local text = table.concat(cmd, ' ')
    table.insert(state.cmds, text)
    local out = { code = 0, stdout = '' }
    for fragment, answer in pairs(by_url) do
      if text:find(fragment, 1, true) then
        out = answer
        break
      end
    end
    if cb then
      cb(out)
      return {}
    end
    return {
      wait = function()
        return out
      end,
    }
  end
  return state
end

--- Install a fake vim.system that holds the callback for a later answer.
function TestQuotaSnapshot:pending_system()
  local state = { calls = 0 }
  vim.system = function(_, _, cb)
    state.calls = state.calls + 1
    state.cb = cb
    return {}
  end
  function state:respond(out)
    self.cb(out)
  end
  return state
end

-- parse_meters ---------------------------------------------------------------
--
-- The cache stores normalised integers, so the payload shape is reduced to one
-- canonical list exactly once, at write time.

local DECLARATIVE = {
  meters = {
    { key = 'rolling', label = '5h' },
    { key = 'weekly', label = '7d' },
  },
}

function TestQuotaSnapshot:test_parse_meters_declarative_shape()
  local meters = quota.parse_meters(DECLARATIVE, vim.json.decode(payload(30, 50)))
  lu.assertEquals(meters, {
    { label = '5h', percent = 30 },
    { label = '7d', percent = 50 },
  })
end

function TestQuotaSnapshot:test_parse_meters_normalises_percent_strings()
  -- MiniMax sends "8%" strings: the cache must hold 8, not "8%", so a reader of
  -- the snapshot never has to redo the parsing.
  local spec = {
    url = 'https://example.com/usage',
    parse = function(p)
      return { { label = '5h', percent = p.interval }, { label = '7d', percent = p.weekly } }
    end,
  }
  local meters = quota.parse_meters(spec, { interval = '8%', weekly = ' 19 % ' })
  lu.assertEquals(meters, {
    { label = '5h', percent = 8 },
    { label = '7d', percent = 19 },
  })
end

function TestQuotaSnapshot:test_parse_meters_drops_unreadable_entries()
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
  lu.assertEquals(quota.parse_meters(spec, {}), { { label = '5h', percent = 30 } })
end

function TestQuotaSnapshot:test_parse_meters_nil_when_nothing_readable()
  lu.assertNil(quota.parse_meters(DECLARATIVE, {}))
  lu.assertNil(quota.parse_meters(DECLARATIVE, { usage = {} }))
  lu.assertNil(quota.parse_meters(DECLARATIVE, 'not a table'))
  lu.assertNil(quota.parse_meters(DECLARATIVE, nil))
  -- A spec without either shape declares no meter at all.
  lu.assertNil(quota.parse_meters({ url = 'https://example.com/usage' }, { usage = {} }))
end

function TestQuotaSnapshot:test_format_is_parse_meters_plus_render()
  -- The old public entry point keeps its behaviour, derived from the very same
  -- normalised list.
  local p = vim.json.decode(payload(30, 50))
  lu.assertEquals(quota.format(DECLARATIVE, p), '5h 30% · 7d 50%')
end

-- meters / label -------------------------------------------------------------

function TestQuotaSnapshot:test_label_nil_while_meters_are_nil()
  lu.assertNil(quota.label('opencode_go'))
  lu.assertNil(quota.meters('opencode_go'))
end

function TestQuotaSnapshot:test_meters_returns_the_normalised_list()
  self:fake_system({ code = 0, stdout = payload(30, 50) })
  lu.assertTrue(quota.refresh('opencode_go'))
  lu.assertEquals(quota.meters('opencode_go'), {
    { label = '5h', percent = 30 },
    { label = '7d', percent = 50 },
  })
  -- The label is derived from those meters, never stored beside them.
  lu.assertEquals(quota.label('opencode_go'), '5h 30% · 7d 50%')
end

function TestQuotaSnapshot:test_meters_nil_for_unsupported_provider()
  lu.assertNil(quota.meters('openai'))
  lu.assertNil(quota.meters(nil))
end

-- snapshot -------------------------------------------------------------------
--
-- Three states have to be distinguishable by an HTTP client: never fetched,
-- fetched, and failed while keeping the previous numbers.

function TestQuotaSnapshot:test_snapshot_of_an_unsupported_provider()
  lu.assertEquals(quota.snapshot('openai'), { supported = false })
  lu.assertEquals(quota.snapshot(nil), { supported = false })
end

function TestQuotaSnapshot:test_snapshot_before_the_first_fetch()
  local snap = quota.snapshot('opencode_go')
  lu.assertTrue(snap.supported)
  lu.assertNil(snap.meters)
  lu.assertNil(snap.label)
  lu.assertNil(snap.age_ms)
  lu.assertFalse(snap.refreshing)
  lu.assertFalse(snap.failed)
end

function TestQuotaSnapshot:test_snapshot_reports_refreshing_while_in_flight()
  local state = self:pending_system()
  lu.assertTrue(quota.refresh('opencode_go'))
  lu.assertEquals(state.calls, 1)

  local snap = quota.snapshot('opencode_go')
  lu.assertTrue(snap.supported)
  lu.assertNil(snap.meters, 'no numbers while the first answer is still in flight')
  lu.assertTrue(snap.refreshing)

  state:respond({ code = 0, stdout = payload(30, 50) })
  local after = quota.snapshot('opencode_go')
  lu.assertEquals(after.meters, {
    { label = '5h', percent = 30 },
    { label = '7d', percent = 50 },
  })
  lu.assertEquals(after.label, '5h 30% · 7d 50%')
  lu.assertFalse(after.refreshing)
end

function TestQuotaSnapshot:test_snapshot_after_a_successful_fetch()
  self:fake_system({ code = 0, stdout = payload(30, 50) })
  quota.refresh('opencode_go')

  self.now = self.now + 12400
  local snap = quota.snapshot('opencode_go')
  lu.assertTrue(snap.supported)
  lu.assertEquals(snap.label, '5h 30% · 7d 50%')
  lu.assertEquals(snap.age_ms, 12400)
  lu.assertFalse(snap.refreshing)
  lu.assertFalse(snap.failed)
end

function TestQuotaSnapshot:test_snapshot_marks_failure_but_keeps_stale_meters()
  self:fake_system({ code = 0, stdout = payload(30, 50) })
  quota.refresh('opencode_go')

  self:fake_system({ code = 7, stdout = '' })
  quota.refresh('opencode_go', true)

  local snap = quota.snapshot('opencode_go')
  lu.assertTrue(snap.failed, 'the client has to know the value is stale')
  lu.assertEquals(snap.meters, {
    { label = '5h', percent = 30 },
    { label = '7d', percent = 50 },
  })
  lu.assertEquals(snap.label, '5h 30% · 7d 50%')
end

function TestQuotaSnapshot:test_snapshot_failed_without_any_previous_value()
  self:fake_system({ code = 7, stdout = '' })
  quota.refresh('opencode_go')

  local snap = quota.snapshot('opencode_go')
  lu.assertTrue(snap.failed)
  lu.assertNil(snap.meters)
  lu.assertNil(snap.label)
end

-- balance --------------------------------------------------------------------
--
-- A pay-as-you-go key publishes what is left on the account instead of a
-- rolling window: an amount in a currency, with no denominator at all.

--- Balance declaration in the shape the DeepSeek module uses.
local BALANCE = {
  url = 'https://example.com/user/balance',
  parse = function(payload)
    local infos = payload.balance_infos
    if type(infos) ~= 'table' or type(infos[1]) ~= 'table' then
      return nil
    end
    return {
      available = payload.is_available ~= false,
      currency = infos[1].currency,
      total = infos[1].total_balance,
      granted = infos[1].granted_balance,
      topped_up = infos[1].topped_up_balance,
    }
  end,
}

function TestQuotaSnapshot:test_parse_balance_normalises_the_endpoint_shape()
  local balance = quota.parse_balance(BALANCE, vim.json.decode(balance_payload()))
  lu.assertEquals(balance, {
    available = true,
    currency = 'CNY',
    total = '110.00',
    granted = '10.00',
    topped_up = '100.00',
  })
end

function TestQuotaSnapshot:test_parse_balance_keeps_the_amounts_as_strings()
  -- The client renders the amount verbatim, so "110.00" must stay "110.00"
  -- and not become 110. A zero / negative amount is an amount, never nil.
  local balance = quota.parse_balance(BALANCE, vim.json.decode(balance_payload('-3.50')))
  lu.assertEquals(balance.total, '-3.50')
  lu.assertEquals(type(balance.total), 'string')
  lu.assertEquals(quota.parse_balance(BALANCE, vim.json.decode(balance_payload('0.00'))).total, '0.00')
end

function TestQuotaSnapshot:test_parse_balance_forwards_available_false()
  -- `is_available = false` means the key is refused with 402 even while a
  -- topped-up amount is still printed, so the flag travels untouched.
  local p = vim.json.decode(balance_payload('100.00', { is_available = false }))
  lu.assertFalse(quota.parse_balance(BALANCE, p).available)
end

function TestQuotaSnapshot:test_parse_balance_drops_absent_components()
  local p = vim.json.decode(balance_payload('0.00', { granted = false, topped_up = false }))
  local balance = quota.parse_balance(BALANCE, p)
  lu.assertNil(balance.granted, 'an absent component is omitted, not reported as 0')
  lu.assertNil(balance.topped_up)
  lu.assertEquals(balance.total, '0.00')
end

function TestQuotaSnapshot:test_parse_balance_nil_when_nothing_readable()
  lu.assertNil(quota.parse_balance(BALANCE, {}))
  lu.assertNil(quota.parse_balance(BALANCE, { balance_infos = {} }))
  lu.assertNil(quota.parse_balance(BALANCE, 'not a table'))
  lu.assertNil(quota.parse_balance(BALANCE, nil))
  -- A balance has no declarative shape: a spec without a reader declares none.
  lu.assertNil(quota.parse_balance({ url = 'https://example.com/user/balance' }, {}))
  -- A currency-less or amount-less answer cannot be rendered.
  lu.assertNil(quota.parse_balance(BALANCE, { balance_infos = { { currency = 'CNY' } } }))
  lu.assertNil(quota.parse_balance(BALANCE, { balance_infos = { { total_balance = '1.00' } } }))
end

function TestQuotaSnapshot:test_balance_reader_that_raises_yields_nothing()
  local spec = {
    url = 'https://example.com/user/balance',
    parse = function()
      error('unexpected shape')
    end,
  }
  lu.assertNil(quota.parse_balance(spec, { balance_infos = {} }))
end

function TestQuotaSnapshot:test_balance_nil_before_the_first_fetch()
  local name = register_provider('quota_balance', { balance = BALANCE })
  config.config.api_key[name] = 'bal-key'
  lu.assertNil(quota.balance(name))
  lu.assertNil(quota.label(name))
end

function TestQuotaSnapshot:test_balance_only_provider_stores_the_balance()
  local name = register_provider('quota_balance', { balance = BALANCE })
  config.config.api_key[name] = 'bal-key'
  local state = self:recording_system({ code = 0, stdout = balance_payload() })
  lu.assertTrue(quota.refresh(name))
  lu.assertEquals(state.calls, 1)
  lu.assertEquals(quota.balance(name), {
    available = true,
    currency = 'CNY',
    total = '110.00',
    granted = '10.00',
    topped_up = '100.00',
  })
  -- No window exists, so `meters` stays nil and the pill degrades to the
  -- balance text moved into a single pill.
  lu.assertNil(quota.meters(name))
  lu.assertEquals(quota.label(name), '¥110.00')
end

function TestQuotaSnapshot:test_balance_label_falls_back_to_the_iso_code()
  -- A currency nobody drew a glyph for keeps its code in front of the amount
  -- instead of losing the whole pill.
  local name = register_provider('quota_balance', { balance = BALANCE })
  config.config.api_key[name] = 'bal-key'
  self:recording_system({ code = 0, stdout = balance_payload('55.00', { currency = 'HKD' }) })
  quota.refresh(name)
  lu.assertEquals(quota.label(name), 'HKD 55.00')
end

function TestQuotaSnapshot:test_balance_uses_the_declared_url_and_bearer_key()
  local name = register_provider('quota_balance', { balance = BALANCE })
  config.config.api_key[name] = 'bal-key'
  local state = self:recording_system({ code = 0, stdout = balance_payload() })
  quota.refresh(name)
  lu.assertStrContains(state.cmds[1], 'example.com/user/balance', false)
  lu.assertStrContains(state.cmds[1], 'Authorization: Bearer bal-key', false)
end

function TestQuotaSnapshot:test_balance_refresh_is_noop_without_api_key()
  local name = register_provider('quota_balance', { balance = BALANCE })
  local state = self:recording_system({ code = 0, stdout = balance_payload() })
  lu.assertFalse(quota.refresh(name))
  lu.assertEquals(state.calls, 0)
  lu.assertNil(quota.label(name))
end

function TestQuotaSnapshot:test_balance_snapshot_carries_the_amount()
  local name = register_provider('quota_balance', { balance = BALANCE })
  config.config.api_key[name] = 'bal-key'
  self:recording_system({ code = 0, stdout = balance_payload() })
  quota.refresh(name)

  local snap = quota.snapshot(name)
  lu.assertTrue(snap.supported)
  lu.assertNil(snap.meters)
  lu.assertEquals(snap.balance.total, '110.00')
  lu.assertEquals(snap.balance.currency, 'CNY')
  lu.assertEquals(snap.label, '¥110.00')
  lu.assertFalse(snap.failed)
end

function TestQuotaSnapshot:test_balance_failure_keeps_the_previous_amount()
  local name = register_provider('quota_balance', { balance = BALANCE })
  config.config.api_key[name] = 'bal-key'
  self:recording_system({ code = 0, stdout = balance_payload() })
  quota.refresh(name)

  self:recording_system({ code = 22, stdout = '' })
  quota.refresh(name, true)

  local snap = quota.snapshot(name)
  lu.assertTrue(snap.failed)
  lu.assertEquals(snap.balance.total, '110.00', 'the stale amount survives one hiccup')
  lu.assertEquals(snap.label, '¥110.00')
end

function TestQuotaSnapshot:test_provider_declaring_both_kinds_spawns_two_requests()
  local name = register_provider('quota_both', {
    usage = {
      url = 'https://example.com/usage',
      meters = { { key = 'rolling', label = '5h' } },
    },
    balance = BALANCE,
  })
  config.config.api_key[name] = 'both-key'
  local state = self:routed_system({
    ['example.com/usage'] = { code = 0, stdout = payload(30, 50) },
    ['example.com/user/balance'] = { code = 0, stdout = balance_payload() },
  })
  lu.assertTrue(quota.refresh(name))
  lu.assertEquals(state.calls, 2, 'one request per declared kind')
  -- The windows answer "how much of this allowance is left", which is what
  -- stops a request, so they win the pill while both are present.
  lu.assertEquals(quota.label(name), '5h 30%')
end

function TestQuotaSnapshot:test_built_in_deepseek_declares_balance()
  local mod = require('chat.providers.deepseek')
  lu.assertNotNil(mod.balance, 'deepseek declares a balance spec')
  lu.assertStrContains(mod.balance.url, 'https://api.deepseek.com', false)
  -- It is a pay-as-you-go provider: no rolling window to report.
  lu.assertNil(mod.usage)
  -- The other balance-only key class stays without either declaration.
  lu.assertNil(require('chat.providers.minimax').balance)
end

function TestQuotaSnapshot:test_supported_is_true_for_a_balance_only_provider()
  local name = register_provider('quota_balance', { balance = BALANCE })
  lu.assertTrue(quota.supported(name))
end

-- GET /quota ----------------------------------------------------------------

function TestQuotaSnapshot:test_get_quota_lists_the_supported_providers()
  self:pending_system()
  local status, data = req('GET', '/quota')
  lu.assertEquals(status, 200)
  lu.assertNotNil(data.providers.opencode_go)
  lu.assertNotNil(data.providers.minimax_m_plan)
  lu.assertNotNil(data.providers.bigmodel_coding_plan)
  -- Providers without a `usage` endpoint stay out of the default listing.
  lu.assertNil(data.providers.openai)
  -- The first call cannot have numbers yet: refresh is asynchronous.
  lu.assertTrue(data.providers.opencode_go.supported)
  lu.assertTrue(data.providers.opencode_go.refreshing)
  lu.assertNil(data.providers.opencode_go.meters)
end

function TestQuotaSnapshot:test_get_quota_serves_the_cached_meters()
  self:fake_system({ code = 0, stdout = payload(30, 50) })
  quota.refresh('opencode_go')

  local status, data = req('GET', '/quota')
  lu.assertEquals(status, 200)
  local snap = data.providers.opencode_go
  lu.assertEquals(snap.meters, {
    { label = '5h', percent = 30 },
    { label = '7d', percent = 50 },
  })
  lu.assertEquals(snap.label, '5h 30% · 7d 50%')
  lu.assertFalse(snap.failed)
end

function TestQuotaSnapshot:test_get_quota_lists_a_balance_only_provider()
  local name = register_provider('quota_balance', { balance = BALANCE })
  config.config.api_key[name] = 'bal-key'
  self:recording_system({ code = 0, stdout = balance_payload() })
  quota.refresh(name)

  local status, data = req('GET', '/quota?provider=' .. name)
  lu.assertEquals(status, 200)
  local snap = data.providers[name]
  lu.assertTrue(snap.supported)
  lu.assertNil(snap.meters)
  lu.assertEquals(snap.balance.total, '110.00')
  lu.assertEquals(snap.label, '¥110.00')
end

function TestQuotaSnapshot:test_get_quota_single_provider()
  self:pending_system()
  local status, data = req('GET', '/quota?provider=opencode_go')
  lu.assertEquals(status, 200)
  lu.assertNotNil(data.providers.opencode_go)
  lu.assertNil(data.providers.minimax_m_plan, 'only the requested provider')
end

function TestQuotaSnapshot:test_get_quota_unknown_provider_is_not_an_error()
  local status, data = req('GET', '/quota?provider=no_such_provider')
  lu.assertEquals(status, 200)
  lu.assertEquals(data.providers.no_such_provider, { supported = false })
end

function TestQuotaSnapshot:test_get_quota_unsupported_provider_answers_supported_false()
  local status, data = req('GET', '/quota?provider=openai')
  lu.assertEquals(status, 200)
  lu.assertEquals(data.providers.openai, { supported = false })
end

function TestQuotaSnapshot:test_get_quota_refresh_param_skips_the_ttl()
  quota.TTL = 60000
  local state = self:fake_system({ code = 0, stdout = payload(30, 50) })
  quota.refresh('opencode_go')
  lu.assertEquals(state.calls, 1)

  -- Inside the TTL window the plain call is a no-op ...
  req('GET', '/quota?provider=opencode_go')
  lu.assertEquals(state.calls, 1)

  -- ... while ?refresh=true forces another fetch.
  req('GET', '/quota?provider=opencode_go&refresh=true')
  lu.assertEquals(state.calls, 2)
end

function TestQuotaSnapshot:test_get_quota_requires_auth()
  local c = make_client()
  routes.handle_request(c, 'GET', '/quota', {}, '', 0)
  lu.assertTrue(#c.written > 0)
  lu.assertStrContains(c.written[1], '401')
end

return TestQuotaSnapshot

