local sessions = require('chat.sessions')
local queue = require('chat.queue')
local response = require('chat.http.response')
local config = require('chat.config')
local util = require('chat.util')
local log = require('chat.log')
local uv = vim.loop

local M = {}

local url_decode = response.url_decode

--------------------------------------------------
-- Helpers
--------------------------------------------------

--- Build session info object (shared by GET /sessions and GET /sessions/:id)
local function build_session_info(id, data)
  local messages = sessions.get_messages(id)
  local message_count = #messages
  local last_message = nil

  -- Use stored title first, fallback to auto-extract from first user message
  local title = sessions.get_session_title(id) or ''
  if title == '' and message_count > 0 then
    for _, msg in ipairs(messages) do
      if msg.role == 'user' then
        title = msg.content or ''
        if #title > 50 then
          title = util.utf8_truncate(title, 50) .. '...'
        end
        break
      end
    end
  end

  if message_count > 0 then
    local last = messages[message_count]
    local content = last.content or ''
    if #content > 100 then
      content = util.utf8_truncate(content, 100) .. '...'
    end
    last_message = {
      role = last.role,
      content = content,
      created = last.created,
    }
  end

  local total_tokens, prompt_tokens, completion_tokens, cached_tokens =
    sessions.get_total_tokens(id)

  return {
    id = id,
    title = title,
    cwd = data.cwd or vim.fn.getcwd(),
    provider = data.provider,
    model = data.model,
    reasoning_effort = sessions.get_session_reasoning_effort(id),
    -- `''` = follow `asr.engine`: a client renders that as "server default".
    asr_engine = sessions.get_session_asr_engine(id) or '',
    pin = sessions.get_session_pin(id),
    in_progress = sessions.is_in_progress(id) or queue.has_pending(id),
    message_count = message_count,
    last_message = last_message,
    usage = {
      total_tokens = total_tokens,
      prompt_tokens = prompt_tokens,
      completion_tokens = completion_tokens,
      cached_tokens = cached_tokens,
    },
    cleared_at = data.cleared_at,
  }
end

--- Parse JSON body, return (ok, obj). Sends 400 on failure.
local function parse_json_body(client, body, content_length)
  local ok, obj = pcall(vim.json.decode, body:sub(1, content_length))
  if not ok or type(obj) ~= 'table' then
    response.send_json(client, 400, { error = 'Invalid JSON body' })
    return false, nil
  end
  return true, obj
end

--- Ensure session exists. Sends 404 and returns false if not.
local function ensure_session_exists(client, session_id)
  if not sessions.exists(session_id) then
    response.send_json(client, 404, { error = 'Session not found' })
    return false
  end
  return true
end

--- Best effort: switch the session model to the provider's first
--- available model. No-op when the provider module is missing or its
--- model list is unavailable/empty (e.g. dynamic lists still loading).
--- @param session_id string The session identifier
--- @param provider_name string The provider name
local function set_first_available_model(session_id, provider_name)
  local models = require('chat.providers').available_models(provider_name)
  if #models > 0 then
    sessions.set_session_model(session_id, models[1])
  end
end

--- Levels the `/reasoning` skill accepts, mirrored here so that a typo comes
--- back as a 400 instead of a value every provider silently ignores.
local REASONING_LEVELS = { 'low', 'medium', 'high' }

--- Normalize a reasoning-effort value from a request body.
---
--- Returns `(true, level)` — where `level == ''` means "no level, let the
--- provider pick" — or `(false, error_message)` for a value no provider
--- understands. `null`, `''`, `off`, `none` and `default` all collapse to
--- `''`, matching the `/reasoning` skill: a provider with no reasoning knob and
--- a provider at its default would otherwise both look "configured".
---
--- @param value any Value decoded from the request body (may be vim.NIL)
--- @return boolean ok
--- @return string|nil level Normalized level, or the error message when ok is false
local function normalize_reasoning_level(value)
  -- JSON null decodes to vim.NIL in Neovim; normalize to Lua nil
  if value == vim.NIL then
    value = nil
  end
  if value == nil then
    return true, ''
  end
  if type(value) ~= 'string' then
    return false, 'reasoning_effort must be a string or null'
  end

  local level = vim.trim(value):lower()
  if level == '' or level == 'off' or level == 'none' or level == 'default' then
    return true, ''
  end
  if not vim.tbl_contains(REASONING_LEVELS, level) then
    return false, 'Unknown reasoning effort: ' .. level .. ' (use '
      .. table.concat(REASONING_LEVELS, ', ') .. ', or null to clear)'
  end
  return true, level
end

--- Read the reasoning-effort field of a request body.
---
--- `reasoning_effort` matches both the config key and the field providers send
--- in their requests; `effort` is accepted as an alias because it is the
--- shorter, easy-to-guess name.
--- @param obj table Decoded request body
--- @return any value
local function reasoning_field(obj)
  local value = obj.reasoning_effort
  if value == nil then
    value = obj.effort
  end
  return value
end

--- Validate an ASR engine name coming from a request.
---
--- The name is matched against `chat.asr.list()` - the file names of the
--- engines already installed - and is used as nothing but a table key: it
--- never becomes a path or part of an argv (`asr.engines.<name>` still comes
--- from the server's own config).
---
--- The shape check runs first, so a value carrying a slash or a space is
--- refused before it can even be looked up. Both failures answer the same
--- text on purpose: the caller learns which names exist either way.
---
--- @param value any Value decoded from the request body/query (may be vim.NIL)
--- @return string|nil name Trimmed name; `''` means "follow `asr.engine`"
--- @return string|nil err 400 message when the name is not usable
local function normalize_asr_engine(value)
  -- JSON null decodes to vim.NIL in Neovim; normalize to Lua nil
  if value == vim.NIL then
    value = nil
  end
  if value == nil then
    return ''
  end
  if type(value) ~= 'string' then
    return nil, 'asr_engine must be a string or null'
  end

  local name = vim.trim(value)
  if name == '' then
    return ''
  end

  local known = require('chat.asr').list()
  if not name:match('^[a-z0-9_]+$') or not vim.tbl_contains(known, name) then
    return nil, string.format(
      "Unknown ASR engine '%s' (available: %s)",
      name,
      table.concat(known, ', ')
    )
  end
  return name
end

--------------------------------------------------
-- Endpoint handlers
--------------------------------------------------

--- Read one query parameter out of a request path, URL-decoded.
---
--- Returns the first match so a duplicated parameter cannot be used to make
--- the handler read one value and the client another.
--- @param path string request target, e.g. `/session?id=x&before=3`
--- @param name string parameter name (no regex magic)
--- @return string|nil value
local function query_param(path, name)
  local value = path:match('[?&]' .. name .. '=([^&]*)')
  if value == nil then
    return nil
  end
  -- `url_decode` is built on `gsub`, which returns a second value (the
  -- substitution count). Returning the bare call would hand that count to a
  -- caller like `tonumber(x, base)`; the parentheses keep the function
  -- single-valued.
  return (url_decode(value))
end

--- GET /session?id=session_id: HTML preview (no auth required)
---
--- Only the newest page of the session is rendered (see
--- `chat.preview.generate_html`). `before=<index>` renders the page that
--- precedes an already rendered one as an HTML *fragment*, which is what the
--- page's "load earlier messages" button fetches; `X-Preview-Before` carries
--- the index the next request has to pass. `limit=<n>` overrides
--- `preview.page_size` for one request (`0` renders the whole session).
local function handle_session_preview(client, path)
  local session_id = query_param(path, 'id')
  if not session_id or session_id == '' then
    response.send_response(client, 400)
    return
  end

  local all_sessions = sessions.get()
  local session_data = all_sessions[session_id]

  if not session_data then
    response.send_response(client, 404)
    return
  end

  local opts = {}
  local before = tonumber(query_param(path, 'before'))
  if before then
    opts.before = before
  end
  local limit = tonumber(query_param(path, 'limit'))
  if limit then
    opts.limit = limit
  end

  local preview = require('chat.preview')

  -- `before` asks for one older page: answer with the bare cards, so the
  -- browser can prepend them without re-parsing a whole document.
  if opts.before then
    local html, meta = preview.generate_fragment(session_data, opts)
    response.send_raw(client, 200, 'text/html; charset=utf-8', html, {
      { 'X-Preview-Before', tostring(meta.first) },
    })
    return
  end

  local html = preview.generate_html(session_data, opts)
  response.send_raw(client, 200, 'text/html; charset=utf-8', html)
end

--- GET /sessions: list sessions with details
local function handle_list_sessions(client)
  local all_sessions = sessions.get()
  local session_list = {}
  for id, data in pairs(all_sessions) do
    table.insert(session_list, build_session_info(id, data))
  end
  response.send_json(client, 200, session_list)
end

--- GET /sessions/:id/raw: return raw cache content
local function handle_get_session_raw(client, path)
  local session_id = path:match('^/sessions/([^/]+)/raw$')
  session_id = url_decode(session_id)

  local cache_path = sessions.get_cache_path(session_id)
  if not cache_path then
    response.send_json(client, 404, { error = 'Session cache not found' })
    return
  end

  uv.fs_open(cache_path, 'r', 438, function(open_err, fd)
    if open_err or not fd then
      response.send_json(client, 500, { error = 'Failed to read cache' })
      return
    end
    uv.fs_fstat(fd, function(stat_err, stat)
      if stat_err or not stat then
        uv.fs_close(fd)
        response.send_json(client, 500, { error = 'Failed to read cache' })
        return
      end
      uv.fs_read(fd, stat.size, 0, function(read_err, data)
        uv.fs_close(fd)
        if read_err or not data then
          response.send_json(client, 500, { error = 'Failed to read cache' })
          return
        end
        response.send_raw(client, 200, 'application/json', data)
      end)
    end)
  end)
end

--- GET /sessions/:id: return single session info
local function handle_get_session(client, path)
  local session_id = path:match('^/sessions/([^/]+)$')
  if not session_id then
    response.send_response(client, 400)
    return
  end

  session_id = url_decode(session_id)

  local all_sessions = sessions.get()
  local session_data = all_sessions[session_id]

  if not session_data then
    response.send_json(client, 404, { error = 'Session not found' })
    return
  end

  response.send_json(client, 200, build_session_info(session_id, session_data))
end

--- GET /providers: list available providers and their models
local function handle_list_providers(client)
  local provider_list = require('chat.providers')
  local providers = {}
  for _, name in ipairs(provider_list.list()) do
    table.insert(providers, {
      name = name,
      -- Rendering only: `name` stays the value every client sends back to
      -- PUT /session/:id/provider, so a display name can never be mistaken
      -- for what has to be stored in a session.
      display_name = provider_list.display_name(name),
      models = provider_list.available_models(name),
    })
  end
  response.send_json(client, 200, providers)
end

--- GET /skills: list all registered skills
local function handle_list_skills(client)
  local skills = require('chat.skills').list()
  local result = {}
  for _, skill in ipairs(skills) do
    table.insert(result, {
      name = skill.name,
      description = skill.description or '',
      builtin = skill.builtin or false,
    })
  end
  response.send_json(client, 200, result)
end

--- Split the runtime log into lines, memoized on the raw buffer content so a
--- polling client that hits an unchanged buffer skips re-parsing it.
local log_lines_cache = { raw = nil, lines = {} }

local function read_log_lines()
  local raw = log.view_all() or ''
  if log_lines_cache.raw ~= raw then
    local lines = {}
    if raw ~= '' then
      for line in raw:gmatch('[^\n]+') do
        lines[#lines + 1] = line
      end
    end
    log_lines_cache.raw = raw
    log_lines_cache.lines = lines
  end
  return log_lines_cache.lines
end

--- GET /logs: return runtime log lines
--- Query: ?after=N (forward cursor: keep raw lines after N),
---        ?before=N (backward cursor: keep raw lines before N),
---        ?level=error|warn|info|debug (severity filter),
---        ?name=substr (filter by logger name substring),
---        ?tail=N (keep only the last N lines of the window: the page size)
---
--- Cursors are raw buffer line numbers, never timestamps or content hashes: log
--- lines carry only `[ HH:MM:SS:mmm ]` with no date, and repeated messages make
--- content matching ambiguous. Filters narrow what is returned but never move a
--- cursor, so a client polling `after=<next>` keeps advancing even when `level`
--- or `name` drops the lines in between.
---
--- Backward paging (scrolling up): the first request carries `tail=<page>` only
--- and reads `total` (every line the server holds) plus `prev` (where the next
--- older page starts). Every further request sends `before=<prev>` and prepends
--- the answer. `prev = 0` means line 1 is in the answer: nothing older is left.
---
--- A cursor past the end of the buffer (`after > total`, `before > total + 1`)
--- means the log was cleared or truncated under it: the answer restarts at the
--- buffer end and carries `reset = true`.
local function handle_get_logs(client, path)
  local query = path:match('^/logs%?(.*)$')

  local raw = read_log_lines()
  local total = #raw
  local reset = false

  -- The window is a raw line-number range [lo, hi]; the filters narrow it below
  -- while carrying the raw index, so every cursor stays a raw line number.
  local lo, hi = 1, total

  -- ?after=N : keep only the lines past the cursor
  local after = query and tonumber(query:match('after=(%d+)'))
  if after then
    if after > total then
      -- Buffer cleared or truncated under the cursor: start over.
      reset = true
      after = 0
    end
    lo = after + 1
  end

  -- ?before=N : keep only the lines before the cursor
  local before = query and tonumber(query:match('before=(%d+)'))
  if before then
    if before > total + 1 then
      -- The anchor fell off the top of a cleared or truncated buffer: answer
      -- with the newest page again.
      reset = true
      before = total + 1
    end
    if before - 1 < hi then
      hi = before - 1
    end
  end

  local entries = {}
  for i = lo, hi do
    entries[#entries + 1] = { idx = i, line = raw[i] }
  end

  -- ?level= : keep lines with severity >= requested (Error > Warn > Info > Debug)
  local level_param = query and query:match('level=([^&]+)') or ''
  if level_param ~= '' then
    local severity = { error = 3, warn = 2, info = 1, debug = 0 }
    local min_sev = severity[level_param:lower()]
    if not min_sev then
      response.send_json(client, 400, {
        error = 'Invalid level parameter, expected: error, warn, info or debug',
      })
      return
    end
    if min_sev > 0 then
      local sev_names = { Info = 1, Warn = 2, Error = 3, Debug = 0 }
      local filtered = {}
      for _, entry in ipairs(entries) do
        local sev = sev_names[entry.line:match('^%[[^%]]*%]%s*%[%s*(%a+)') or '']
        if sev and sev >= min_sev then
          filtered[#filtered + 1] = entry
        end
      end
      entries = filtered
    end
  end

  -- ?name= : keep lines whose logger name contains the given substring
  local name_param = query and query:match('name=([^&]+)')
  if name_param then
    name_param = url_decode(name_param)
    local filtered = {}
    for _, entry in ipairs(entries) do
      if entry.line:find(name_param, 1, true) then
        filtered[#filtered + 1] = entry
      end
    end
    entries = filtered
  end

  -- ?tail=N : keep only the last N lines (the page size, after the filters)
  local tail = query and tonumber(query:match('tail=(%d+)'))
  if tail and tail < #entries then
    entries = vim.list_slice(entries, #entries - tail + 1)
  end

  local lines = {}
  for _, entry in ipairs(entries) do
    lines[#lines + 1] = entry.line
  end

  -- Cursor for the next older page: the raw line this page starts at, or 0
  -- when the answer already reaches line 1 and nothing older can be fetched.
  local prev = 0
  if #entries > 0 and entries[1].idx > 1 then
    prev = entries[1].idx
  end

  local answer = {
    logs = lines,
    count = #lines,
    total = total,
    next = total,
    prev = prev,
  }
  if reset then
    answer.reset = true
  end
  response.send_json(client, 200, answer)
end

--- DELETE /logs: clear the runtime log
local function handle_clear_logs(client)
  log.clear()
  response.send_response(client, 204)
end

--- GET /usage-stats: per provider/model request & token statistics.
--- Query: ?since=<unix ts> | ?hours=N | ?days=N (window ending now;
---        that priority order). Without a query parameter, returns
---        all-time totals.
local function handle_get_usage_stats(client, path)
  local query = path:match('^/usage%-stats%?(.*)$')
  local usage_stats = require('chat.usage_stats')

  local result, window
  if not query or query == '' then
    result = usage_stats.total()
    window = 'total'
  else
    local since = query:match('since=(%d+)')
    local hours = query:match('hours=(%d+)')
    local days = query:match('days=(%d+)')
    if since then
      since = tonumber(since)
      result = usage_stats.range(since)
      window = 'since=' .. since
    elseif hours then
      hours = tonumber(hours)
      result = usage_stats.range(os.time() - hours * 3600)
      window = 'hours=' .. hours
    elseif days then
      days = tonumber(days)
      result = usage_stats.range(os.time() - days * 86400)
      window = 'days=' .. days
    else
      response.send_json(client, 400, {
        error = 'Invalid query parameters, expected: since, hours or days',
      })
      return
    end
  end

  response.send_json(client, 200, { window = window, stats = result })
end

--- DELETE /usage-stats: clear all usage statistics (total/hourly/daily layers)
local function handle_reset_usage_stats(client)
  require('chat.usage_stats').reset()
  response.send_response(client, 204)
end

--- GET /quota: account meters snapshot of the providers that declare one.
---
--- Query: ?provider=name  restrict the answer to one provider
---        ?refresh=true   skip the TTL and refetch now
---
--- A meter is either a usage window (`M.usage`, a percentage per rolling
--- allowance) or an account balance (`M.balance`, what is left to spend). One
--- endpoint serves both because they share the whole request rhythm - one TTL,
--- one in-flight guard, one snapshot shape - and because a client showing
--- "quota" for a provider shows whichever of the two that provider publishes.
--- The two fields stay separate (`meters` / `balance`) so a client picks a bar
--- or an amount per provider without guessing.
---
--- The answer is a snapshot, never a live count: `quota.refresh()` spawns the
--- fetch through `vim.system` and returns immediately, so the very first
--- request cannot have numbers yet. It reports `refreshing = true` without
--- `meters`/`balance`, and the client polls once more. Every provider is
--- refreshed with the plain (non-forced) call, so the 60s TTL and the
--- in-flight guard absorb repeated polling without hammering the upstream
--- endpoint.
local function handle_get_quota(client, path)
  local quota = require('chat.quota')
  local query = path:match('^/quota%?(.*)$')

  local force = query ~= nil and query:match('refresh=true') ~= nil
  local wanted = query and query:match('provider=([^&]+)')
  if wanted then
    wanted = url_decode(wanted)
  end

  local names = {}
  if wanted then
    names[1] = wanted
  else
    -- Same source as GET /providers: no second provider list to drift.
    for _, name in ipairs(require('chat.providers').list()) do
      if quota.supported(name) then
        names[#names + 1] = name
      end
    end
  end

  local providers = {}
  for _, name in ipairs(names) do
    if quota.supported(name) then
      quota.refresh(name, force)
      providers[name] = quota.snapshot(name)
    else
      -- Unknown provider, or one declaring neither kind of meter: 200 with
      -- `supported = false` rather than a 404, so a client hides the block
      -- instead of handling an error.
      providers[name] = { supported = false }
    end
  end

  response.send_json(client, 200, { providers = providers })
end

--- POST /session/new: create new session
local function handle_new_session(client, body, content_length)
  -- Parse the optional body first: an unknown provider or an unknown
  -- reasoning level has to be rejected before a session is created, otherwise
  -- a typo leaves a stranded session that would only fail (or silently
  -- ignore the level) later, at request time.
  local provider_name, model_name, effort_level = nil, nil, nil
  if content_length and content_length > 0 then
    local ok, obj = pcall(vim.json.decode, body:sub(1, content_length))
    if ok and type(obj) == 'table' then
      if obj.provider and type(obj.provider) == 'string' and obj.provider ~= '' then
        if not require('chat.providers').exists(obj.provider) then
          response.send_json(client, 400, {
            error = 'Unknown provider: ' .. obj.provider,
          })
          return
        end
        provider_name = obj.provider
      end
      if obj.model and type(obj.model) == 'string' and obj.model ~= '' then
        model_name = obj.model
      end
      local valid, level = normalize_reasoning_level(reasoning_field(obj))
      if not valid then
        response.send_json(client, 400, { error = level })
        return
      end
      -- '' means "no level chosen": keep the config default already copied
      -- into the new session instead of overwriting it with an empty string.
      if level ~= '' then
        effort_level = level
      end
    end
  end

  local new_id, err = sessions.new()
  if not new_id then
    response.send_json(client, 409, { error = err or 'Failed to create session' })
    return
  end

  if provider_name then
    sessions.set_session_provider(new_id, provider_name)
    if model_name then
      sessions.set_session_model(new_id, model_name)
    else
      -- Model omitted: auto-select the provider's first available model
      set_first_available_model(new_id, provider_name)
    end
  elseif model_name then
    sessions.set_session_model(new_id, model_name)
  end

  if effort_level then
    sessions.set_session_reasoning_effort(new_id, effort_level)
  end

  -- Get updated session data
  local all_sessions = sessions.get()
  local session_data = all_sessions[new_id]

  response.send_json(client, 200, {
    id = new_id,
    title = '',
    cwd = session_data.cwd or vim.fn.getcwd(),
    provider = session_data.provider,
    model = session_data.model,
    reasoning_effort = sessions.get_session_reasoning_effort(new_id),
    asr_engine = sessions.get_session_asr_engine(new_id) or '',
    in_progress = false,
    message_count = 0,
    last_message = nil,
    usage = {
      total_tokens = 0,
      prompt_tokens = 0,
      completion_tokens = 0,
      cached_tokens = 0,
    },
  })
end

--- DELETE /session/:id: delete session
local function handle_delete_session(client, path)
  local session_id = path:match('^/session/([^/]+)$')
  if not session_id then
    response.send_response(client, 400)
    return
  end

  session_id = url_decode(session_id)

  if not ensure_session_exists(client, session_id) then
    return
  end

  if sessions.is_in_progress(session_id) then
    response.send_json(client, 409, { error = 'Session is in progress' })
    return
  end

  local next_session = sessions.delete(session_id)

  -- If the deleted session was the current TUI session, switch to next
  -- (mirrors :Chat delete behavior)
  if next_session then
    local windows = require('chat.windows')
    if windows.is_open() then
      windows.open({ session = next_session })
    end
  end

  response.send_response(client, 204)
end

--------------------------------------------------
-- Trash (soft-deleted sessions)
--------------------------------------------------

--- Map a storage error message to an HTTP status.
---
--- `restore()` and `purge_trash()` return plain strings, so the mapping goes
--- by message: a missing entry is a 404, a live session still owning the id is
--- a 409 (the caller may retry after deleting that session), and anything else
--- means the trash file itself is unusable, i.e. a 400.
--- @param err string|nil Storage error message
--- @return number status HTTP status code
--- @return string message Error message to send back
local function trash_error_status(err)
  local message = tostring(err or 'Unknown trash error')
  if message:find('not found', 1, true) then
    return 404, message
  end
  if message:find('already exists', 1, true) then
    return 409, message
  end
  return 400, message
end

--- Build the API view of one trash entry.
---
--- `path` is deliberately replaced by the bare `file` name: it is an absolute
--- path on the machine running the server, which the caller neither needs
--- (restore and purge accept the file name) nor should be able to read from a
--- response payload.
--- @param entry table Entry from `sessions.list_trash()`
--- @return table info
local function build_trash_info(entry)
  return {
    id = entry.id,
    file = vim.fn.fnamemodify(entry.path, ':t'),
    deleted_at = entry.deleted_at,
    title = entry.title,
    preview = entry.preview,
    message_count = entry.message_count,
  }
end

--- GET /trash: list deleted sessions, newest deletion first
---
--- Shaped like `GET /sessions` -- a bare array of entries -- so a client that
--- already parses a session list needs no second envelope.
local function handle_list_trash(client)
  local entries = {}
  for _, entry in ipairs(sessions.list_trash()) do
    table.insert(entries, build_trash_info(entry))
  end
  response.send_json(client, 200, entries)
end

--- POST /trash/:target/restore: bring one deleted session back
---
--- `:target` is a session id (what `GET /trash` reports as `id`) or one of the
--- trash file names (`id.json`, `id~1.json` for a session that was deleted more
--- than once, reported as `file`).
---
--- The session is restored under its original id and loaded into memory, so it
--- shows up in `GET /sessions` right away. It is not pushed into the local
--- window: this request usually comes from a remote client, and switching the
--- user's UI is not this endpoint's job.
local function handle_restore_trash(client, path)
  local target = path:match('^/trash/([^/]+)/restore$')
  if not target then
    response.send_response(client, 400)
    return
  end

  target = url_decode(target)

  local id, err = sessions.restore(target)
  if not id then
    local status, message = trash_error_status(err)
    response.send_json(client, status, { error = message })
    return
  end

  response.send_json(client, 200, { id = id })
end

--- DELETE /trash/:target: purge one deleted session for good
---
--- Unlike `DELETE /session/{id}` this is **not** reversible: the trash file is
--- unlinked. That is why it lives under a different prefix.
local function handle_purge_trash(client, path)
  local target = path:match('^/trash/([^/]+)$')
  if not target then
    response.send_response(client, 400)
    return
  end

  target = url_decode(target)

  local ok, err = sessions.purge_trash(target)
  if not ok then
    local status, message = trash_error_status(err)
    response.send_json(client, status, { error = message })
    return
  end

  response.send_response(client, 204)
end

--- POST /session/:id/stop: stop generation
local function handle_stop_session(client, path)
  local session_id = path:match('^/session/([^/]+)/stop$')
  if not session_id then
    response.send_response(client, 400)
    return
  end

  session_id = url_decode(session_id)

  if not ensure_session_exists(client, session_id) then
    return
  end

  sessions.cancel_progress(session_id)
  response.send_response(client, 204)
end

--- POST /session/:id/clear: clear session messages
local function handle_clear_session(client, path)
  local session_id = path:match('^/session/([^/]+)/clear$')
  if not session_id then
    response.send_response(client, 400)
    return
  end

  session_id = url_decode(session_id)

  if not ensure_session_exists(client, session_id) then
    return
  end

  if sessions.is_in_progress(session_id) then
    response.send_json(client, 409, { error = 'Session is in progress' })
    return
  end

  local success = sessions.clear(session_id)
  if success then
    response.send_response(client, 204)
  else
    response.send_json(client, 500, { error = 'Failed to clear session' })
  end
end

--- PUT /session/:id/provider: set provider for session
local function handle_set_provider(client, path, body, content_length)
  local session_id = path:match('^/session/([^/]+)/provider$')
  if not session_id then
    response.send_response(client, 400)
    return
  end

  session_id = url_decode(session_id)

  if not ensure_session_exists(client, session_id) then
    return
  end

  local ok, obj = parse_json_body(client, body, content_length)
  if not ok then
    return
  end

  local provider = obj.provider
  if type(provider) ~= 'string' or provider == '' then
    response.send_json(client, 400, { error = 'Missing or invalid provider' })
    return
  end

  -- Turn a typo into a 400 instead of a silently broken session: an unknown
  -- provider module only fails later, inside chat.protocol.request, where the
  -- client sees nothing but a nil jobid.
  if not require('chat.providers').exists(provider) then
    response.send_json(client, 400, { error = 'Unknown provider: ' .. provider })
    return
  end

  -- set_session_provider refuses (returns nil) while the session is streaming.
  -- Reporting 204 anyway would tell the caller the switch succeeded when the
  -- session still points at the old provider.
  if not sessions.set_session_provider(session_id, provider) then
    response.send_json(client, 409, {
      error = 'Session is in progress, provider not changed',
    })
    return
  end

  -- Model is optional: use it when given, otherwise auto-select the
  -- provider's first available model
  local model = obj.model
  if type(model) == 'string' and model ~= '' then
    sessions.set_session_model(session_id, model)
  else
    set_first_available_model(session_id, provider)
  end
  response.send_response(client, 204)
end

--- PUT /session/:id/model: set model for session
local function handle_set_model(client, path, body, content_length)
  local session_id = path:match('^/session/([^/]+)/model$')
  if not session_id then
    response.send_response(client, 400)
    return
  end

  session_id = url_decode(session_id)

  if not ensure_session_exists(client, session_id) then
    return
  end

  local ok, obj = parse_json_body(client, body, content_length)
  if not ok then
    return
  end

  local model = obj.model
  if type(model) ~= 'string' or model == '' then
    response.send_json(client, 400, { error = 'Missing or invalid model' })
    return
  end

  -- set_session_model refuses (returns nil) while the session is streaming.
  -- Reporting 204 anyway would tell the caller the model changed when the
  -- session still points at the old one.
  if not sessions.set_session_model(session_id, model) then
    response.send_json(client, 409, {
      error = 'Session is in progress, model not changed',
    })
    return
  end
  response.send_response(client, 204)
end

--- PUT /session/:id/reasoning: set reasoning effort for session
---
--- Body: { "reasoning_effort": "high" } (or `"effort"`), `low|medium|high`.
--- An empty string (or JSON null) clears the level, so the provider falls back
--- to its own default thinking depth.
---
--- Only the portable levels are accepted, same as the `/reasoning` skill:
--- provider-specific dialects exist, but a level no provider understands would
--- sit in the session forever while every request quietly ignored it.
local function handle_set_reasoning_effort(client, path, body, content_length)
  local session_id = path:match('^/session/([^/]+)/reasoning$')
  if not session_id then
    response.send_response(client, 400)
    return
  end

  session_id = url_decode(session_id)

  if not ensure_session_exists(client, session_id) then
    return
  end

  local ok, obj = parse_json_body(client, body, content_length)
  if not ok then
    return
  end

  local valid, level = normalize_reasoning_level(reasoning_field(obj))
  if not valid then
    response.send_json(client, 400, { error = level })
    return
  end

  -- set_session_reasoning_effort refuses (returns nil) while the session is
  -- streaming. Answering 204 anyway would report a write that never happened.
  if not sessions.set_session_reasoning_effort(session_id, level) then
    response.send_json(client, 409, {
      error = 'Session is in progress, reasoning effort not changed',
    })
    return
  end

  response.send_response(client, 204)
end

--- GET /session/:id/asr: the session's ASR engine.
---
--- `asr_engine` is `''` when the session did not choose one, which a client
--- renders as "follow the server default" (`GET /asr` reports that default).
local function handle_get_session_asr(client, path)
  local session_id = path:match('^/session/([^/]+)/asr$')
  if not session_id then
    response.send_response(client, 400)
    return
  end

  session_id = url_decode(session_id)

  if not ensure_session_exists(client, session_id) then
    return
  end

  response.send_json(client, 200, {
    asr_engine = sessions.get_session_asr_engine(session_id) or '',
  })
end

--- PUT /session/:id/asr: set the ASR engine of a session.
---
--- Body: { "asr_engine": "baidu" }. JSON null, `""` or an omitted field clears
--- it, so the session follows `asr.engine` again.
---
--- The name is validated against `chat.asr.list()` exactly like `?engine=`
--- (`normalize_asr_engine`), so a typo answers the same 400 with the list of
--- installed engines instead of sitting in the session where the next upload
--- would fail.
---
--- No 409 here on purpose: the ASR engine only selects the recognizer when
--- audio is uploaded, it never touches an in-flight generation request, so a
--- session that is streaming may change it.
local function handle_set_session_asr(client, path, body, content_length)
  local session_id = path:match('^/session/([^/]+)/asr$')
  if not session_id then
    response.send_response(client, 400)
    return
  end

  session_id = url_decode(session_id)

  if not ensure_session_exists(client, session_id) then
    return
  end

  local ok, obj = parse_json_body(client, body, content_length)
  if not ok then
    return
  end

  local name, name_err = normalize_asr_engine(obj.asr_engine)
  if not name then
    response.send_json(client, 400, { error = name_err })
    return
  end

  if not sessions.set_session_asr_engine(session_id, name) then
    response.send_json(client, 404, { error = 'Session not found' })
    return
  end

  response.send_response(client, 204)
end

--- PUT /session/:id/cwd: set working directory for session
local function handle_set_cwd(client, path, body, content_length)
  local session_id = path:match('^/session/([^/]+)/cwd$')
  if not session_id then
    response.send_response(client, 400)
    return
  end

  session_id = url_decode(session_id)

  if not ensure_session_exists(client, session_id) then
    return
  end

  local ok, obj = parse_json_body(client, body, content_length)
  if not ok then
    return
  end

  local cwd = obj.cwd
  if type(cwd) ~= 'string' or cwd == '' then
    response.send_json(client, 400, { error = 'Missing or invalid cwd' })
    return
  end

  cwd = vim.fs.normalize(cwd)
  sessions.change_cwd(session_id, cwd)
  response.send_response(client, 204)
end

--- GET /session/:id/upload-dir: get upload directory for session
local function handle_get_upload_dir(client, path)
  local session_id = path:match('^/session/([^/]+)/upload%-dir$')
  if not session_id then
    response.send_response(client, 400)
    return
  end

  session_id = url_decode(session_id)

  if not ensure_session_exists(client, session_id) then
    return
  end

  local upload_dir = sessions.get_upload_dir(session_id)
  response.send_json(client, 200, { upload_dir = upload_dir })
end

--- PUT /session/:id/upload-dir: set upload directory for session
--- Body: { "upload_dir": "/path/to/dir" } or { "upload_dir": null } to reset
local function handle_set_upload_dir(client, path, body, content_length)
  local session_id = path:match('^/session/([^/]+)/upload%-dir$')
  if not session_id then
    response.send_response(client, 400)
    return
  end

  session_id = url_decode(session_id)

  if not ensure_session_exists(client, session_id) then
    return
  end

  local ok, obj = parse_json_body(client, body, content_length)
  if not ok then
    return
  end

  local upload_dir = obj.upload_dir
  -- JSON null decodes to vim.NIL in Neovim; normalize to Lua nil
  if upload_dir == vim.NIL then
    upload_dir = nil
  end
  if upload_dir == nil or (type(upload_dir) == 'string' and upload_dir == '') then
    -- Reset to default (use cwd)
    sessions.set_upload_dir(session_id, nil)
    response.send_response(client, 204)
    return
  end

  if type(upload_dir) ~= 'string' then
    response.send_json(client, 400, { error = 'Invalid upload_dir (must be string or null)' })
    return
  end

  -- 1. Must be absolute path
  local is_abs = upload_dir:sub(1, 1) == '/'
    or upload_dir:match('^%a:[/\\]')
    or upload_dir:match('^[/\\][/\\]')
  if not is_abs then
    response.send_json(client, 400, {
      error = 'upload_dir must be an absolute path: ' .. upload_dir,
    })
    return
  end

  local normalized = vim.fs.normalize(upload_dir)

  -- 2. Must be within the session's allowed paths
  if not util.is_allowed_path(normalized, session_id) then
    response.send_json(client, 400, {
      error = 'upload_dir is not in allowed_path: ' .. normalized,
    })
    return
  end

  -- 3. Must be within session cwd
  local session_cwd = sessions.getcwd(session_id)
  if session_cwd then
    local norm_cwd = vim.fs.normalize(session_cwd)
    if not norm_cwd:match('[/\\]$') then
      norm_cwd = norm_cwd .. '/'
    end
    local norm_dir = normalized
    if not norm_dir:match('[/\\]$') then
      norm_dir = norm_dir .. '/'
    end
    if not vim.startswith(norm_dir, norm_cwd) then
      response.send_json(client, 400, {
        error = 'upload_dir must be within session cwd: ' .. norm_cwd,
      })
      return
    end
  end

  -- Validate directory exists
  if vim.fn.isdirectory(normalized) ~= 1 then
    response.send_json(client, 400, { error = 'Directory does not exist: ' .. normalized })
    return
  end

  sessions.set_upload_dir(session_id, normalized)
  response.send_response(client, 204)
end

--- PUT /session/:id/pin: set pin status for session
local function handle_set_pin(client, path, body, content_length)
  local session_id = path:match('^/session/([^/]+)/pin$')
  if not session_id then
    response.send_response(client, 400)
    return
  end

  session_id = url_decode(session_id)

  if not ensure_session_exists(client, session_id) then
    return
  end

  local ok, obj = parse_json_body(client, body, content_length)
  if not ok then
    return
  end

  local pin = obj.pin
  if type(pin) ~= 'boolean' then
    response.send_json(client, 400, { error = 'Missing or invalid pin value' })
    return
  end

  sessions.set_session_pin(session_id, pin)
  response.send_response(client, 204)
end

--- PUT /session/:id/title: set title for session
local function handle_set_title(client, path, body, content_length)
  local session_id = path:match('^/session/([^/]+)/title$')
  if not session_id then
    response.send_response(client, 400)
    return
  end

  session_id = url_decode(session_id)

  if not ensure_session_exists(client, session_id) then
    return
  end

  local ok, obj = parse_json_body(client, body, content_length)
  if not ok then
    return
  end

  local title = obj.title
  if type(title) ~= 'string' then
    response.send_json(client, 400, { error = 'Missing or invalid title value' })
    return
  end

  -- The skill /title stays silent for HTTP callers and never appends a
  -- receipt, so the client has to learn the outcome from this response.
  -- set_session_title returns false when the session vanished or the title
  -- is invalid; answering 204 anyway would report a write that never happened.
  if not sessions.set_session_title(session_id, title) then
    response.send_json(client, 409, { error = 'Session title not changed' })
    return
  end
  response.send_response(client, 204)
end

--- POST /session/:id/retry: retry last message
local function handle_retry_session(client, path)
  local session_id = path:match('^/session/([^/]+)/retry$')
  if not session_id then
    response.send_response(client, 400)
    return
  end

  session_id = url_decode(session_id)

  if not ensure_session_exists(client, session_id) then
    return
  end

  if sessions.is_in_progress(session_id) then
    response.send_json(client, 409, { error = 'Session is in progress' })
    return
  end

  local jobid = sessions.retry(session_id)
  if not jobid then
    response.send_json(client, 400, { error = 'Retry failed' })
    return
  end

  response.send_response(client, 204)
end

--- DELETE /session/:id/messages/:index: delete a specific message
local function handle_delete_message(client, path)
  local session_id, index_str = path:match('^/session/([^/]+)/messages/(%d+)$')
  if not session_id then
    response.send_response(client, 400)
    return
  end

  session_id = url_decode(session_id)

  if not ensure_session_exists(client, session_id) then
    return
  end

  if sessions.is_in_progress(session_id) then
    response.send_json(client, 409, { error = 'Session is in progress' })
    return
  end

  local index = tonumber(index_str)
  local success = sessions.delete_message(session_id, index)
  if not success then
    response.send_json(client, 400, { error = 'Message index out of range' })
    return
  end

  require('chat.sessions.storage').write_cache(session_id)

  -- Update UI if this is the current window session
  local windows = require('chat.windows')
  if session_id == windows.current_session() then
    local result_win = require('chat.windows.result')
    if result_win.is_buf_valid() then
      result_win.render(session_id)
    end
  end

  response.send_response(client, 204)
end

--- GET /messages?session=session_id&since=index: return message list
local function handle_get_messages(client, path)
  local session_id = path:match('session=([^&]+)')
  if not session_id then
    response.send_response(client, 400)
    return
  end

  session_id = url_decode(session_id)

  if not sessions.exists(session_id) then
    response.send_response(client, 404)
    return
  end

  local messages = sessions.get_messages(session_id)

  -- Support since parameter (1-indexed, returns messages[since..#messages])
  local since = path:match('since=(%d+)')
  if since then
    since = tonumber(since)
    if since and since >= 1 and since <= #messages then
      messages = vim.list_slice(messages, since)
    elseif since and since > #messages then
      messages = {} -- Return empty if since is beyond range
    end
  end

  response.send_json(client, 200, messages)
end

--- GET /session/:id/search?q=query: search session messages, returning
--- { count, indices }.
local function handle_search(client, path)
  local session_id, query = path:match('^/session/([^/]+)/search%?(.*)$')
  if not session_id then
    response.send_response(client, 400)
    return
  end

  session_id = url_decode(session_id)

  if not ensure_session_exists(client, session_id) then
    return
  end

  local q = query:match('q=([^&]+)')
  if not q then
    response.send_json(client, 400, { error = 'Missing q parameter' })
    return
  end

  q = url_decode(q)
  if q == '' then
    response.send_json(client, 400, { error = 'Missing search query' })
    return
  end

  response.send_json(client, 200, sessions.search_messages(session_id, q))
end

--- Map an image validation failure code onto an HTTP status.
--- @param code string|nil Failure code from chat.protocol.images
--- @return integer status
local function image_error_status(code)
  if code == 'not_allowed' then
    return 403
  elseif code == 'too_large' then
    return 413
  end
  return 400
end

--- Map an upload/file path failure code onto an HTTP status.
--- @param code string|nil Failure code from chat.protocol.images.resolve_upload_path
--- @return integer status
local function upload_path_status(code)
  if code == 'invalid' then
    return 400
  end
  return 403
end

--- POST /: push message to session (existing behavior)
---
--- `images` is an optional array of references (`{ "path": "shots/err.png" }`
--- or a bare path string). Only the reference is queued; the file is read and
--- base64-encoded when the request body is built, so the history and the cache
--- file stay small. Upload the picture first with
--- `POST /session/:id/upload?path=...`.
local function handle_push_message(client, body, content_length)
  local ok, obj = pcall(vim.json.decode, body:sub(1, content_length))
  if not ok or type(obj) ~= 'table' then
    response.send_response(client, 400)
    return
  end

  local session = obj.session
  local content = obj.content
  local raw_images = obj.images

  if type(session) ~= 'string' then
    response.send_response(client, 400)
    return
  end

  -- `images` is optional; when present it must be a list of references.
  local images = nil
  if raw_images ~= nil and raw_images ~= vim.NIL then
    if type(raw_images) ~= 'table' then
      response.send_json(client, 400, {
        error = 'images must be an array of references',
      })
      return
    end
    images = {}
    for _, entry in ipairs(raw_images) do
      if type(entry) == 'string' then
        images[#images + 1] = { path = entry }
      elseif type(entry) == 'table' and type(entry.path) == 'string' then
        images[#images + 1] = {
          path = entry.path,
          media_type = type(entry.media_type) == 'string'
              and entry.media_type
            or nil,
        }
      else
        response.send_json(client, 400, {
          error = 'each image needs a string path',
        })
        return
      end
    end
    if #images == 0 then
      images = nil
    end
  end

  -- Content may be omitted for a picture-only turn, but one of the two has to
  -- carry something: a request with neither is a mistake, not an empty turn.
  if content == vim.NIL then
    content = nil
  end
  if content == nil then
    content = ''
  end
  if type(content) ~= 'string' then
    response.send_response(client, 400)
    return
  end
  if content == '' and not images then
    response.send_response(client, 400)
    return
  end

  -- Validate the references now so the caller gets a real status code instead
  -- of a request that is queued and then fails after the reply was already
  -- sent (202/204 gives the client nothing to react to).
  if images then
    local ok_images, image_mod = pcall(require, 'chat.protocol.images')
    if not ok_images then
      response.send_json(client, 500, { error = 'Image support unavailable' })
      return
    end
    local cwd = sessions.getcwd(session)
    local validated, err, code = image_mod.validate_messages(
      { { images = images } },
      cwd,
      session
    )
    if not validated then
      response.send_json(client, image_error_status(code), {
        error = err or 'Invalid image reference',
      })
      return
    end
  end

  require('chat.queue').push(session, {
    content = content,
    images = images,
    origin = 'http',
  })
  response.send_response(client, 204)
end

--- Resolve a request's `?path=` (or `X-Filename` header) through the shared
--- upload-area gate. Sends the failure response itself and returns nil.
--- @param client table uv tcp handle
--- @param session_id string
--- @param query string|nil Raw query string after the endpoint name
--- @param headers table Lowercased request headers
--- @return string|nil full_path Normalized absolute path, or nil on rejection
--- @return string|nil rel The relative path as supplied by the caller
local function resolve_request_file(client, session_id, query, headers)
  local image_mod = require('chat.protocol.images')

  local file_path = nil
  if query then
    file_path = query:match('path=([^&]+)')
    if file_path then
      file_path = url_decode(file_path)
    end
  end
  -- Fallback to X-Filename header (upload only; reading takes ?path=)
  if not file_path or file_path == '' then
    file_path = headers and headers['x-filename'] or nil
  end

  local full_path, err, code = image_mod.resolve_upload_path(session_id, file_path)
  if not full_path then
    response.send_json(client, upload_path_status(code), { error = err })
    return nil, nil
  end
  return full_path, file_path
end

--- POST /session/:id/upload: upload file to session upload_dir (or cwd as fallback)
--- Query: ?path=relative/path/to/file.png
--- Or use X-Filename header for the file path
--- Body: raw file content (binary safe)
local function handle_upload_file(client, path, headers, body, content_length)
  -- Extract session ID and optional query string
  local session_id, query = path:match('^/session/([^/]+)/upload%?(.*)$')
  if not session_id then
    session_id = path:match('^/session/([^/]+)/upload$')
    if not session_id then
      response.send_response(client, 400)
      return
    end
  end

  session_id = url_decode(session_id)

  if not ensure_session_exists(client, session_id) then
    return
  end

  local full_path, file_path = resolve_request_file(client, session_id, query, headers)
  if not full_path then
    return
  end

  -- Create parent directories if needed
  local parent_dir = vim.fs.dirname(full_path)
  vim.fn.mkdir(parent_dir, 'p')

  -- Write the file (binary-safe, only content_length bytes)
  local file_data = body:sub(1, content_length)
  local fd, err = io.open(full_path, 'wb')
  if not fd then
    response.send_json(client, 500, { error = 'Failed to write file: ' .. (err or 'unknown') })
    return
  end
  fd:write(file_data)
  fd:close()

  response.send_json(client, 200, {
    path = file_path,
    full_path = full_path,
    size = #file_data,
  })
end

--- GET /session/:id/file?path=relative/path.png: read back an uploaded file.
---
--- The counterpart of `POST /session/:id/upload`: same directory, same path
--- gate (`images.resolve_upload_path`), same `image.max_bytes` ceiling. A
--- client that rendered `message.images` from `GET /messages` can fetch the
--- bytes here instead of the reference only.
---
--- Extra headers: `ETag: "<mtime>-<size>"` and `Last-Modified: <mtime>`, so a
--- client caches by ETag and notices a replaced file (new mtime/size). No
--- `Cache-Control`: the response is authenticated private content, the
--- client's own cache policy decides how long to keep it.
local function handle_get_file(client, path)
  local session_id, query = path:match('^/session/([^/]+)/file%?(.*)$')
  if not session_id then
    session_id = path:match('^/session/([^/]+)/file$')
    query = nil
  end
  if not session_id then
    response.send_response(client, 400)
    return
  end

  session_id = url_decode(session_id)

  if not ensure_session_exists(client, session_id) then
    return
  end

  local full_path, _ = resolve_request_file(client, session_id, query, nil)
  if not full_path then
    return
  end

  local image_mod = require('chat.protocol.images')
  local max_bytes = image_mod.max_bytes()
  local uv_loop = vim.uv or vim.loop
  local stat = uv_loop.fs_stat(full_path)
  if not stat or stat.type ~= 'file' then
    response.send_json(client, 404, { error = 'File not found: ' .. full_path })
    return
  end
  if stat.size > max_bytes then
    response.send_json(client, 413, {
      error = string.format(
        'File too large: %d bytes (limit %d)',
        stat.size,
        max_bytes
      ),
    })
    return
  end

  local fd, open_err = io.open(full_path, 'rb')
  if not fd then
    response.send_json(client, 500, {
      error = 'Failed to read file: ' .. (open_err or 'unknown'),
    })
    return
  end
  local data = fd:read('*a')
  fd:close()
  if not data then
    response.send_json(client, 500, { error = 'Failed to read file' })
    return
  end

  -- Extension decides Content-Type; unknown extensions fall back to
  -- application/octet-stream so a non-image upload still round-trips.
  local content_type = image_mod.media_type(full_path)
    or 'application/octet-stream'
  local mtime = stat.mtime and stat.mtime.sec or 0
  local headers = {
    { 'ETag', string.format('"%d-%d"', mtime, stat.size) },
    { 'Last-Modified', os.date('!%a, %d %b %Y %H:%M:%S GMT', mtime) },
  }
  response.send_raw(client, 200, content_type, data, headers)
end

--------------------------------------------------
-- WeChat (Weixin) routes
--------------------------------------------------

--- GET /weixin/login/status: poll WeChat login status
--- First call auto-starts the login flow (get QR + poll).
--- Subsequent calls return current state.
--- States: nil/init -> wait -> scaned -> confirmed -> connected
--- When confirmed, response includes bot_token, account_id, etc.
--- When connected, credentials are valid and polling is active.
local function handle_weixin_login_status(client)
  local Login = require('chat.integrations.weixin.login')
  local State = require('chat.integrations.weixin.state')

  -- 1. Already logged in with valid credentials
  if State.has_credentials() then
    local creds = State.get_credentials()
    response.send_json(client, 200, {
      status = 'connected',
      message = '✅ 微信已登录',
      account_id = creds.account_id,
      is_running = State.is_running(),
    })
    return
  end

  -- 2. Login was confirmed but credentials are gone (session expired),
  --    clear stale login state
  local state = Login.get_state()
  if state.status == 'confirmed' then
    Login.clear()
    state = Login.get_state()
  end

  -- 3. No active login flow, or previous one expired -> start new one
  if not state.status or not state.is_fresh then
    local Api = require('chat.integrations.weixin.api')

    local jobid = Login.start_login_flow({
      skip_display = true,
      on_success = function(result)
        -- Persist credentials to state file
        State.set_credentials(result)
        State.save()
        -- Update live API config
        Api.set_credentials(
          result.bot_token,
          result.account_id,
          result.base_url
        )
        log.info('[Weixin] Login flow completed, credentials saved')

        -- Reconnect to restart long-polling with new credentials
        local Weixin = require('chat.integrations.weixin')
        Weixin.reconnect()
      end,
    })

    if not jobid or jobid <= 0 then
      response.send_json(client, 500, {
        error = 'Failed to start login flow',
      })
      return
    end

    -- Return init status, client should poll again
    response.send_json(client, 200, {
      status = 'init',
      message = 'Login flow started, poll again for QR code',
    })
    return
  end

  -- 4. Return current login state (wait / scaned)
  response.send_json(client, 200, state)
end

--- DELETE /weixin/credentials: logout and clear all WeChat credentials
--- Stops polling, clears state file, clears API config, clears login state.
--- After this, the client must re-login via GET /weixin/login/status.
local function handle_weixin_logout(client)
  local Weixin = require('chat.integrations.weixin')
  local State = require('chat.integrations.weixin.state')
  local Login = require('chat.integrations.weixin.login')

  -- Check if there was anything to logout from
  local had_credentials = State.has_credentials()

  -- Weixin.logout() does: disconnect + State.clear() + Api.clear_credentials()
  Weixin.logout()

  -- Also clear login flow state (QR polling etc.)
  Login.clear()

  log.info('[Weixin] Logout via HTTP API, credentials cleared')

  response.send_json(client, 200, {
    status = 'logged_out',
    message = '✅ 微信已退出登录',
    had_credentials = had_credentials,
  })
end

--------------------------------------------------
-- Lark (user authorization) routes
--------------------------------------------------

--- GET /lark/login/status: poll the Lark user-authorization flow.
---
--- Mirrors GET /weixin/login/status: the first call starts a flow, later
--- calls return its current state. The difference is that Lark consent
--- happens on the Feishu site, so the flow hands back an `authorize_url`
--- instead of a QR image, and the code from the redirect is submitted
--- through POST /lark/login/code.
---
--- States: config_error -> wait -> exchanging -> confirmed
---                                         \-> failed (retryable)
--- `connected` answers directly when a user token is already stored.
local function handle_lark_login_status(client)
  local Login = require('chat.integrations.lark.login')
  local UserAuth = require('chat.integrations.lark.user_auth')

  -- 1. Authorization already stored: report it, do not start a new flow.
  local info = UserAuth.status()
  if info.authorized then
    response.send_json(client, 200, {
      status = 'connected',
      message = '✅ Lark 用户授权已存在',
      has_access_token = info.has_access_token,
      expires_in = info.expires_in,
      refresh_expires_in = info.refresh_expires_in,
      scope = info.scope,
      path = info.path,
    })
    return
  end

  -- 2. Login was confirmed but the token file is gone (deleted by hand, or
  --    cleared behind our back): drop the stale flow state so a fresh one
  --    starts instead of answering `confirmed` with nothing stored.
  local state = Login.get_state()
  if state.status == 'confirmed' then
    Login.clear()
    state = Login.get_state()
  end

  -- 3. A flow is active and its authorize URL is still fresh: report it.
  if state.status and state.is_fresh and state.status ~= 'failed' then
    response.send_json(client, 200, state)
    return
  end

  -- 4. Start a fresh flow (no flow yet, expired, or the previous one failed).
  local started, err = Login.start_login_flow()
  if not started then
    response.send_json(client, 200, {
      status = 'config_error',
      error = err or 'cannot build the authorize URL',
    })
    return
  end

  response.send_json(client, 200, started)
end

--- POST /lark/login/code: submit the code copied from the redirect URL.
---
--- Body: { "code": "...", "redirect_uri": "..." } — `code` may also be the
--- whole pasted redirect URL; `redirect_uri` is optional and only needed when
--- it differs from `integrations.lark.user.redirect_uri`.
---
--- Answers 202 while the token request is in flight: poll
--- GET /lark/login/status for the outcome.
local function handle_lark_login_code(client, body, content_length)
  local Login = require('chat.integrations.lark.login')

  local ok, obj = parse_json_body(client, body, content_length)
  if not ok then
    return
  end

  local code = obj.code
  if type(code) ~= 'string' or code == '' then
    response.send_json(client, 400, { error = 'Missing or invalid code' })
    return
  end

  local started, err = Login.submit_code(code, function(cb_ok, cb_err)
    -- The outcome is read by the next status poll; nothing to send back on
    -- this request, which has already been answered.
    if cb_ok then
      log.info('[Lark] User authorization stored via HTTP API')
    else
      log.error(
        '[Lark] User authorization failed via HTTP API: '
          .. (cb_err or 'unknown')
      )
    end
  end)

  if not started then
    response.send_json(client, 400, {
      error = err or 'failed to start the token exchange',
    })
    return
  end

  response.send_json(client, 202, {
    status = 'exchanging',
    message = 'Code received, poll /lark/login/status for the result',
  })
end

--- DELETE /lark/credentials: forget the stored Lark user authorization.
local function handle_lark_logout(client)
  local UserAuth = require('chat.integrations.lark.user_auth')
  local Login = require('chat.integrations.lark.login')

  local had_credentials = UserAuth.status().authorized

  -- user_auth.logout() clears the token file, drops the cache and the
  -- in-flight refresh queue.
  UserAuth.logout()
  Login.clear()

  log.info('[Lark] Logout via HTTP API, user authorization cleared')

  response.send_json(client, 200, {
    status = 'logged_out',
    message = '✅ 飞书用户授权已清除',
    had_credentials = had_credentials,
  })
end

--------------------------------------------------
-- Bridge (integrations) routes
--------------------------------------------------

--- PUT /session/:id/bridge/:platform: bridge an integration to a session
local function handle_bridge_session(client, path)
  local session_id, platform = path:match('^/session/([^/]+)/bridge/([^/]+)$')
  if not session_id or not platform then
    response.send_response(client, 400)
    return
  end

  session_id = url_decode(session_id)

  if not ensure_session_exists(client, session_id) then
    return
  end

  local ims = require('chat.integrations')
  local ok = ims.set_session(platform, session_id)
  if ok == false then
    response.send_json(client, 400, {
      error = 'Unknown integration: ' .. platform,
      available = ims.list_platforms(),
    })
    return
  elseif ok == nil then
    -- No session to bind: `set_session` returns nil, not false, so this must
    -- not be reported as an unknown platform.
    response.send_json(client, 400, { error = 'No session to bridge' })
    return
  end

  response.send_json(client, 200, { session = session_id, bridge = platform })
end

--- DELETE /session/:id/bridge/:platform: unbridge a specific integration from a session
--- DELETE /session/:id/bridge: unbridge all integrations from a session
local function handle_unbridge_session(client, path)
  local session_id, platform = path:match('^/session/([^/]+)/bridge/([^/]+)$')
  if not session_id then
    session_id = path:match('^/session/([^/]+)/bridge$')
    if not session_id then
      response.send_response(client, 400)
      return
    end
  end

  session_id = url_decode(session_id)

  if not ensure_session_exists(client, session_id) then
    return
  end

  local ims = require('chat.integrations')

  if platform then
    local result = ims.unbridge_session(session_id, platform)
    if result == false then
      response.send_json(client, 400, {
        error = 'Unknown integration: ' .. platform,
        available = ims.list_platforms(),
      })
      return
    elseif result == nil then
      response.send_json(client, 404, {
        error = 'Integration not bound to this session: ' .. platform,
      })
      return
    end
  else
    ims.unbridge_session(session_id)
  end

  response.send_response(client, 204)
end

--- GET /session/:id/bridge: list bridged integrations for a session
local function handle_get_bridges(client, path)
  local session_id = path:match('^/session/([^/]+)/bridge$')
  if not session_id then
    response.send_response(client, 400)
    return
  end

  session_id = url_decode(session_id)

  if not ensure_session_exists(client, session_id) then
    return
  end

  local ims = require('chat.integrations')
  local bridges = ims.get_integrations(session_id)
  response.send_json(client, 200, { bridges = bridges })
end

--------------------------------------------------
-- Server-Sent Events (live stream of unfinished messages)
--------------------------------------------------

--- Start an SSE stream and greet the subscriber with the current snapshot.
---
--- Headers go out first, so the client can render its UI immediately; a
--- rejection must therefore be decided *before* `start_stream` (a 503 with a
--- JSON body), because once the headers are sent the status is fixed.
--- @param client table uv tcp handle
--- @param session string|nil single-session filter
local function open_stream(client, session)
  local sse = require('chat.http.sse')

  local ok, err = sse.can_subscribe()
  if not ok then
    response.send_json(client, 503, { error = err })
    return
  end

  if not response.start_stream(client) then
    return
  end

  local sub, sub_err = sse.subscribe(client, { session = session })
  if not sub then
    -- The connection is already a stream at this point: terminate the
    -- chunked body so the client sees a clean EOF instead of a hang.
    log.warn('[http] SSE subscribe failed: ' .. tostring(sub_err))
    response.end_stream(client)
    return
  end

  sse.hello(sub)
end

--- GET /stream: stream the unfinished output of every in-progress session.
---
--- Optional `?session=id` narrows the stream to one session, matching the
--- session-scoped route without a second URL shape.
local function handle_stream(client, path)
  local session
  local query = path:match('^/stream%?(.*)$')
  if query then
    local wanted = query:match('session=([^&]+)')
    if wanted then
      session = url_decode(wanted)
    end
  end
  open_stream(client, session)
end

--- GET /sessions/:id/stream: stream the unfinished output of one session.
local function handle_session_stream(client, path)
  local session_id = path:match('^/sessions/([^/]+)/stream$')
  if not session_id then
    response.send_response(client, 400)
    return
  end

  session_id = url_decode(session_id)

  if not ensure_session_exists(client, session_id) then
    return
  end

  open_stream(client, session_id)
end

--------------------------------------------------
-- Speech recognition (ASR)
--------------------------------------------------

--- Content-Type values `POST /asr` accepts as a WAV container.
---
--- `audio/wav` is what the contract promises; the other spellings are the
--- ones real recorders and HTTP clients emit for the same container.
local WAV_CONTENT_TYPES = {
  ['audio/wav'] = true,
  ['audio/x-wav'] = true,
  ['audio/wave'] = true,
  ['audio/vnd.wave'] = true,
  ['audio/x-pn-wav'] = true,
}

--- Media type of a Content-Type header: parameters dropped, lowercased.
--- @param value string|nil
--- @return string '' when the header is missing or empty
local function media_type_of(value)
  if type(value) ~= 'string' then
    return ''
  end
  local media_type = value:match('^%s*([^;]*)') or ''
  return vim.trim(media_type):lower()
end

--- Temp path for one uploaded audio file.
---
--- The caller's `?path=` value is a name hint only, never a destination: the
--- file always lands next to `vim.fn.tempname()` in the temp directory. Only
--- the basename survives, with every character outside `[A-Za-z0-9._-]`
--- replaced and a `.wav` suffix forced, so a hint can neither escape the temp
--- directory nor make an engine see an extension the bytes do not have.
--- @param hint string|nil `?path=` value as sent by the client
--- @return string Absolute path to write the audio to
local function temp_audio_path(hint)
  local name = 'audio'
  if type(hint) == 'string' and hint ~= '' then
    local base = vim.fn.fnamemodify(hint, ':t')
    if base ~= '' and base ~= '.' and base ~= '..' then
      name = base:gsub('[^%w%._%-]', '_')
    end
  end
  if not name:lower():match('%.wav$') then
    name = name .. '.wav'
  end
  return vim.fn.tempname() .. '_' .. name
end

--- GET /asr: installed engines plus the capability flags a client needs.
---
--- Wraps `chat.asr.engines()` - the same list the 503 answer is built from -
--- so a client can render an engine picker without guessing: `available`
--- says whether an engine would serve a request right now, and `reason`
--- (JSON null when available) is the text the 503 body would carry.
---
--- `engine_override` is the capability flag for `?engine=`: it is `true` here
--- because this server implements it, and a client keys its picker on the
--- field instead of on a version number. `asr.model` is deliberately NOT
--- exposed: a model is a file path for whisper_cpp, and handing that to a
--- caller would turn the field into an arbitrary-file-read.
local function handle_list_asr(client)
  local asr = require('chat.asr')
  local engines = {}
  for _, entry in ipairs(asr.engines()) do
    engines[#engines + 1] = {
      name = entry.name,
      display_name = entry.display_name,
      available = entry.available,
      reason = entry.reason or vim.NIL,
      is_default = entry.is_default,
    }
  end
  response.send_json(client, 200, {
    engines = engines,
    default = asr.engine(),
    engine_override = true,
    max_bytes = asr.max_bytes(),
    default_language = asr.language(),
  })
end

--- POST /asr: raw audio body -> { text, language, duration_ms, engine }.
---
--- The request body is the audio itself (binary safe, not JSON and not
--- base64), so this handler never decodes a payload: it validates the size
--- and the container, writes the bytes to a temp file and hands the path to
--- the engine (see `chat.asr`). The answer is synchronous from the caller's
--- point of view - one response with the final transcript, no SSE - and
--- carries `text = ""` for audio that holds no speech, never a 204.
---
--- Order of the rejections is deliberate: size (413), empty body (400),
--- Content-Type (415) and readability (400) all come before the value checks
--- `language`/`engine` (400), which in turn come before the engine check
--- (503) - a caller's own mistake is always reported before "the server is
--- not ready", and the temp file is never written for a body the parser
--- already refused.
---
--- Query (`?engine=baidu`, `?language=zh|en`, `?path=voice.wav`):
---   engine    engine name, matched against `chat.asr.list()`; absent or
---             empty follows `asr.engine`. Only ever a table key: the name
---             never becomes a path or part of an argv
---   language  pinned language, overrides `asr.language`; `''` = default
---   path      file name hint for the temp file and the log line, never a
---             path on this machine
local function handle_asr(client, path, headers, body, content_length)
  local asr = require('chat.asr')

  -- Byte count actually received: a declared Content-Length larger than the
  -- body must not inflate the number reported back in the 413.
  local size = tonumber(content_length) or 0
  if #body < size then
    size = #body
  end

  -- 413: over `asr.max_bytes`. Checked before anything reads the audio.
  local max_bytes = asr.max_bytes()
  if size > max_bytes then
    response.send_json(client, 413, {
      error = string.format(
        'Audio too large: %d bytes (limit %d)',
        size,
        max_bytes
      ),
    })
    return
  end

  -- 400: nothing to recognize. Answered before the Content-Type check so an
  -- empty request is always reported as an empty body, never as a media-type
  -- problem.
  if size == 0 then
    response.send_json(client, 400, { error = 'Empty request body' })
    return
  end

  -- 415: only an audio Content-Type is accepted, and this endpoint only
  -- decodes WAV. A JSON or form-encoded body is a client bug, not audio.
  local media_type = media_type_of(headers and headers['content-type'])
  if not WAV_CONTENT_TYPES[media_type] then
    response.send_json(client, 415, {
      error = string.format(
        'Unsupported Content-Type: %s (POST /asr expects audio/wav)',
        media_type ~= '' and media_type or '(none)'
      ),
    })
    return
  end

  local data = body:sub(1, size)

  -- 400: the RIFF/WAVE container is parsed here, before a temp file exists, so
  -- a body that is not a WAV is never handed to an engine that could only
  -- fail on it. `duration_ms` of the answer comes from the same parse.
  local audio = asr.parse_wav(data)
  if not audio then
    response.send_json(client, 400, {
      error = 'Audio is not a parseable WAV file (expected a RIFF/WAVE header)',
    })
    return
  end

  local query = path:match('^/asr%?(.*)$')

  -- `?language=` reaches an engine's argv, so it is matched against a language
  -- tag shape instead of being passed through: `-l --model` would otherwise be
  -- one argument the engine reads as a flag.
  local language = query and query:match('language=([^&]+)')
  if language then
    language = url_decode(language)
    if language ~= '' and not language:match('^[A-Za-z][A-Za-z0-9_%-]*$') then
      response.send_json(client, 400, {
        error = 'Invalid language parameter: ' .. language,
      })
      return
    end
  end

  -- `?engine=` picks the recognizer. It is matched against the installed
  -- engine files (`chat.asr.list()`) and used as nothing but a table key: the
  -- name never reaches a path or an argv, so `asr.engines.<name>` still comes
  -- from the server's own config. Absent or empty follows `asr.engine`.
  local engine
  local engine_param = query and query:match('engine=([^&]*)')
  if engine_param then
    local name, name_err = normalize_asr_engine(url_decode(engine_param))
    if not name then
      response.send_json(client, 400, { error = name_err })
      return
    end
    engine = name
  end

  local hint = query and query:match('path=([^&]+)')
  if hint then
    hint = url_decode(hint)
  end

  -- 503: no engine can serve the request. Decided before the body is written,
  -- so an install with no ASR configured answers with the reason instead of
  -- leaving a temp file behind for a transcription that cannot happen. The
  -- message names the setting to fix: a client shows it to the user as-is.
  --
  -- `engine` is passed along so the message speaks about the engine the
  -- caller actually asked for rather than about `asr.engine`.
  local available, name_or_message = asr.availability(engine)
  if not available then
    response.send_json(client, 503, { error = name_or_message })
    return
  end

  local tmp = temp_audio_path(hint)
  local fd, open_err = io.open(tmp, 'wb')
  if not fd then
    response.send_json(client, 500, {
      error = 'Failed to write temp audio: ' .. (open_err or 'unknown'),
    })
    return
  end
  fd:write(data)
  fd:close()

  log.debug(string.format(
    '[http] asr: %d bytes, %d ms, %s, temp file %s',
    size,
    audio.duration_ms,
    media_type,
    tmp
  ))

  local started, start_err = asr.transcribe({
    path = tmp,
    language = language,
    engine = engine,
    on_done = function(err, result)
      -- The temp file outlives the request only as long as the engine needs
      -- it: removed on success and on failure alike.
      pcall(os.remove, tmp)
      if err then
        response.send_json(client, 503, {
          error = 'Speech recognition failed: ' .. err,
        })
        return
      end
      response.send_json(client, 200, {
        text = result.text,
        language = result.language,
        duration_ms = audio.duration_ms,
        -- The engine that actually answered: `?engine=` when the request
        -- named one, else `asr.engine`.
        engine = result.engine,
      })
    end,
  })

  if not started then
    pcall(os.remove, tmp)
    response.send_json(client, 503, {
      error = 'Speech recognition failed: '
        .. (start_err or 'the engine did not start'),
    })
  end
end

--------------------------------------------------
-- Main dispatcher
--------------------------------------------------

--- Handle HTTP request (separated for vim.schedule_wrap)
function M.handle_request(client, method, path, headers, body, content_length)
  -- Bind request info so response senders can log "METHOD /path -> status"
  response.bind_request(client, method, path)

  -- GET /session?id=...: HTML preview (no auth required)
  if method == 'GET' and path:match('^/session%?') then
    handle_session_preview(client, path)
    return
  end

  -- API key check (use header: X-API-Key)
  if headers['x-api-key'] ~= config.config.http.api_key then
    log.warn(string.format('[http] %s %s -> 401 (missing or invalid x-api-key header)', method, path))
    response.send_error(client, 401, 'Unauthorized')
    return
  end

  -- Route handling
  if method == 'GET' and (path == '/stream' or path:match('^/stream%?')) then
    handle_stream(client, path)
  elseif method == 'GET' and path:match('^/sessions/[^/]+/stream$') then
    handle_session_stream(client, path)
  elseif method == 'GET' and path == '/sessions' then
    handle_list_sessions(client)
  elseif method == 'GET' and path:match('^/sessions/[^/]+/raw$') then
    handle_get_session_raw(client, path)
  elseif method == 'GET' and path:match('^/sessions/[^/]+$') then
    handle_get_session(client, path)
  elseif method == 'GET' and path == '/providers' then
    handle_list_providers(client)
  elseif method == 'GET' and path == '/skills' then
    handle_list_skills(client)
  elseif method == 'GET' and (path == '/logs' or path:match('^/logs%?')) then
    handle_get_logs(client, path)
  elseif method == 'DELETE' and path == '/logs' then
    handle_clear_logs(client)
  elseif method == 'GET' and (path == '/usage-stats' or path:match('^/usage%-stats%?')) then
    handle_get_usage_stats(client, path)
  elseif method == 'DELETE' and path == '/usage-stats' then
    handle_reset_usage_stats(client)
  elseif method == 'GET' and (path == '/quota' or path:match('^/quota%?')) then
    handle_get_quota(client, path)
  elseif method == 'GET' and path == '/trash' then
    handle_list_trash(client)
  elseif method == 'POST' and path:match('^/trash/[^/]+/restore$') then
    handle_restore_trash(client, path)
  elseif method == 'DELETE' and path:match('^/trash/[^/]+$') then
    handle_purge_trash(client, path)
  elseif method == 'POST' and path == '/session/new' then
    handle_new_session(client, body, content_length)
  elseif method == 'DELETE' and path:match('^/session/[^/]+$') then
    handle_delete_session(client, path)
  elseif method == 'POST' and path:match('^/session/[^/]+/stop$') then
    handle_stop_session(client, path)
  elseif method == 'POST' and path:match('^/session/[^/]+/clear$') then
    handle_clear_session(client, path)
  elseif method == 'PUT' and path:match('^/session/[^/]+/provider$') then
    handle_set_provider(client, path, body, content_length)
  elseif method == 'PUT' and path:match('^/session/[^/]+/model$') then
    handle_set_model(client, path, body, content_length)
  elseif method == 'PUT' and path:match('^/session/[^/]+/reasoning$') then
    handle_set_reasoning_effort(client, path, body, content_length)
  elseif method == 'GET' and path:match('^/session/[^/]+/asr$') then
    handle_get_session_asr(client, path)
  elseif method == 'PUT' and path:match('^/session/[^/]+/asr$') then
    handle_set_session_asr(client, path, body, content_length)
  elseif method == 'PUT' and path:match('^/session/[^/]+/cwd$') then
    handle_set_cwd(client, path, body, content_length)
  elseif method == 'GET' and path:match('^/session/[^/]+/upload%-dir$') then
    handle_get_upload_dir(client, path)
  elseif method == 'PUT' and path:match('^/session/[^/]+/upload%-dir$') then
    handle_set_upload_dir(client, path, body, content_length)
  elseif method == 'PUT' and path:match('^/session/[^/]+/pin$') then
    handle_set_pin(client, path, body, content_length)
  elseif method == 'PUT' and path:match('^/session/[^/]+/title$') then
    handle_set_title(client, path, body, content_length)
  elseif method == 'POST' and path:match('^/session/[^/]+/retry$') then
    handle_retry_session(client, path)
  elseif method == 'DELETE' and path:match('^/session/[^/]+/messages/%d+$') then
    handle_delete_message(client, path)
  elseif method == 'GET' and path:match('^/messages%?') then
    handle_get_messages(client, path)
  elseif method == 'GET' and path:match('^/session/[^/]+/search') then
    handle_search(client, path)
  elseif method == 'POST' and path:match('^/session/[^/]+/upload') then
    handle_upload_file(client, path, headers, body, content_length)
  elseif
    method == 'GET'
    and (
      path:match('^/session/[^/]+/file$') ~= nil
      or path:match('^/session/[^/]+/file%?') ~= nil
    )
  then
    handle_get_file(client, path)
  elseif method == 'GET' and path:match('^/session/[^/]+/bridge$') then
    handle_get_bridges(client, path)
  elseif method == 'PUT' and path:match('^/session/[^/]+/bridge/[^/]+$') then
    handle_bridge_session(client, path)
  elseif method == 'DELETE' and path:match('^/session/[^/]+/bridge/[^/]+$') then
    handle_unbridge_session(client, path)
  elseif method == 'DELETE' and path:match('^/session/[^/]+/bridge$') then
    handle_unbridge_session(client, path)
  elseif method == 'GET' and path == '/asr' then
    handle_list_asr(client)
  elseif method == 'POST' and (path == '/asr' or path:match('^/asr%?')) then
    handle_asr(client, path, headers, body, content_length)
  elseif method == 'POST' and path == '/' then
    handle_push_message(client, body, content_length)
  elseif method == 'GET' and path == '/weixin/login/status' then
    handle_weixin_login_status(client)
  elseif method == 'DELETE' and path == '/weixin/credentials' then
    handle_weixin_logout(client)
  elseif method == 'GET' and path == '/lark/login/status' then
    handle_lark_login_status(client)
  elseif method == 'POST' and path == '/lark/login/code' then
    handle_lark_login_code(client, body, content_length)
  elseif method == 'DELETE' and path == '/lark/credentials' then
    handle_lark_logout(client)
  else
    response.send_response(client, 404)
  end
end

return M

