-- lua/chat/integrations/lark/container.lua
-- Containers (group and p2p chats) plus the sessions bound to them.
--
-- A group and a p2p conversation are both *containers*: the messages endpoint
-- takes `container_id_type=chat&container_id=oc_...` for either. What differs
-- is which cursor is used, whether an @mention is required, and where a reply
-- goes (p2p: the peer's open_id) -- those live in poll.lua / send.lua.
--
-- Built per integration instance (`new(ctx)`) so reloading
-- `chat.integrations.lark` starts from fresh state; nothing is shared between
-- two instances.
local log = require('chat.log')
local util = require('chat.integrations.lark.util')

local M = {}

--- @param ctx table shared instance context { state, save_state, M }
--- @return table container API
function M.new(ctx)
  local state = ctx.state

  local function save_state()
    return ctx.save_state()
  end

  local function main_chat_id()
    return util.main_chat_id()
  end

  --- Container record for a chat, created on first use.
  ---
  --- A group and a p2p chat are the same kind of object to the messages
  --- endpoint (`container_id_type=chat&container_id=oc_...`), so one table
  --- covers both. Old state files have no `containers` key: the main one is
  --- derived from config on demand, which keeps single-chat behaviour identical.
  --- @param chat_id string
  --- @param opts? table { chat_type = 'group'|'p2p', peer = string }
  --- @return table
  local function ensure_container(chat_id, opts)
    local ctr = state.containers[chat_id]
    if not ctr then
      ctr = {
        chat_type = 'group',
        -- A container is registered to be polled *from now on*, so it starts
        -- with a cursor instead of none. Without one the first fetch omits
        -- `start_time`, the API answers with the most recent 50 messages, and
        -- every one of them is treated as new: a p2p peer's messages written
        -- before provisioning would all be answered in a single burst.
        last_seen_time = tostring(os.time() * 1000),
      }
      state.containers[chat_id] = ctr
      if chat_id == main_chat_id() then
        -- The legacy field mirrors the main container's cursor.
        state.last_message_time = ctr.last_seen_time
      end
    end
    if opts then
      if opts.chat_type then
        ctr.chat_type = opts.chat_type
      end
      if opts.peer then
        ctr.peer = opts.peer
      end
    end
    return ctr
  end

  --- Per-container message cursor (milliseconds).
  ---
  --- The main container mirrors the legacy `last_message_time` field so a state
  --- file written by an older version keeps working, and so `:Chat bridge lark`
  --- style single-chat setups resume exactly where they left off.
  --- @param chat_id string
  --- @return string|nil
  local function container_cursor(chat_id)
    local ctr = state.containers[chat_id]
    if ctr and ctr.last_seen_time then
      return ctr.last_seen_time
    end
    if chat_id == main_chat_id() then
      return state.last_message_time
    end
    return nil
  end

  --- Advance a container cursor, keeping the legacy field in sync for the main
  --- container.
  --- @param chat_id string
  --- @param ms string|number
  local function set_container_cursor(chat_id, ms)
    local ctr = ensure_container(chat_id)
    ctr.last_seen_time = ms
    if chat_id == main_chat_id() then
      state.last_message_time = ms
    end
  end

  --- Chat a session replies to.
  ---
  --- The main container wins when several chats share one session, so a
  --- platform-level `set_session()` (and the HTTP API that relies on it) keeps
  --- addressing the configured `chat_id`.
  --- @param session string|nil
  --- @return string|nil
  local function session_to_chat(session)
    if not session then
      return nil
    end
    local main = main_chat_id()
    local main_ctr = main and state.containers[main]
    if main_ctr and main_ctr.session == session then
      return main
    end
    for chat_id, ctr in pairs(state.containers) do
      if chat_id ~= main and ctr.session == session then
        return chat_id
      end
    end
    return nil
  end

  --- Durable session id owned by a container.
  ---
  --- Derived from the chat id so the same conversation keeps the same session
  --- even when the state file is lost. `sessions.new_with_id()` is idempotent:
  --- an existing session is reused, never overwritten.
  --- @param chat_id string
  --- @return string
  local function container_session_id(chat_id)
    return 'lark-' .. chat_id
  end

  --- Isolated workspace directory for a container, or nil for "inherit".
  ---
  --- A p2p chat is one person talking to the bot privately, so two peers must
  --- never share a working directory: they would see each other's files and
  --- git checkout, and one user's edits would land in another's tree. Every
  --- p2p chat therefore gets `<cwd_root>/lark-<chat_id>`.
  ---
  --- Groups keep the default (the Neovim cwd): a group is deliberately a shared
  --- workspace, and moving it elsewhere would change existing behaviour.
  ---
  --- Returns nil when no root is configured (no `p2p.cwd_root` and no
  --- `allowed_path`), because a workspace outside `allowed_path` would make
  --- every file tool refuse the directory -- worse than no isolation at all.
  --- @param chat_id string
  --- @param ctr table
  --- @return string|nil
  local function container_cwd(chat_id, ctr)
    if (ctr and ctr.chat_type) ~= 'p2p' then
      return nil
    end
    local root = util.p2p_cwd_root()
    if not root then
      return nil
    end
    return root .. '/lark-' .. util.workspace_dir_name(chat_id)
  end

  --- Whether a binding's session no longer exists.
  ---
  --- A binding can outlive its session: deleting a session removes it from
  --- storage, and `on_session_deleted` clears the bindings the shared layer can
  --- see -- but a state file written before that, or a session deleted while
  --- this integration was disconnected, still points at an id that no longer
  --- exists. Returning it means answering into a dead session: the reply is
  --- written and never delivered, and the chat looks silently broken.
  ---
  --- Only ids this integration derives (`lark-…`) qualify. A binding set by
  --- hand to an unrelated session belongs to the user, not to this module.
  --- @param session string|nil
  --- @return boolean
  local function session_is_stale(session)
    if type(session) ~= 'string' or session == '' then
      return false
    end
    if session:sub(1, 5) ~= 'lark-' then
      return false
    end
    if require('chat.sessions').exists(session) then
      return false
    end
    -- `exists()` only answers from the in-memory cache; a session written by a
    -- previous run is still legitimate until it is loaded.
    local cache_file = require('chat.sessions.storage').cache_dir
      .. session
      .. '.json'
    return vim.uv.fs_stat(cache_file) == nil
  end

  --- Drop a container binding whose session is gone.
  --- @param ctr table
  local function drop_stale_binding(ctr)
    local session = ctr and ctr.session
    if not session or not session_is_stale(session) then
      return
    end
    ctr.session = nil
    save_state()
    log.warn('[Lark] Dropped stale binding: ' .. session)
  end

  --- Workspace directory for a container, created and made usable on demand.
  ---
  --- Idempotent on purpose: it runs on every binding lookup, not only while a
  --- session is being created. `add_allowed_path` is runtime-only (it never
  --- touches the config file), so a chat directory registered in one run is
  --- unknown to the next one -- the file tools would then refuse it
  --- (`read_file`, `find_files`, every `git_*`) even though the session and its
  --- cwd came back from storage. Re-registering here keeps a restarted
  --- integration working, and re-creating the directory repairs one that was
  --- deleted in the meantime.
  --- @param chat_id string
  --- @param ctr table
  --- @return string|nil
  local function ensure_workspace(chat_id, ctr)
    local cwd = container_cwd(chat_id, ctr)
    if not cwd then
      return nil
    end
    if vim.fn.isdirectory(cwd) == 0 then
      -- The workspace has to exist before tools run in it: `read_file` /
      -- `find_files` reject a missing directory, and git commands fail there
      -- too.
      pcall(vim.fn.mkdir, cwd, 'p')
      if vim.fn.isdirectory(cwd) == 0 then
        log.warn('[Lark] Could not create workspace ' .. cwd)
        return nil
      end
    end
    -- A workspace created on demand must stay reachable by the file tools:
    -- `allowed_path` only knows the roots from config, so a freshly made chat
    -- directory would reject every `read_file` / `write_file`.
    require('chat.util').add_allowed_path(cwd)
    return cwd
  end

  --- Make sure a container owns a session.
  ---
  --- The main container keeps using the platform session (`state.session`), so
  --- `current_session()` / `set_session()` and everything built on them keep
  --- their meaning. Every other container must own one instead: the shared
  --- layer resolves a message's session through `get_binding()`, and an unbound
  --- container falls back to `current_session()` — a p2p message would then be
  --- answered inside the group's session, and the reply would be delivered to
  --- the configured group instead of the peer.
  ---
  --- A p2p container's session also gets its own working directory (see
  --- `container_cwd`), so two peers never edit the same tree.
  --- @param chat_id string
  --- @param ctr table
  --- @return string|nil
  local function ensure_container_session(chat_id, ctr)
    drop_stale_binding(ctr)

    -- Before the early return below, on purpose: a binding restored from the
    -- state file already has a session, and skipping this would leave its
    -- workspace unregistered -- every file tool refuses such a directory.
    local cwd
    if chat_id ~= main_chat_id() then
      cwd = ensure_workspace(chat_id, ctr)
    end

    if ctr.session then
      return ctr.session
    end
    if chat_id == main_chat_id() then
      return state.session
    end

    local id = require('chat.sessions').new_with_id(
      container_session_id(chat_id),
      cwd
    )
    if not id then
      log.error('[Lark] Failed to create a session for ' .. chat_id)
      return nil
    end

    ctr.session = id
    save_state()
    log.info('[Lark] Bound session ' .. id .. ' to ' .. chat_id)
    return id
  end

  --- Session a chat should talk in, falling back to the platform session.
  ---
  --- Binding happens here (on read) rather than while messages are being
  --- processed: a reply for a chat that never owned a session is impossible to
  --- route afterwards, so the binding must not depend on how far
  --- `handle_messages` got before a filter dropped the message.
  --- @param chat_id string|nil
  --- @return string|nil
  local function chat_session(chat_id)
    if not chat_id then
      return state.session
    end
    local ctr = state.containers[chat_id]
    if ctr then
      return ensure_container_session(chat_id, ctr)
    end
    if chat_id == main_chat_id() then
      return state.session
    end
    return nil
  end

  --------------------------------------------------
  -- Session management (platform level: meaning unchanged)
  --------------------------------------------------
  local function current_session()
    return state.session
  end

  --- Bind the platform session.
  ---
  --- `current_session()` stays the single value that `unbridge`, the HTTP routes
  --- and the window title rely on; the main container binding is kept in sync so
  --- replies and per-chat lookups agree.
  --- @param session string|nil
  local function set_session(session)
    state.session = session
    local main = main_chat_id()
    if main then
      local ctr = ensure_container(main)
      ctr.session = session
    end
    save_state()
  end

  --------------------------------------------------
  -- Bindings (Phase 2 of ideas/lark-acl-bindings.md)
  --------------------------------------------------
  -- Optional methods: the shared layer calls them only when they exist, so the
  -- other six integrations keep their exact current behaviour.

  --- Session bound to a chat, creating one on first use.
  ---
  --- The lookup is where the binding is established (see chat_session): the
  --- shared layer asks this while resolving a message, so a chat that never
  --- owned a session gets one before the reply is routed.
  --- @param chat_id string|nil
  --- @return string|nil
  local function get_binding(chat_id)
    if not chat_id then
      return nil
    end
    return chat_session(chat_id)
  end

  --- Bind one chat without touching the platform session.
  --- Used by the in-chat `/session` command and by the Neovim picker.
  --- @param chat_id string
  --- @param session string|nil
  --- @return boolean
  local function set_binding(chat_id, session)
    if not chat_id then
      return false
    end
    local ctr = ensure_container(chat_id)
    ctr.session = session
    if chat_id == main_chat_id() then
      state.session = session
    end
    save_state()
    return true
  end

  --- Every session reachable through a binding, main one included.
  --- `on_response` matches against this list, so a reply for a per-chat binding
  --- still finds its integration.
  --- @return string[]
  local function get_bound_sessions()
    local list, seen = {}, {}
    local function add(session)
      -- A stale binding is not a live route: listing it would keep
      -- `on_response` writing replies into a session that no longer exists.
      if type(session) == 'string' and not seen[session] then
        if session_is_stale(session) then
          return
        end
        seen[session] = true
        table.insert(list, session)
      end
    end
    add(state.session)
    for _, ctr in pairs(state.containers) do
      add(ctr.session)
    end
    table.sort(list)
    return list
  end

  --- Chat ids whose binding points at a session.
  ---
  --- Needed by `chat.bridge`: unbinding a session must clear the per-chat
  --- bindings too, and that requires enumerating them.
  --- @param session string|nil
  --- @return string[]
  local function get_chat_bindings(session)
    local list = {}
    if not session or session_is_stale(session) then
      return list
    end
    if state.session == session and main_chat_id() then
      table.insert(list, main_chat_id())
    end
    for chat_id, ctr in pairs(state.containers) do
      if ctr.session == session and chat_id ~= main_chat_id() then
        table.insert(list, chat_id)
      end
    end
    table.sort(list)
    return list
  end

  --- Bridge capabilities consumed by `chat.bridge`.
  ---
  --- Wiring only: the storage stays `state.session` + `containers[].session`,
  --- this table just lets the shared layer ask the questions without knowing
  --- which fields hold the answers.
  local bridge = {
    --- Platform-level session.
    session = function()
      return state.session
    end,

    --- Platform-level setter: keeps the main container in sync, unchanged.
    set_session = function(session)
      set_session(session)
    end,

    --- Session a chat talks in, creating one on first use.
    session_for_chat = function(chat_id)
      if not chat_id then
        return nil
      end
      return chat_session(chat_id)
    end,

    --- Bind one chat without touching the platform session.
    bind_chat = function(chat_id, session)
      if not chat_id then
        return false
      end
      return set_binding(chat_id, session)
    end,

    --- Chat ids bound to a session.
    chats = function(session)
      return get_chat_bindings(session)
    end,

    --- Every session reachable through a binding, main one included.
    --- Listing (`session()`) alone hides every per-chat (p2p) binding, so
    --- anything that enumerates sessions (the picker) reads this instead.
    sessions = function()
      return get_bound_sessions()
    end,
  }

  --------------------------------------------------
  -- Containers
  --------------------------------------------------
  --- All known containers, sorted by id for stable output (picker list).
  ---
  --- Health fields are read straight off the container record: a picker shows
  --- one row per chat, so it needs to know which chat is failing without
  --- reaching into the integration's internals. `fail_count == nil` means
  --- healthy -- a state file written before health tracking existed reads the
  --- same way.
  --- @return table[]
  ---   { chat_id, chat_type, peer, session, last_seen_time, main,
  ---     fail_count, last_error, permanent_error, next_retry_at }
  local function get_containers()
    local main = main_chat_id()
    local list = {}
    for chat_id, ctr in pairs(state.containers) do
      table.insert(list, {
        chat_id = chat_id,
        chat_type = ctr.chat_type or 'group',
        peer = ctr.peer,
        session = ctr.session,
        last_seen_time = ctr.last_seen_time,
        -- The main container mirrors `state.session` and is the one
        -- `:Chat bridge lark` addresses; it can not be dropped, so a picker
        -- needs to tell it apart from the rest.
        main = chat_id == main,
        fail_count = ctr.fail_count,
        last_error = ctr.last_error,
        permanent_error = ctr.permanent_error,
        next_retry_at = ctr.next_retry_at,
      })
    end
    table.sort(list, function(a, b)
      return a.chat_id < b.chat_id
    end)
    return list
  end

  --- Register a container so the poller starts reading it.
  --- @param chat_id string
  --- @param opts? table { chat_type = 'group'|'p2p', peer = string }
  --- @return boolean
  local function add_container(chat_id, opts)
    if not chat_id then
      return false
    end
    ensure_container(chat_id, opts)
    save_state()
    return true
  end

  --- Stop polling a chat and forget everything known about it.
  ---
  --- This is the escape hatch for a chat that can never be read again: the bot
  --- was kicked out (230002), the group was disbanded, or the id belongs to
  --- another tenant. Polling such a container fails identically forever, and no
  --- automatic rule can decide to forget it -- `chat_id` may be the configured
  --- main chat, and silently dropping a binding would look like the
  --- conversation vanished. So removal is explicit (a picker key, a command).
  ---
  --- The bound session is *not* deleted: it is the user's history, and
  --- `sessions.delete()` is the only thing allowed to remove it. What is
  --- dropped is this integration's claim on it.
  ---
  --- The main container is refused: `state.session` mirrors
  --- `containers[main].session`, and the poller needs one container to exist at
  --- all. Re-pointing `integrations.lark.chat_id` is the way to replace it.
  --- @param chat_id string
  --- @return boolean removed, true when the container is gone
  local function remove_container(chat_id)
    if not chat_id then
      return false
    end
    if chat_id == main_chat_id() then
      log.warn(
        '[Lark] Refusing to drop the main container '
          .. chat_id
          .. ': change `integrations.lark.chat_id` instead'
      )
      return false
    end
    if not state.containers[chat_id] then
      return false
    end

    state.containers[chat_id] = nil
    save_state()
    log.info('[Lark] Dropped container ' .. chat_id)
    return true
  end

  return {
    ensure_container = ensure_container,
    container_cursor = container_cursor,
    set_container_cursor = set_container_cursor,
    session_to_chat = session_to_chat,
    container_session_id = container_session_id,
    session_is_stale = session_is_stale,
    ensure_container_session = ensure_container_session,
    chat_session = chat_session,
    current_session = current_session,
    set_session = set_session,
    get_binding = get_binding,
    set_binding = set_binding,
    get_bound_sessions = get_bound_sessions,
    get_chat_bindings = get_chat_bindings,
    bridge = bridge,
    get_containers = get_containers,
    add_container = add_container,
    remove_container = remove_container,
  }
end

return M

