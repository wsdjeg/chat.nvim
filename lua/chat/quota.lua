-- lua/chat/quota.lua
-- Subscription quota meters shown at the end of the prompt window title.
--
-- Some subscription providers publish the state of their rolling allowance
-- windows over HTTP. Which URL that is, and how the answer has to be read, is
-- the provider's own business: a provider module that has a meter exports a
-- `usage` table
--
--     M.usage = {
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
-- and this module owns only the rhythm around it: when to fetch, how long a
-- snapshot stays valid, one request at a time per provider, and the repaint
-- once fresh numbers arrive. Adding a subscription provider is therefore one
-- `usage` table in its own file - nothing here changes, and no provider list
-- is kept in this module to drift out of date.
--
-- Either shape reduces to the same pill, appended after the cwd and the
-- integration pills:
--
--     ╭ opencode_go ╮──╭ glm-5.3 ╮──╭ ~/project ╮──╭ 5h 30% · 7d 50% ╮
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
-- Providers without a `usage` table are a no-op - `M.label()` returns nil and
-- the pill is simply absent, instead of an empty badge.
--
-- The cache keeps the normalised meters, never the rendered label: two fields
-- saying the same thing inevitably drift apart (one refreshed by `force`, the
-- other not), while `render()` on the read path is two string concatenations
-- and costs nothing on a title rebuild. The structured windows also stay
-- visible to readers outside the title - `GET /quota` serves the same snapshot.
--
-- `failed` tells "never fetched" apart from "fetched and it broke": the latter
-- keeps the previous meters around, and an HTTP client needs to know whether an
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

--- The `usage` spec a provider module declares, or nil when it has none.
---
--- The module is loaded on demand and never trusted: a missing provider, a
--- module without a `usage` field or one that raises on load all collapse to
--- nil, which is what makes the pill disappear instead of erroring out of a
--- title rebuild.
--- @param provider string|nil Provider module name
--- @return table|nil spec { url = string, meters = ... | parse = function }
local function provider_spec(provider)
  if type(provider) ~= 'string' or provider == '' then
    return nil
  end
  local ok, mod = pcall(require, 'chat.providers.' .. provider)
  if not ok or type(mod) ~= 'table' then
    return nil
  end
  local spec = mod.usage
  if type(spec) ~= 'table' or type(spec.url) ~= 'string' then
    return nil
  end
  return spec
end

--- Request headers for a usage endpoint.
---
--- Bearer is the default because it is what most subscription endpoints take.
--- A provider whose endpoint wants something else - BigModel's monitor route
--- answers a `Bearer` prefix with 401 and expects the raw key - declares
--- `usage.headers(api_key)` and gets exactly what it returns. A declaration
--- that raises leaves the request unauthenticated rather than crashing the
--- title rebuild; the endpoint's 401 then counts as a failed fetch, which
--- keeps the last known pill.
--- @param spec table usage spec (see provider_spec)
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
--- The meters move slowly (a 5-hour and a weekly window), so a minute of
--- staleness costs nothing while it keeps a title rebuild - which happens on
--- every provider / model / cwd change - from spawning a curl each time.
M.TTL = 60 * 1000

--- Injectable monotonic clock (milliseconds), so tests can age the cache
--- without sleeping.
M._clock = function()
  return vim.uv.now()
end

-- provider -> { at = ms, meters = table[]|nil, failed = boolean }
-- `meters` is nil before the first successful fetch; a failed fetch keeps the
-- previous meters (if any) and only flips `failed`, so a single hiccup does not
-- make the pill flicker away.
local cache = {}

-- provider -> true while a fetch is in flight. Guards against spawning one
-- curl per title rebuild before the first answer has arrived.
local inflight = {}

--- True when the provider declares a usage endpoint we can read.
--- @param provider string|nil Provider module name
--- @return boolean
function M.supported(provider)
  return provider_spec(provider) ~= nil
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
--- derived from the cached meters rather than stored beside them.
--- @param provider string|nil Provider module name
--- @return string|nil label text (no surrounding spaces)
function M.label(provider)
  if not M.supported(provider) then
    return nil
  end
  local entry = cache[provider]
  if not entry or not entry.meters then
    return nil
  end
  return render(entry.meters)
end

--- Cached normalised meters of a provider, or nil when there are none yet.
---
--- Pure cache read with no side effect: the caller gets the table the cache
--- holds and must treat it as read-only.
--- @param provider string|nil Provider module name
--- @return table[]|nil meters list of { label = string, percent = integer }
function M.meters(provider)
  if not M.supported(provider) then
    return nil
  end
  local entry = cache[provider]
  return entry and entry.meters or nil
end

--- Full view of a provider's quota for the HTTP layer.
---
--- The fields mirror the `GET /quota` response one to one, so the route only
--- has to serialise: whether a client should poll again is already encoded
--- here (`meters` absent plus `refreshing` true means "first load in flight",
--- `failed` plus `meters` present means "stale value from the last success").
--- @param provider string|nil Provider module name
--- @return table snapshot { supported, meters, label, age_ms, refreshing, failed }
function M.snapshot(provider)
  if not M.supported(provider) then
    return { supported = false }
  end
  local entry = cache[provider]
  local meters = entry and entry.meters or nil
  return {
    supported = true,
    meters = meters, -- nil = no numbers yet
    label = meters and render(meters) or nil, -- for plain-text clients
    age_ms = entry and (M._clock() - entry.at) or nil,
    refreshing = inflight[provider] == true,
    failed = entry and entry.failed or false,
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

--- Fetch the quota snapshot of a provider in the background.
---
--- No-op for a provider without a usage endpoint, while a fetch is already in
--- flight, while the cached snapshot is younger than `M.TTL`, and when the
--- provider has no api key configured. Safe to call from any redraw path.
---
--- `force` skips the TTL check but never the in-flight guard: a finished
--- request has just spent quota, so its numbers must be re-read even inside the
--- TTL window, while a second concurrent curl for the same provider is still
--- pointless.
--- @param provider string|nil Provider module name
--- @param force? boolean Ignore the TTL and refetch a fresh snapshot
--- @return boolean started True when a request was actually spawned
function M.refresh(provider, force)
  local spec = provider_spec(provider)
  if not spec then
    return false
  end
  if inflight[provider] then
    return false
  end

  local entry = cache[provider]
  if not force and entry and M._clock() - entry.at < M.TTL then
    return false
  end

  -- Peek at the first key instead of consuming a rotation slot: reading the
  -- quota must never be what makes the next real request pick a different key.
  -- The meters are per subscription, so with several keys of one account the
  -- first one answers for all of them.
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

  inflight[provider] = true
  vim.system(cmd, { text = true }, function(out)
    inflight[provider] = nil

    -- Whatever happens below, stamp the attempt: without it a broken endpoint
    -- would be re-fetched on every single title rebuild.
    local previous = cache[provider]
    local meters = previous and previous.meters or nil
    local failed = false

    if out.code ~= 0 then
      failed = true
      log.debug(string.format(
        'quota: %s usage endpoint failed (curl exit %d)',
        provider,
        out.code
      ))
    else
      local decoded_ok, payload = pcall(vim.json.decode, out.stdout)
      if not decoded_ok then
        failed = true
        log.debug('quota: ' .. provider .. ' usage payload is not JSON')
      else
        local fresh = M.parse_meters(spec, payload)
        if fresh == nil then
          failed = true
          log.debug('quota: ' .. provider .. ' usage payload has no meters')
        else
          meters = fresh
        end
      end
    end

    cache[provider] = { at = M._clock(), meters = meters, failed = failed }
    -- On failure the previous meters survive (if there were any) so a single
    -- hiccup does not make the pill flicker away; the redraw is skipped then,
    -- because nothing visible changed.
    if not failed then
      repaint()
    end
  end)

  return true
end

--- Drop every cached snapshot and in-flight mark (used by tests).
function M.reset()
  cache = {}
  inflight = {}
end

return M

