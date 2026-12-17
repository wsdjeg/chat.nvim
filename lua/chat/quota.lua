-- lua/chat/quota.lua
-- Subscription quota meters shown at the end of the prompt window title.
--
-- Some subscription providers publish the state of their rolling allowance
-- windows over HTTP. OpenCode Go and MiniMax M Plan both do, but in unrelated
-- shapes: Go answers one meter per limit (`rolling` for the 5-hour window,
-- `weekly`, `monthly`), each carrying a `status`, a whole-number `percent` and
-- a `resetsAt`; MiniMax answers one entry per quota pool, with the two windows
-- as percent strings (`"8%"`). Both reduce to the same pill, appended after the
-- cwd and the integration pills:
--
--     ╭ opencode_go ╮──╭ glm-5.3 ╮──╭ ~/project ╮──╭ 5h 30% · 7d 50% ╮
--
-- The two windows inside that pill are joined by a middle dot, never by a pipe:
-- `build_title` joins whole pills with ` | `, so a pipe inside one pill would
-- read as a pill boundary and make the plain-text title unparseable.
--
-- Only the 5-hour and weekly windows are shown. For Go the monthly meter is
-- deliberately left out: the 5h window is 20% and the weekly one 50% of that
-- same monthly allowance, so the ceiling is a number the reader already knows
-- from the plan page while the two slices are what actually stops a request.
-- MiniMax publishes no monthly window at all.
--
-- The numbers are a snapshot, not a live counter. They are fetched in the
-- background whenever the title is rebuilt and again after every finished
-- request, then reused for `M.TTL` milliseconds. Fetching is asynchronous on
-- purpose: the title is built on the main loop, where a blocking curl would
-- freeze the editor.
--
-- Providers without a usage endpoint are a no-op - `M.label()` returns nil and
-- the pill is simply absent, instead of an empty badge.

local M = {}

local curl = require('chat.curl')
local log = require('chat.log')
local tokens = require('chat.tokens')

--- Whole-number percent clamped to 0..100, or nil when unreadable.
---
--- Providers disagree on the wire format: Go sends a number, MiniMax a string
--- with a trailing percent sign. Normalising here keeps the rest of the module
--- on plain integers.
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

--- Join the meter labels of one pill.
---
--- The separator is a middle dot, matching `chat.usage` and the rest of the
--- plugin: ` | ` is reserved for joining the pills themselves in
--- `chat.windows.prompt`, so using it here would blur the pill boundary in the
--- plain-text title.
--- @param parts string[] meter labels, e.g. { "5h 30%", "7d 50%" }
--- @return string label e.g. "5h 30% · 7d 50%"
local function join_meters(parts)
  return table.concat(parts, ' · ')
end

--- Read the MiniMax M Plan / Token Plan answer.
---
--- `GET backend/account/token_plan/remains_percent` returns one entry per
--- quota pool under `model_remains`. `general` is the text pool this plugin
--- spends, so it wins over the others (video pools appear in the same list);
--- an unknown rename falls back to the first entry so the pill degrades
--- instead of vanishing.
---
--- The two `*_status` fields carry `1` normal, `2` exhausted and `3` window
--- does not apply - a Scale plan has no 5-hour window, and reporting `0%` for
--- it would read as "nothing used" when the truth is "not a thing".
--- @param payload table decoded JSON
--- @return string|nil label
local function read_token_plan(payload)
  local base = payload.base_resp
  if type(base) == 'table' and base.status_code ~= nil and base.status_code ~= 0 then
    -- 1016 invalid API key, 1003 key without permission - both mean there are
    -- no meters to read, which keeps the previous label on screen the same way
    -- a transport error does.
    return nil
  end

  local remains = payload.model_remains
  if type(remains) ~= 'table' or #remains == 0 then
    return nil
  end
  local entry = remains[1]
  for _, item in ipairs(remains) do
    if type(item) == 'table' and item.model_name == 'general' then
      entry = item
      break
    end
  end
  if type(entry) ~= 'table' then
    return nil
  end

  local windows = {
    {
      used = 'current_interval_used_percent',
      status = 'current_interval_status',
      label = '5h',
    },
    {
      used = 'current_weekly_used_percent',
      status = 'current_weekly_status',
      label = '7d',
    },
  }
  local parts = {}
  for _, window in ipairs(windows) do
    if entry[window.status] ~= 3 then
      local percent = normalize_percent(entry[window.used])
      if percent then
        table.insert(parts, string.format('%s %d%%', window.label, percent))
      end
    end
  end
  if #parts == 0 then
    return nil
  end
  return join_meters(parts)
end

--- Endpoints we know how to read, per provider.
---
--- `meters` is both the display order and the rename table of the default
--- reader: the response names its windows after their length (`rolling`,
--- `weekly`) while the pill says `5h` / `7d`, which fits a badge and reads the
--- way the provider's own console writes it. A provider whose payload does not
--- fit that shape ships a `parse` instead, which takes over the whole reading
--- of the answer.
local ENDPOINTS = {
  opencode_go = {
    url = 'https://opencode.ai/inference/go/v1/usage',
    meters = {
      { key = 'rolling', label = '5h' },
      { key = 'weekly', label = '7d' },
    },
  },
  minimax_m_plan = {
    -- Needs an M Plan subscription key. The pay-as-you-go `minimax` provider
    -- has no entry of its own: its key bills the account balance and answers
    -- `status_code` 1016 / 1003 here, because there is no allowance to report.
    url = 'https://api.minimax.cn/backend/account/token_plan/remains_percent',
    parse = read_token_plan,
  },
}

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

-- provider -> { at = ms, label = string|nil }
-- `label` is nil when the endpoint answered something we could not read, in
-- which case the previous label (if any) is kept and only `at` moves forward.
local cache = {}

-- provider -> true while a fetch is in flight. Guards against spawning one
-- curl per title rebuild before the first answer has arrived.
local inflight = {}

--- True when the provider has a usage endpoint we can read.
--- @param provider string|nil Provider module name
--- @return boolean
function M.supported(provider)
  return type(provider) == 'string' and ENDPOINTS[provider] ~= nil
end

--- Turn a decoded usage payload into the pill label.
---
--- Every meter is optional: a response that omits one (or reports it without a
--- readable percentage) simply contributes no part, so a partial answer
--- degrades to a shorter pill instead of an error or an empty badge.
--- @param spec table endpoint spec (see ENDPOINTS)
--- @param payload any decoded JSON
--- @return string|nil label e.g. "5h 30% · 7d 50%", nil when nothing is readable
function M.format(spec, payload)
  if type(payload) ~= 'table' then
    return nil
  end
  if spec.parse then
    return spec.parse(payload)
  end

  local usage = payload.usage
  if type(usage) ~= 'table' then
    return nil
  end

  local parts = {}
  for _, meter in ipairs(spec.meters) do
    local m = usage[meter.key]
    if type(m) == 'table' then
      local percent = normalize_percent(m.percent)
      if percent then
        table.insert(parts, string.format('%s %d%%', meter.label, percent))
      end
    end
  end
  if #parts == 0 then
    return nil
  end
  return join_meters(parts)
end

--- Cached pill label for a provider, or nil when there is nothing to show.
---
--- Pure read: no fetch is started here, because this runs inside the title
--- builder, which is called on every redraw and must stay cheap.
--- @param provider string|nil Provider module name
--- @return string|nil label text (no surrounding spaces)
function M.label(provider)
  if not M.supported(provider) then
    return nil
  end
  local entry = cache[provider]
  return entry and entry.label or nil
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
  if not M.supported(provider) then
    return false
  end
  if inflight[provider] then
    return false
  end

  local spec = ENDPOINTS[provider]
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
    headers = {
      'Content-Type: application/json',
      'Authorization: Bearer ' .. api_key,
    },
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
    local label = previous and previous.label or nil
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
        local fresh = M.format(spec, payload)
        if fresh == nil then
          failed = true
          log.debug('quota: ' .. provider .. ' usage payload has no meters')
        else
          label = fresh
        end
      end
    end

    cache[provider] = { at = M._clock(), label = label }
    -- On failure the previous label survives (if there was one) so a single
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

