-- lua/chat/quota.lua
-- Account meters shown at the end of the prompt window title.
--
-- A provider's account state is read from an HTTP endpoint the provider module
-- declares itself. Two kinds of meter exist, and a module may declare one, the
-- other, or both:
--
--     M.usage = {                     -- subscription allowance windows
--       url = 'https://example.com/usage',
--       -- either the declarative shape, one entry per meter found under
--       -- `payload.usage[<key>].percent`
--       meters = { { key = 'rolling', label = '5h' }, ... },
--       -- or a reader returning the same list of { label, percent } entries
--       parse = function(payload) ... end,
--       -- and, when the endpoint does not take a bearer token, the headers
--       -- to send instead of the `Authorization: Bearer <key>` default
--       headers = function(api_key) return { ... } end,
--     }
--
--     M.balance = {                   -- pay-as-you-go account balance
--       url = 'https://example.com/user/balance',
--       -- a reader returning { available, currency, total,
--       -- granted, topped_up }; amounts stay the strings the endpoint wrote
--       parse = function(payload) ... end,
--       headers = function(api_key) return { ... } end,
--     }
--
-- and this module owns only the rhythm around both: when to fetch, how long a
-- snapshot stays valid, one request at a time per provider and kind, and the
-- repaint once fresh numbers arrive. Adding a provider is therefore one table
-- in its own file - nothing here changes, and no provider list is kept in this
-- module to drift out of date.
--
-- The two kinds are separate because they answer different questions and never
-- share a payload: a subscription publishes the state of its rolling windows
-- (a percentage that has no unit of its own), a pay-as-you-go key publishes
-- what is left on the account (an amount in a currency, possibly negative, or
-- several currencies at once). Neither is a projection of the other. They do
-- share everything around the request, so the fetch lives once - the kind is a
-- parameter, never a second copy of the TTL, in-flight guard and failure
-- handling. A provider declaring both is legitimate and gets two independent
-- caches and two independent in-flight guards.
--
-- Whichever shape is declared reduces to one pill, appended after the cwd and
-- the integration pills:
--
--     ╭ opencode_go ╮──╭ glm-5.3 ╮──╭ ~/project ╮──╭ 5h 30% · 7d 50% · 1m 62% ╮
--     ╭ deepseek ╮──╭ deepseek-v4-pro ╮──╭ ~/project ╮──╭ ¥110.00 ╮
--
-- The windows inside that pill are joined by a middle dot, never by a pipe:
-- `build_title` joins whole pills with ` | `, so a pipe inside one pill would
-- read as a pill boundary and make the plain-text title unparseable.
--
-- The numbers are a snapshot, not a live counter. They are fetched in the
-- background whenever the title is rebuilt and again after every finished
-- request, then reused for `M.TTL` milliseconds. Fetching is asynchronous on
-- purpose: the title is built on the main loop, where a blocking curl would
-- freeze the editor.
--
-- Providers without either table are a no-op - `M.label()` returns nil and the
-- pill is simply absent, instead of an empty badge.
--
-- The cache keeps the normalised value, never the rendered label: two fields
-- saying the same thing inevitably drift apart (one refreshed by `force`, the
-- other not), while `render()` on the read path is two string concatenations
-- and costs nothing on a title rebuild. The structured values also stay
-- visible to readers outside the title - `GET /quota` serves the same snapshot.
--
-- `failed` tells "never fetched" apart from "fetched and it broke": the latter
-- keeps the previous value around, and an HTTP client needs to know whether an
-- empty answer means loading or a stale value.

local M = {}

local curl = require('chat.curl')
local log = require('chat.log')
local tokens = require('chat.tokens')

--- Whole-number percent clamped to 0..100, or nil when unreadable.
---
--- Providers disagree on the wire format: OpenCode Go sends a number, MiniMax
--- a string with a trailing percent sign. Normalising here keeps the provider
--- readers on whatever the endpoint actually writes.
--- @param value any number or "8%" string
--- @return integer|nil percent
local function normalize_percent(value)
  local n = value
  if type(value) == 'string' then
    local matched = value:match('^%s*(-?%d+%.?%d*)%s*%%?%s*$')
    n = matched and tonumber(matched) or nil
  end
  if type(n) ~= 'number' then
    return nil
  end
  local percent = math.floor(n + 0.5)
  if percent < 0 then
    percent = 0
  elseif percent > 100 then
    percent = 100
  end
  return percent
end

--- Label of a single meter, e.g. `5h 30%`, or nil when unreadable.
--- @param meter table|nil { label = string, percent = number|string }
--- @return string|nil text
local function meter_label(meter)
  if type(meter) ~= 'table' or type(meter.label) ~= 'string' then
    return nil
  end
  local percent = normalize_percent(meter.percent)
  if not percent then
    return nil
  end
  return string.format('%s %d%%', meter.label, percent)
end

--- Join the meters of one pill.
---
--- Every meter is optional: an entry without a readable percentage simply
--- contributes no part, so a partial answer degrades to a shorter pill instead
--- of an error or an empty badge.
---
--- The separator is a middle dot, matching `chat.usage` and the rest of the
--- plugin: ` | ` is reserved for joining the pills themselves in
--- `chat.windows.prompt`, so using it here would blur the pill boundary in the
--- plain-text title.
--- @param meters table[]|nil list of { label, percent }
--- @return string|nil label e.g. "5h 30% · 7d 50%", nil when nothing is readable
local function render(meters)
  if type(meters) ~= 'table' then
    return nil
  end
  local parts = {}
  for _, meter in ipairs(meters) do
    local text = meter_label(meter)
    if text then
      table.insert(parts, text)
    end
  end
  if #parts == 0 then
    return nil
  end
  return table.concat(parts, ' · ')
end

--- Meters of a payload shaped `{ usage = { <key> = { percent = N } } }`.
---
--- This is the declarative shape a provider selects with `usage.meters`: the
--- endpoint names its windows after their length (`rolling`, `weekly`) while
--- the pill says `5h` / `7d`, which fits a badge and reads the way the
--- provider's own console writes it.
--- @param meters table[] list of { key = string, label = string }
--- @param payload table decoded JSON
--- @return table[]|nil meters
local function read_usage_meters(meters, payload)
  local usage = payload.usage
  if type(usage) ~= 'table' then
    return nil
  end
  local out = {}
  for _, meter in ipairs(meters) do
    local entry = usage[meter.key]
    if type(entry) == 'table' then
      table.insert(out, { label = meter.label, percent = entry.percent })
    end
  end
  return out
end

--- Currency symbols for the currencies an account is usually billed in.
---
--- The symbol is decoration only: a currency outside this table keeps its ISO
--- code in front of the amount (`HKD 110.00`) instead of a glyph nobody
--- drew, so a new billing currency degrades to a readable pill rather than to
--- an empty one.
local CURRENCY_SYMBOL = {
  CNY = '¥',
  USD = '$',
  EUR = '€',
  GBP = '£',
  JPY = '¥',
}

--- Amount as the text to display, or nil when unreadable.
---
--- Amounts stay strings on purpose: the endpoint writes `"110.00"` and
--- `"100.00"`, and the client renders them verbatim. Turning them into a Lua
--- float here would drop the trailing zeros - `110.00` would reach the client
--- as `110` and the column would wobble as the value changes. A number is
--- still accepted, since a provider reader may well compute one.
--- @param value any string or number
--- @return string|nil text e.g. "110.00", "-3.50"
local function amount_text(value)
  if type(value) == 'number' then
    return string.format('%.2f', value)
  end
  if type(value) ~= 'string' then
    return nil
  end
  local text = vim.trim(value)
  if not text:match('^-?%d+%.?%d*$') then
    return nil
  end
  return text
end

--- Label of a balance, e.g. `¥110.00`, or nil when unreadable.
---
--- `available` is deliberately absent from the rendering: a balance the
--- upstream refuses to spend is still an amount, and the state travels as its
--- own field (`available`) so a client can colour it instead of parsing text.
--- @param balance table|nil { available, currency, total, granted, topped_up }
--- @return string|nil label
local function balance_label(balance)
  if type(balance) ~= 'table' then
    return nil
  end
  local total = amount_text(balance.total)
  local currency = balance.currency
  if not total or type(currency) ~= 'string' or currency == '' then
    return nil
  end
  local symbol = CURRENCY_SYMBOL[currency]
  if symbol then
    return symbol .. total
  end
  return currency .. ' ' .. total
end

--- The `usage` or `balance` spec a provider module declares, or nil.
---
--- The module is loaded on demand and never trusted: a missing provider, a
--- module without the field or one that raises on load all collapse to nil,
--- which is what makes the pill disappear instead of erroring out of a title
--- rebuild.
--- @param provider string|nil Provider module name
--- @param field string 'usage' or 'balance'
--- @return table|nil spec { url = string, parse|meters = ... }
local function provider_spec(provider, field)
  if type(provider) ~= 'string' or provider == '' then
    return nil
  end
  local ok, mod = pcall(require, 'chat.providers.' .. provider)
  if not ok or type(mod) ~= 'table' then
    return nil
  end
  local spec = mod[field]
  if type(spec) ~= 'table' or type(spec.url) ~= 'string' then
    return nil
  end
  return spec
end

--- Request headers for a meter endpoint.
---
--- Bearer is the default because it is what most endpoints take. A provider
--- whose endpoint wants something else - BigModel's monitor route answers a
--- `Bearer` prefix with 401 and expects the raw key - declares
--- `headers(api_key)` and gets exactly what it returns. A declaration that
--- raises leaves the request unauthenticated rather than crashing the title
--- rebuild; the endpoint's 401 then counts as a failed fetch, which keeps the
--- last known value.
--- @param spec table usage or balance spec
--- @param api_key string
--- @return string[] headers
local function build_headers(spec, api_key)
  local headers = { 'Content-Type: application/json' }
  if type(spec.headers) == 'function' then
    local ok, declared = pcall(spec.headers, api_key)
    if ok and type(declared) == 'table' then
      for _, header in ipairs(declared) do
        if type(header) == 'string' then
          table.insert(headers, header)
        end
      end
    end
  else
    table.insert(headers, 'Authorization: Bearer ' .. api_key)
  end
  return headers
end

--- Milliseconds a fetched snapshot is reused before another request is made.
---
--- The values move slowly (5-hour, weekly and monthly windows, a prepaid
--- balance), so a minute of staleness costs nothing while it keeps a title
--- rebuild - which happens on every provider / model / cwd change - from
--- spawning a curl each time.
M.TTL = 60 * 1000

--- Injectable monotonic clock (milliseconds), so tests can age the cache
--- without sleeping.
M._clock = function()
  return vim.uv.now()
end

-- kind -> provider -> { at = ms, value = table|nil, failed = boolean }
-- `value` is nil before the first successful fetch; a failed fetch keeps the
-- previous value (if any) and only flips `failed`, so a single hiccup does not
-- make the pill flicker away.
local caches = { usage = {}, balance = {} }

-- kind -> provider -> true while a fetch is in flight. Guards against spawning
-- one curl per title rebuild before the first answer has arrived.
local inflights = { usage = {}, balance = {} }

--- True when the provider declares a meter endpoint we can read.
--- @param provider string|nil Provider module name
--- @return boolean
function M.supported(provider)
  return provider_spec(provider, 'usage') ~= nil
    or provider_spec(provider, 'balance') ~= nil
end

--- Normalised meter list of a decoded usage payload, or nil when nothing is
--- readable.
---
--- A provider either lists `meters` (read from `payload.usage[key].percent`) or
--- ships a `parse(payload)` returning `{ label, percent }` entries for a shape
--- that does not fit that layout; both land here, so the percentages are
--- normalised exactly once - the cache stores integers, never `"8%"` strings.
--- @param spec table usage spec (see provider_spec)
--- @param payload any decoded JSON
--- @return table[]|nil meters list of { label = string, percent = integer }
function M.parse_meters(spec, payload)
  if type(spec) ~= 'table' or type(payload) ~= 'table' then
    return nil
  end

  local raw
  if spec.parse then
    local ok, meters = pcall(spec.parse, payload)
    if not ok then
      return nil
    end
    raw = meters
  elseif type(spec.meters) == 'table' then
    raw = read_usage_meters(spec.meters, payload)
  else
    return nil
  end
  if type(raw) ~= 'table' then
    return nil
  end

  local out = {}
  for _, meter in ipairs(raw) do
    if type(meter) == 'table' and type(meter.label) == 'string' then
      local percent = normalize_percent(meter.percent)
      if percent then
        out[#out + 1] = { label = meter.label, percent = percent }
      end
    end
  end
  if #out == 0 then
    return nil
  end
  return out
end

--- Normalised balance of a decoded payload, or nil when nothing is readable.
---
--- A balance has no declarative shape: no two endpoints agree on where the
--- amount sits, so the provider always brings a `parse(payload)` returning
--- `{ available, currency, total, granted, topped_up }`. Validation and
--- normalisation happen here, once, so the cache and both readers (the title
--- pill and `GET /quota`) never see a half-formed object.
---
--- `available` is forwarded, never inferred from the amount: DeepSeek uses it
--- to say "calls are refused with 402", which is a state a client has to show
--- even when a topped-up amount is still printed. Absent means available, so
--- a reader that does not report the flag is not read as "broke".
--- @param spec table balance spec (see provider_spec)
--- @param payload any decoded JSON
--- @return table|nil balance { available, currency, total, granted?, topped_up? }
function M.parse_balance(spec, payload)
  if type(spec) ~= 'table' or type(payload) ~= 'table' then
    return nil
  end
  if type(spec.parse) ~= 'function' then
    return nil
  end
  local ok, raw = pcall(spec.parse, payload)
  if not ok or type(raw) ~= 'table' then
    return nil
  end
  local currency = raw.currency
  local total = amount_text(raw.total)
  if type(currency) ~= 'string' or currency == '' or not total then
    return nil
  end

  local balance = {
    available = raw.available ~= false,
    currency = currency,
    total = total,
  }
  -- The two components are optional: an endpoint that reports only a total
  -- leaves them out instead of sending zeros the client would print.
  local granted = amount_text(raw.granted)
  if granted then
    balance.granted = granted
  end
  local topped_up = amount_text(raw.topped_up)
  if topped_up then
    balance.topped_up = topped_up
  end
  return balance
end

--- Turn a decoded usage payload into the pill label.
---
--- A provider either lists `meters` (read from `payload.usage[key].percent`) or
--- ships a `parse(payload)` returning `{ label, percent }` entries for a shape
--- that does not fit that layout; both land in the same renderer.
--- @param spec table usage spec (see provider_spec)
--- @param payload any decoded JSON
--- @return string|nil label e.g. "5h 30% · 7d 50%", nil when nothing is readable
function M.format(spec, payload)
  return render(M.parse_meters(spec, payload))
end

--- Cached pill label for a provider, or nil when there is nothing to show.
---
--- Pure read: no fetch is started here, because this runs inside the title
--- builder, which is called on every redraw and must stay cheap. The label is
--- derived from the cached value rather than stored beside it.
---
--- The windows win when a provider somehow has both: they are what actually
--- stops a request, while the balance is only what is left to pay with. A
--- provider with no windows degrades to the balance text.
--- @param provider string|nil Provider module name
--- @return string|nil label text (no surrounding spaces)
function M.label(provider)
  if not M.supported(provider) then
    return nil
  end
  local usage = caches.usage[provider]
  local meters = usage and usage.value or nil
  if meters then
    local text = render(meters)
    if text then
      return text
    end
  end
  local entry = caches.balance[provider]
  return balance_label(entry and entry.value)
end

--- Cached normalised meters of a provider, or nil when there are none yet.
---
--- Pure cache read with no side effect: the caller gets the table the cache
--- holds and must treat it as read-only.
--- @param provider string|nil Provider module name
--- @return table[]|nil meters list of { label = string, percent = integer }
function M.meters(provider)
  if not provider_spec(provider, 'usage') then
    return nil
  end
  local entry = caches.usage[provider]
  return entry and entry.value or nil
end

--- Cached normalised balance of a provider, or nil when there is none yet.
---
--- Pure cache read like `M.meters`: the returned table belongs to the cache and
--- must not be modified.
--- @param provider string|nil Provider module name
--- @return table|nil balance { available, currency, total, granted?, topped_up? }
function M.balance(provider)
  if not provider_spec(provider, 'balance') then
    return nil
  end
  local entry = caches.balance[provider]
  return entry and entry.value or nil
end

--- Full view of a provider's account meters for the HTTP layer.
---
--- The fields mirror the `GET /quota` response one to one, so the route only
--- has to serialise: whether a client should poll again is already encoded
--- here (`meters`/`balance` absent plus `refreshing` true means "first load in
--- flight", `failed` plus a value present means "stale value from the last
--- success").
---
--- `age_ms`, `refreshing` and `failed` are the provider's, not the kind's: the
--- two kinds of one provider are fetched together, so their ages differ by
--- milliseconds at most and a client waiting on "anything still loading" is
--- better served by one answer than by two. `refreshing` is true while either
--- fetch is in flight, `failed` while either kind's last attempt failed (each
--- keeps its own previous value).
--- @param provider string|nil Provider module name
--- @return table snapshot { supported, meters, balance, label, age_ms, refreshing, failed }
function M.snapshot(provider)
  local usage_spec = provider_spec(provider, 'usage')
  local balance_spec = provider_spec(provider, 'balance')
  if not usage_spec and not balance_spec then
    return { supported = false }
  end

  local usage = caches.usage[provider]
  local bal = caches.balance[provider]
  local meters = usage and usage.value or nil
  local balance = bal and bal.value or nil
  -- The plain-text label is the same one the title pill shows, so a client
  -- that has no renderer for either shape can still print something.
  local label = meters and render(meters) or nil
  if not label then
    label = balance_label(balance)
  end

  local primary = usage or bal
  local failed = false
  if usage_spec and usage and usage.failed then
    failed = true
  end
  if balance_spec and bal and bal.failed then
    failed = true
  end

  return {
    supported = true,
    meters = meters, -- nil = no numbers yet
    balance = balance, -- nil = no amount yet
    label = label, -- for plain-text clients
    age_ms = primary and (M._clock() - primary.at) or nil,
    refreshing = inflights.usage[provider] == true
      or inflights.balance[provider] == true,
    failed = failed,
  }
end

--- Repaint the prompt title once fresh numbers have arrived.
---
--- Called from the `vim.system` callback, which runs in a fast event context,
--- so the window update has to go through `vim.schedule`. `chat.windows` is
--- required lazily: windows -> prompt -> quota would otherwise be a cycle at
--- load time.
local function repaint()
  vim.schedule(function()
    local ok, windows = pcall(require, 'chat.windows')
    if ok and type(windows) == 'table' and windows.redraw_title then
      pcall(windows.redraw_title)
    end
  end)
end

--- Fetch one kind of meter for a provider in the background.
---
--- No-op for a provider that declares no such spec, while a fetch of the same
--- kind is already in flight, while the cached snapshot is younger than
--- `M.TTL`, and when the provider has no api key configured. Safe to call from
--- any redraw path.
---
--- `force` skips the TTL check but never the in-flight guard: a finished
--- request has just spent allowance, so its numbers must be re-read even
--- inside the TTL window, while a second concurrent curl for the same provider
--- is still pointless.
--- @param kind string 'usage' or 'balance'
--- @param provider string|nil Provider module name
--- @param spec table|nil the declared spec of that kind
--- @param force? boolean Ignore the TTL and refetch a fresh snapshot
--- @return boolean started True when a request was actually spawned
local function fetch(kind, provider, spec, force)
  if not spec then
    return false
  end
  local inflight = inflights[kind]
  if inflight[provider] then
    return false
  end

  local cache = caches[kind]
  local entry = cache[provider]
  if not force and entry and M._clock() - entry.at < M.TTL then
    return false
  end

  -- Peek at the first key instead of consuming a rotation slot: reading the
  -- quota must never be what makes the next real request pick a different key.
  -- The meters are per account, so with several keys of one account the first
  -- one answers for all of them.
  local api_key = tokens.get_token(provider, 1)
  if not api_key then
    return false
  end

  local ok, cmd = pcall(curl.build_request, {
    url = spec.url,
    user_agent = 'chat.nvim',
    show_error = true,
    connect_timeout = 10,
    max_time = 30,
    headers = build_headers(spec, api_key),
  })
  if not ok then
    return false
  end

  local parse = kind == 'usage' and M.parse_meters or M.parse_balance

  inflight[provider] = true
  vim.system(cmd, { text = true }, function(out)
    inflight[provider] = nil

    -- Whatever happens below, stamp the attempt: without it a broken endpoint
    -- would be re-fetched on every single title rebuild.
    local previous = cache[provider]
    local value = previous and previous.value or nil
    local failed = false

    if out.code ~= 0 then
      failed = true
      log.debug(string.format(
        'quota: %s %s endpoint failed (curl exit %d)',
        provider,
        kind,
        out.code
      ))
    else
      local decoded_ok, payload = pcall(vim.json.decode, out.stdout)
      if not decoded_ok then
        failed = true
        log.debug('quota: ' .. provider .. ' ' .. kind .. ' payload is not JSON')
      else
        local fresh = parse(spec, payload)
        if fresh == nil then
          failed = true
          log.debug('quota: ' .. provider .. ' ' .. kind .. ' payload has nothing readable')
        else
          value = fresh
        end
      end
    end

    cache[provider] = { at = M._clock(), value = value, failed = failed }
    -- On failure the previous value survives (if there was one) so a single
    -- hiccup does not make the pill flicker away; the redraw is skipped then,
    -- because nothing visible changed.
    if not failed then
      repaint()
    end
  end)

  return true
end

--- Refresh every meter a provider declares, in the background.
---
--- One entry point for both kinds: the title repaint and `GET /quota` ask for
--- "this provider's numbers" and neither should have to know which kind it
--- declares. A provider declaring both spawns two independent requests, each
--- with its own TTL and in-flight guard.
--- @param provider string|nil Provider module name
--- @param force? boolean Ignore the TTL and refetch fresh snapshots
--- @return boolean started True when at least one request was spawned
function M.refresh(provider, force)
  local usage_started = fetch('usage', provider, provider_spec(provider, 'usage'), force)
  local balance_started = fetch('balance', provider, provider_spec(provider, 'balance'), force)
  return usage_started or balance_started
end

--- Drop every cached snapshot and in-flight mark (used by tests).
function M.reset()
  caches = { usage = {}, balance = {} }
  inflights = { usage = {}, balance = {} }
end

return M

