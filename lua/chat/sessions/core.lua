-- Session core: create, delete, switch, clear
local M = {}

local log = require('chat.log')
local storage = require('chat.sessions.storage')

--- Gets the system prompt from configuration
--- Handles both string and function types for system_prompt config
--- @return string The system prompt string
local function get_config_system_prompt()
  local config = require('chat.config')
  local prompt = config.config.system_prompt

  if type(prompt) == 'function' then
    local ok, result = pcall(prompt)
    if ok then
      if type(result) == 'string' then
        return result
      else
        log.warn(
          'system_prompt function should return string, got ' .. type(result)
        )
        return tostring(result or '')
      end
    else
      log.warn(
        string.format('Failed to call system_prompt function: %s', result)
      )
      return ''
    end
  end

  return prompt or ''
end

--- Allowed roots a session gets for a working directory.
---
--- Thin wrapper so the create path stays readable and every caller agrees on
--- the rule: one directory (the cwd) when it sits inside a configured root,
--- otherwise none (see chat.session_paths).
--- @param cwd string Session working directory
--- @return string[] roots
local function roots_for(cwd)
  return require('chat.session_paths').roots_for_cwd(cwd)
end

--- Gets all sessions from storage, loading from cache if necessary
--- @return table Dictionary of session_id -> session data
function M.get()
  if not vim.tbl_isempty(storage.sessions) then
    return storage.sessions
  end
  for _ in require('chat.sessions.storage').iter_sessions() do
  end
  return storage.sessions
end

--- Creates a new session with default configuration
--- Session ID is generated from current timestamp
--- @return string|nil id The newly created session ID, nil on collision
--- @return string|nil err Error message if ID collides within the same second
function M.new()
  local NOTE_ID_STRFTIME_FORMAT = '%Y-%m-%d-%H-%M-%S'
  local id = os.date(NOTE_ID_STRFTIME_FORMAT, os.time())

  -- 确保缓存已加载，避免同秒冲突检测遗漏磁盘上的历史会话
  if vim.tbl_isempty(storage.sessions) then
    for _ in require('chat.sessions.storage').iter_sessions() do
    end
  end

  -- 同秒内重复创建会静默覆盖已存在的会话，检测并拒绝
  if storage.sessions[id] then
    return nil, '创建会话过于频繁，请稍后重试'
  end

  local config = require('chat.config')
  local cwd = vim.fs.normalize(vim.uv.cwd() or vim.fn.getcwd())
  storage.sessions[id] = {
    id = id,
    messages = {},
    provider = config.config.provider,
    model = config.config.model,
    reasoning_effort = config.config.reasoning_effort or '',
    -- Per-session ASR engine override; '' follows `asr.engine`. Never a
    -- generation request input, so it can change while a session streams.
    asr_engine = '',
    prompt = get_config_system_prompt(),
    cwd = cwd,
    -- The Neovim cwd is shared: every plain session starts there, so it
    -- belongs to nobody (see chat.session_paths).
    cwd_private = false,
    -- The directory this session may work in, narrowed from the configured
    -- tree at creation time and stored in the cache file.
    allowed_paths = roots_for(cwd),
    -- Sessions allowed to access this one (see list_accessible_sessions).
    -- Empty by default: nothing can read or send into a fresh session until
    -- it opts in with `/session-allow <session-id>`.
    allowed_sessions = {},
    upload_dir = nil,
  }
  return id
end

--- Creates a session with an explicit id, or returns the existing one.
---
--- Used by integrations that own one durable chat (e.g. a Lark p2p
--- conversation): the id has to stay stable across restarts, so the
--- timestamp-based id of `M.new()` does not apply.
---
--- Idempotent on purpose: the caller may race with a session that is already
--- on disk but not loaded yet, and must never overwrite it. `cwd` is therefore
--- only applied while creating: an existing session keeps the directory it
--- already has.
---
--- `cwd` lets an integration give each of its chats an isolated workspace
--- (e.g. one directory per Lark p2p peer) instead of inheriting the Neovim
--- working directory. Such a directory is marked `cwd_private`: it belongs to
--- this session alone, so `is_allowed_path` refuses it for every other
--- session even though the shared `allowed_path` tree covers it. The session's
--- own `allowed_paths` list holds that directory alone (see
--- chat.session_paths), and tool calls enforce that list rather than the tree.
--- @param id string Session identifier (must be filesystem-safe)
--- @param cwd? string Initial working directory (defaults to the Neovim cwd)
--- @return string|nil id The session id on success
--- @return string|nil err Error message on failure
function M.new_with_id(id, cwd)
  if type(id) ~= 'string' or id == '' then
    return nil, 'session id is required'
  end

  if storage.sessions[id] then
    return id
  end

  -- A session written by a previous run lives on disk but is not in memory
  -- yet. Check the cache file directly: iter_sessions() loads every session,
  -- and this runs while handling an incoming chat message.
  local cache_file = storage.cache_dir .. id .. '.json'
  if vim.uv.fs_stat(cache_file) then
    for _ in storage.iter_sessions() do
    end
    if storage.sessions[id] then
      return id
    end
  end

  local config = require('chat.config')
  local has_own_cwd = type(cwd) == 'string' and cwd ~= ''
  local session_cwd = has_own_cwd and vim.fs.normalize(cwd)
    or vim.fs.normalize(vim.uv.cwd() or vim.fn.getcwd())
  storage.sessions[id] = {
    id = id,
    messages = {},
    provider = config.config.provider,
    model = config.config.model,
    reasoning_effort = config.config.reasoning_effort or '',
    -- Same default as `M.new()`: follow `asr.engine`.
    asr_engine = '',
    prompt = get_config_system_prompt(),
    -- Only a caller-supplied `cwd` isolates the workspace; without one the
    -- session behaves exactly like `M.new()` and shares the Neovim cwd.
    cwd = session_cwd,
    cwd_private = has_own_cwd,
    -- One directory — the workspace itself. An integration workspace created
    -- outside `allowed_path` therefore starts with no roots; `ensure_workspace`
    -- registers the directory into the tree and the derived answer follows
    -- (see chat.session_paths.session_roots).
    allowed_paths = roots_for(session_cwd),
    -- Same default as `M.new()`: the access whitelist starts empty.
    allowed_sessions = {},
    upload_dir = nil,
  }
  return id
end

--- Deletes a session and its associated data
--- Cancels any active progress, removes cache file, clears memories
--- @param session_id string|nil The session ID to delete (defaults to current session)
--- @return string|nil The next session ID to switch to, or nil if none
function M.delete(session_id)
  local current_session = require('chat.windows').current_session()
  if not session_id then
    session_id = current_session
  end
  if not session_id then
    return
  end

  -- Sorted session ids before deletion: needed to resolve which session the
  -- window falls back to when the deleted one is the current one.
  local sorted = {}
  for id, _ in pairs(storage.sessions) do
    table.insert(sorted, id)
  end
  table.sort(sorted)

  -- Check if session is in progress
  local progress = require('chat.sessions.progress')
  if progress.is_in_progress(session_id) then
    progress.cancel_progress(session_id)
  end

  -- Delete session data. With sessions.trash enabled the cache file is
  -- moved into {storage_dir}/sessions-trash/ instead of being unlinked, so
  -- an accidental /delete can still be undone with /restore. A trash failure
  -- falls back to the old behaviour: a half-deleted session (gone from
  -- memory, still on disk) would be worse than losing the file.
  local cache_file = storage.cache_dir .. session_id .. '.json'
  local cfg = require('chat.config').config.sessions
  if vim.uv.fs_stat(cache_file) then
    if cfg and cfg.trash then
      local _, err =
        storage.move_to_trash(session_id, storage.sessions[session_id])
      if err then
        log.warn(
          'failed to move session to trash, deleting instead: ' .. tostring(err)
        )
        -- The session is about to be lost for good, so this must not stay in
        -- the log only.
        log.notify(
          'Trash failed (' .. tostring(err) .. '), session deleted permanently.',
          'WarningMsg'
        )
        vim.fn.delete(cache_file)
      end
    else
      vim.fn.delete(cache_file)
    end
  end
  storage.sessions[session_id] = nil

  -- Clean up associated memories
  local memories = require('chat.memory').get_memories()
  for _, m in ipairs(memories) do
    if m.session == session_id then
      require('chat.memory').delete(m.id)
    end
  end

  require('chat.integrations').on_session_deleted(session_id)

  -- 清理该 session 的所有定时任务
  require('chat.scheduler').cancel_session(session_id)

  -- If the deleted session was the current one, fall back to the previous
  -- session in sorted order (wrapping to the last one), or a brand new session
  -- when nothing is left.
  if current_session == session_id then
    local idx
    for i = 1, #sorted do
      if sorted[i] == session_id then
        idx = i
        break
      end
    end

    local remaining = #sorted - (idx and 1 or 0)
    if remaining == 0 then
      return (M.new())
    end

    -- Wrap around: deleting the first session falls back to the last one
    local prev_id = idx and (sorted[idx - 1] or sorted[#sorted])
    if prev_id and storage.sessions[prev_id] then
      return prev_id
    end

    -- Fallback for a session that was not part of the sorted snapshot: use
    -- any remaining session so the window never ends up on a deleted one.
    for _, id in ipairs(sorted) do
      if storage.sessions[id] then
        return id
      end
    end
    return (M.new())
  end
end
--- @return string The previous session ID, or creates new session if none exist
function M.previous()
  local s = {}
  for session, _ in pairs(storage.sessions) do
    table.insert(s, session)
  end
  table.sort(s)
  local current_session = require('chat.windows').current_session()
  if not current_session then
    return s[#s] or M.new()
  else
    for i = 1, #s do
      if s[i] == current_session then
        if i == 1 then
          return s[#s]
        else
          return s[i - 1]
        end
      end
    end
  end
end

--- Switches to the next session in sorted order (circular navigation)
--- @return string The next session ID, or creates new session if none exist
function M.next()
  local s = {}
  for session, _ in pairs(storage.sessions) do
    table.insert(s, session)
  end
  table.sort(s)
  local current_session = require('chat.windows').current_session()
  if not current_session then
    return s[1] or M.new()
  else
    for i = 1, #s do
      if s[i] == current_session then
        if i == #s then
          return s[1]
        else
          return s[i + 1]
        end
      end
    end
  end
end

--- Checks if a session exists in storage
--- @param session_id string The session identifier
--- @return boolean True if session exists, false otherwise
function M.exists(session_id)
  return storage.sessions[session_id] ~= nil
end

--- Clears all messages and usage stats from a session
--- Does not delete the session itself, only resets its content
--- @param session_id string|nil The session ID to clear (defaults to current session)
--- @return boolean True if cleared successfully, false if session is in progress
function M.clear(session_id)
  local windows = require('chat.windows')
  session_id = session_id or windows.current_session()

  if session_id and storage.sessions[session_id] then
    local progress = require('chat.sessions.progress')
    if progress.is_in_progress(session_id) then
      log.notify({
        'session is in progress',
        'Press Ctrl-C to cancel before clear session',
      }, 'WarningMsg')
      return false
    else
      storage.sessions[session_id].messages = {}
      storage.sessions[session_id].usage = require('chat.usage').empty()
      storage.sessions[session_id].cleared_at = os.time()
      require('chat.sessions.storage').write_cache(session_id)
      if session_id == windows.current_session() then
        windows.render_result_buf()
        windows.set_result_win_title(' chat.nvim ')
      end
      return true
    end
  end
end

--- Sets the system prompt for a session
--- @param session_id string The session identifier
--- @param prompt string The new system prompt content
--- @return boolean True if set successfully, false if validation fails
function M.set_session_prompt(session_id, prompt)
  if type(prompt) ~= 'string' then
    return false
  end
  if not session_id then
    return false
  end
  if not storage.sessions[session_id] then
    return false
  end
  storage.sessions[session_id].prompt = prompt
  return true
end

--- Gets the provider name for a session
--- @param session_id string The session identifier
--- @return string|nil The provider name if session exists
function M.get_session_provider(session_id)
  if not storage.sessions[session_id] then
    return nil
  end
  return storage.sessions[session_id].provider
end

--- Sets the provider for a session
--- Cannot change provider while session has active streaming
--- @param session_id string The session identifier
--- @param provider string The provider name to set
--- @return boolean|nil True if set successfully, nil if session is in progress
function M.set_session_provider(session_id, provider)
  if not storage.sessions[session_id] then
    return false
  end
  local progress = require('chat.sessions.progress')
  if progress.is_in_progress(session_id) then
    log.notify(
      'session is in progress, can not change provider.',
      'WarningMsg'
    )
    return
  end
  storage.sessions[session_id].provider = provider
  return true
end

--- Gets the model name for a session
--- @param session_id string The session identifier
--- @return string|nil The model name if session exists
function M.get_session_model(session_id)
  if not storage.sessions[session_id] then
    return nil
  end
  return storage.sessions[session_id].model
end

--- Sets the model for a session
--- Cannot change model while session has active streaming
--- Updates window title if session is current
--- @param session_id string The session identifier
--- @param model string The model name to set
--- @return boolean|nil True if set successfully, false if the session is
--- missing, nil if the session is in progress (change refused)
function M.set_session_model(session_id, model)
  if not storage.sessions[session_id] then
    return false
  end
  local progress = require('chat.sessions.progress')
  if progress.is_in_progress(session_id) then
    log.notify(
      'session is in progress, can not change model.',
      'WarningMsg'
    )
    return
  end
  storage.sessions[session_id].model = model
  if session_id == require('chat.windows').current_session() then
    require('chat.windows').redraw_title()
  end
  return true
end

--- Gets the reasoning effort for a session.
---
--- `''` (or nil) means "no reasoning / provider has no such knob", which the
--- prompt window renders as an absent pill instead of an empty badge.
--- @param session_id string The session identifier
--- @return string|nil The reasoning effort level, nil when session is missing
function M.get_session_reasoning_effort(session_id)
  if not storage.sessions[session_id] then
    return nil
  end
  return storage.sessions[session_id].reasoning_effort
end

--- Sets the reasoning effort for a session.
---
--- The value is stored verbatim: providers disagree on both naming and
--- accepted levels (`low|medium|high` vs. provider-specific aliases), so
--- validating here would freeze one dialect into the session cache. Providers
--- translate (or ignore) it when building the request body.
--- Cannot change the effort while the session has active streaming.
--- @param session_id string The session identifier
--- @param effort string The reasoning effort ('' clears it)
--- @return boolean|nil True if set successfully, nil if session is in progress
function M.set_session_reasoning_effort(session_id, effort)
  if not storage.sessions[session_id] then
    return false
  end
  local progress = require('chat.sessions.progress')
  if progress.is_in_progress(session_id) then
    log.notify(
      'session is in progress, can not change reasoning effort.',
      'WarningMsg'
    )
    return
  end
  storage.sessions[session_id].reasoning_effort = effort
  return true
end

--- Gets the ASR engine of a session.
---
--- `''` (or nil) means "follow `asr.engine`", which is what a session that
--- never chose a recognizer reports.
--- @param session_id string The session identifier
--- @return string|nil The engine name, nil when the session is missing
function M.get_session_asr_engine(session_id)
  local session = storage.sessions[session_id]
  if not session then
    return nil
  end
  local name = session.asr_engine
  return type(name) == 'string' and name or ''
end

--- Sets the ASR engine of a session.
---
--- The name is stored verbatim and is *not* validated here: a client picks it
--- from `GET /asr`, and the HTTP layer already matched it against
--- `chat.asr.list()`. Keeping the whitelist at the edge means an engine the
--- user uninstalls later leaves a stale name instead of a session that cannot
--- be loaded - `POST /asr?engine=` and this attribute fail the same way, with
--- the `availability` text naming the fix.
---
--- Unlike provider/model/reasoning, no streaming guard applies: the value
--- only selects the recognizer when audio is uploaded, so a session that is
--- generating can change it without disturbing the in-flight request.
--- @param session_id string The session identifier
--- @param engine string|nil Engine name (`''` clears it, back to `asr.engine`)
--- @return boolean True when stored, false when the session is missing
function M.set_session_asr_engine(session_id, engine)
  local session = storage.sessions[session_id]
  if not session then
    return false
  end
  session.asr_engine = type(engine) == 'string' and vim.trim(engine) or ''
  storage.write_cache(session_id)
  return true
end

--- Gets the working directory for a session
--- Falls back to current vim cwd if not set
--- @param session_id string The session identifier
--- @return string|nil The working directory path
function M.getcwd(session_id)
  if not storage.sessions[session_id] then
    return nil
  end
  if not storage.sessions[session_id].cwd then
    local cwd = vim.fs.normalize(vim.fn.getcwd())
    storage.sessions[session_id].cwd = cwd
    -- A cwd backfilled from the Neovim directory is shared, not a workspace.
    storage.sessions[session_id].cwd_private = false
    -- ... and the session's own roots follow the directory it now works in.
    storage.sessions[session_id].allowed_paths = roots_for(cwd)
  end
  return storage.sessions[session_id].cwd
end

--- Changes the working directory for a session
--- Updates window title if session is current
---
--- A directory chosen here belongs to no session exclusively: `/cwd` and
--- `PUT /session/:id/cwd` point a session at an ordinary project directory,
--- and two sessions may legitimately sit in the same one. The workspace
--- isolation of `chat.session_paths` is therefore cleared.
---
--- The session's allowed roots are recomputed for the new directory: a session
--- that moves to a subdirectory of the configured tree is confined there from
--- then on, and one that moves outside the tree loses all file access until it
--- moves back.
--- @param session_id string The session identifier
--- @param cwd string The new working directory path
function M.change_cwd(session_id, cwd)
  if not storage.sessions[session_id] then
    return
  end
  local windows = require('chat.windows')
  storage.sessions[session_id].cwd = cwd
  storage.sessions[session_id].cwd_private = false
  storage.sessions[session_id].allowed_paths = roots_for(cwd)
  storage.write_cache(session_id)
  if session_id == windows.current_session() then
    windows.redraw_title()
  end
end

--- Gets the upload directory for a session
--- Returns nil if not set (falls back to cwd)
--- @param session_id string The session identifier
--- @return string|nil The upload directory path, or nil if not set
function M.get_upload_dir(session_id)
  if not storage.sessions[session_id] then
    return nil
  end
  return storage.sessions[session_id].upload_dir
end

--- Sets the upload directory for a session
--- Pass nil or empty string to reset (use cwd)
--- @param session_id string The session identifier
--- @param upload_dir string|nil The upload directory path, or nil to reset
function M.set_upload_dir(session_id, upload_dir)
  if not storage.sessions[session_id] then
    return
  end
  if upload_dir and upload_dir ~= '' then
    storage.sessions[session_id].upload_dir = vim.fs.normalize(upload_dir)
  else
    storage.sessions[session_id].upload_dir = nil
  end
  storage.write_cache(session_id)
end

--- Gets the pin status for a session
--- @param session_id string The session identifier
--- @return boolean|nil The pin status if session exists, nil otherwise
function M.get_session_pin(session_id)
  if not storage.sessions[session_id] then
    return nil
  end
  return storage.sessions[session_id].pin or false
end
--- Sets the pin status for a session
--- @param session_id string The session identifier
--- @param pin boolean The pin status to set
--- @return boolean True if set successfully, false if validation fails
function M.set_session_pin(session_id, pin)
  if type(pin) ~= 'boolean' then
    return false
  end
  if not session_id then
    return false
  end
  if not storage.sessions[session_id] then
    return false
  end
  storage.sessions[session_id].pin = pin
  storage.write_cache(session_id)
  return true
end

--- Gets the disable_force_push status for a session
--- @param session_id string The session identifier
--- @return boolean|nil The status if session exists, nil otherwise
function M.get_session_disable_force_push(session_id)
  if not storage.sessions[session_id] then
    return nil
  end
  return storage.sessions[session_id].disable_force_push or false
end

--- Sets the disable_force_push status for a session
--- @param session_id string The session identifier
--- @param disable boolean The status to set
--- @return boolean True if set successfully, false if validation fails
function M.set_session_disable_force_push(session_id, disable)
  if type(disable) ~= 'boolean' then
    return false
  end
  if not session_id then
    return false
  end
  if not storage.sessions[session_id] then
    return false
  end
  storage.sessions[session_id].disable_force_push = disable
  storage.write_cache(session_id)
  return true
end

--- Gets the title for a session
--- @param session_id string The session identifier
--- @return string|nil The title if session exists, nil otherwise
function M.get_session_title(session_id)
  if not storage.sessions[session_id] then
    return nil
  end
  return storage.sessions[session_id].title or ''
end

--- Sets the title for a session
--- @param session_id string The session identifier
--- @param title string The title to set
--- @return boolean True if set successfully, false if validation fails
function M.set_session_title(session_id, title)
  if type(title) ~= 'string' then
    return false
  end
  if not session_id then
    return false
  end
  if not storage.sessions[session_id] then
    return false
  end
  storage.sessions[session_id].title = title
  storage.write_cache(session_id)
  return true
end

--- Gets the session access whitelist of a session.
---
--- A session id listed here may read this session's metadata
--- (`get_accessible_sessions`) and send messages into it
--- (`send_message_to_session`). The list is empty by default, so a fresh
--- session is reachable by no other session until it opts in with
--- `/session-allow <session-id>`.
--- @param session_id string The session identifier
--- @return string[]|nil copy of the whitelist, nil when the session is missing
function M.get_session_allowed_sessions(session_id)
  local session = storage.sessions[session_id]
  if not session then
    return nil
  end
  local list = session.allowed_sessions
  if type(list) ~= 'table' then
    return {}
  end
  return vim.list_slice(list, 1, #list)
end

--- Grants a session access to this session (adds it to the whitelist).
---
--- Idempotent: granting an already-allowed id succeeds without duplicating
--- the entry, so `/session-allow` can be re-run safely. Self-access is
--- refused: a session reaches itself without a whitelist entry, and listing
--- itself as accessible would only confuse the model.
--- @param session_id string The session identifier whose whitelist is edited
--- @param allowed_id string The session id granted access
--- @return boolean True if granted (or already granted), false on validation failure
function M.allow_session_access(session_id, allowed_id)
  if type(allowed_id) ~= 'string' or allowed_id == '' then
    return false
  end
  if not session_id or session_id == allowed_id then
    return false
  end
  local session = storage.sessions[session_id]
  if not session then
    return false
  end
  if type(session.allowed_sessions) ~= 'table' then
    session.allowed_sessions = {}
  end
  for _, id in ipairs(session.allowed_sessions) do
    if id == allowed_id then
      return true
    end
  end
  table.insert(session.allowed_sessions, allowed_id)
  storage.write_cache(session_id)
  return true
end

--- Revokes a session's access to this session.
--- @param session_id string The session identifier whose whitelist is edited
--- @param allowed_id string The session id to remove
--- @return boolean True if removed, false if the session is missing or the id was not listed
function M.revoke_session_access(session_id, allowed_id)
  if type(allowed_id) ~= 'string' or allowed_id == '' then
    return false
  end
  local session = storage.sessions[session_id]
  if not session then
    return false
  end
  local list = session.allowed_sessions
  if type(list) ~= 'table' then
    return false
  end
  for i, id in ipairs(list) do
    if id == allowed_id then
      table.remove(list, i)
      storage.write_cache(session_id)
      return true
    end
  end
  return false
end

--- True when `requester` is allowed to access `session_id`.
---
--- The check reads the *target's* whitelist: access is granted by the
--- session being accessed, never claimed by the caller.
--- @param session_id string The session being accessed
--- @param requester string The session id asking for access
--- @return boolean
function M.is_session_allowed(session_id, requester)
  if type(requester) ~= 'string' or requester == '' then
    return false
  end
  local session = storage.sessions[session_id]
  if not session then
    return false
  end
  local list = session.allowed_sessions
  if type(list) ~= 'table' then
    return false
  end
  for _, id in ipairs(list) do
    if id == requester then
      return true
    end
  end
  return false
end

--- Lists the sessions whose whitelist includes `requester`.
---
--- Sorted by id for deterministic output. `requester` itself is never
--- listed (self-access is not granted through the whitelist).
--- @param requester string The session id asking for access
--- @return string[] sorted session ids
function M.list_accessible_sessions(requester)
  local result = {}
  if type(requester) ~= 'string' or requester == '' then
    return result
  end
  for id, session in pairs(storage.sessions) do
    if id ~= requester then
      local list = session.allowed_sessions
      if type(list) == 'table' then
        for _, allowed in ipairs(list) do
          if allowed == requester then
            table.insert(result, id)
            break
          end
        end
      end
    end
  end
  table.sort(result)
  return result
end

--- Calculates total token usage for a session
--- @param session_id string The session identifier
--- @return integer total_tokens Total tokens used
--- @return integer prompt_tokens Prompt tokens used
--- @return integer completion_tokens Completion tokens used
--- @return integer cached_tokens Prompt tokens served from the provider prefix cache
function M.get_total_tokens(session_id)
  local session = storage.sessions[session_id]
  if not session then
    return 0, 0, 0, 0
  end

  if not session.usage then
    session.usage = require('chat.usage').sum(session.messages)
  end
  return session.usage.total_tokens,
    session.usage.prompt_tokens,
    session.usage.completion_tokens,
    session.usage.cached_tokens
end

--- Retries the last request for a session
--- Re-sends request if last message is not from assistant
--- @param session_id string The session identifier
--- @return integer|nil jobid The job ID if request started, nil if cannot retry
function M.retry(session_id)
  local progress = require('chat.sessions.progress')
  if progress.is_in_progress(session_id) then
    return nil
  end

  local messages = require('chat.sessions.messages').get_request_messages(session_id)
  if #messages == 0 then
    return nil
  end

  -- Only retry if last message is not from assistant. The request ends
  -- with the context notice: judge by the real last message.
  local stripped = require('chat.context').strip_trailing_notice(messages)
  if stripped[#stripped].role == 'assistant' then
    return nil
  end

  -- Reset retry count for manual retry
  require('chat.sessions.retry').reset_retry_count(session_id)

  -- Manual retry starts a fresh api-key failover budget
  require('chat.sessions.failover').reset(session_id)

  local protocol = require('chat.protocol')
  local jobid, err = protocol.request({
    session = session_id,
    messages = messages,
  })

  if jobid and jobid > 0 then
    local windows = require('chat.windows')
    if session_id == windows.current_session() then
      require('chat.spinners').start()
    end
    return jobid
  end

  -- Nothing started: say why instead of returning a bare nil, which callers
  -- (the /retry skill, POST /session/:id/retry) can only report as "failed".
  log.error('retry: failed to start request: ' .. tostring(err))
  require('chat.sessions.errors').append(session_id, err)
  return nil
end

return M

