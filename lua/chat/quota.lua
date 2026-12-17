-- lua/chat/quota.lua
-- Subscription quota meters shown at the end of the prompt window title.
--
-- Some subscription providers publish the state of their rolling allowance
-- windows over HTTP. OpenCode Go is one: `GET /v1/usage` answers one meter per
-- limit (`rolling` for the 5-hour window, `weekly`, `monthly`), each carrying
-- a `status`, a whole-number `percent` and a `resetsAt`. The prompt window
-- title shows the two short windows as its own pill, after the cwd and the
-- integration pills:
--
--     ╭ opencode_go ╮──╭ glm-5.3 ╮──╭ ~/project ╮──╭ 5h 30% | 7d 50% ╮
--
-- The monthly meter is deliberately left out: the 5h window is 20% and the
-- weekly one 50% of that same monthly allowance, so the ceiling is a number
-- the reader already knows from the plan page while the two slices are what
-- actually stops a request.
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

--- Endpoints we know how to read, per provider.
---
--- `meters` is both the display order and the rename table: the response names
--- its windows after their length (`rolling`, `weekly`, `monthly`) while the
--- pill says `5h` / `7d`, which fits a badge and reads the way the provider's
--- own console writes it.
local ENDPOINTS = {
  opencode_go = {
    url = 'https://opencode.ai/inference/go/v1/usage',
    meters = {
      { key = 'rolling', label = '5h' },
      { key = 'weekly', label = '7d' },
    },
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

--- Turn a decoded `/v1/usage` payload into the pill label.
---
--- Every meter is optional: a response that omits one (or reports it without a
--- numeric `percent`) simply contributes no part, so a partial answer degrades
--- to a shorter pill instead of an error or an empty badge.
--- @param spec table endpoint spec (see ENDPOINTS)
--- @param payload any decoded JSON
--- @return string|nil label e.g. "5h 30% | 7d 50%", nil when nothing is readable
function M.format(spec, payload)
  if type(payload) ~= 'table' then
    return nil
  end
  local usage = payload.usage
  if type(usage) ~= 'table' then
    return nil
  end

  local parts = {}
  for _, meter in ipairs(spec.meters) do
    local m = usage[meter.key]
    if type(m) == 'table' and type(m.percent) == 'number' then
      local percent = math.floor(m.percent + 0.5)
      if percent < 0 then
        percent = 0
      elseif percent > 100 then
        percent = 100
      end
      table.insert(parts, string.format('%s %d%%', meter.label, percent))
    end
  end
  if #parts == 0 then
    return nil
  end
  return table.concat(parts, ' | ')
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

