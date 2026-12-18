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
  for _, name in ipairs({ 'quota_fake', 'quota_pending' }) do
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

