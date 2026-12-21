--- Session-scoped path isolation.
---
--- `allowed_path` in the config is the outer boundary: the tree the user
--- declared tools may touch. A session does not own all of it, though. When a
--- session starts, the roots it may use are narrowed to a single directory —
--- its own working directory, provided that directory sits inside one of the
--- configured roots (or is one of them). The result is stored in the session
--- cache as `allowed_paths`, an array (empty when the session's cwd is outside
--- the configured tree, which means the session may touch nothing).
---
--- That stored list is the authority for tool calls: `util.is_allowed_path`
--- answers from `session.allowed_paths` and consults the configured tree only
--- when there is no session to answer for. So a session created in
--- `/wsdjeg/abc` while the config allows `/wsdjeg/foo` carries an empty list
--- and is refused every file tool, and a session created in `/wsdjeg/foo/abc`
--- carries exactly `{'/wsdjeg/foo/abc'}` — its own directory, not the tree
--- around it.
---
--- Narrowing is what keeps two chats apart. A private workspace
--- (`<cwd_root>/lark-<chat_id>`, `<cwd_root>/telegram-<id>`, ...) belongs to
--- exactly one session, and a session sitting in `<cwd_root>/lark-a` reaches
--- that subtree only — neither its sibling nor the shared root above it. The
--- snapshot lives in the cache file, so a session reopened next week keeps the
--- jail it was created with; `/cwd` recomputes it for the new directory.
---
--- On top of the per-session list, a workspace another session declared
--- private (`cwd_private`) is subtracted, which still matters when one
--- session's list holds an ancestor of a neighbour's workspace.
---
--- Ownership is explicit, never guessed from the path shape:
--- `sessions.new_with_id(id, cwd)` is the entry point integrations use to give
--- a chat its own workspace, and it records `cwd_private = true` on the
--- session. A guess on the directory layout would treat the project root
--- itself as somebody's private workspace whenever exactly one session happens
--- to sit there, locking the other sessions out of the whole tree.
---
--- The session a check runs for is passed explicitly by every tool
--- (`util.is_allowed_path(path, ctx.session)`), and `tools.call` additionally
--- sets the scope around every dispatch so a caller that addresses no session
--- still gets the same answer for the walk helpers (`list_directory`,
--- `session_exclude_globs`).

local M = {}

--- Session id the current check runs for, or nil when there is no session
--- context (startup checks, config validation, callers that address no
--- session at all).
local scoped_session = nil

--- Set (or clear) the session scope for path checks.
---@param session string|nil Session id; nil or '' clears the scope
---@return string|nil previous Previous scope, to hand back and restore it
function M.set_session_scope(session)
  local previous = scoped_session
  scoped_session = type(session) == 'string' and session ~= '' and session
    or nil
  return previous
end

--- Session the current check runs for.
---@return string|nil
function M.get_session_scope()
  return scoped_session
end

--- Is `path` at or below `root`? Directory boundary aware: `/home/user/foo`
--- is not inside `/home/user/foobar`. A root of `/` keeps its own trailing
--- separator instead of getting a second one.
---@param path string Normalized absolute path
---@param root string Normalized absolute root
---@return boolean
local function is_inside(path, root)
  if path == root then
    return true
  end
  local prefix = root:sub(-1) == '/' and root or (root .. '/')
  return vim.startswith(path, prefix)
end

--- The roots configured by the user, normalized, as a list.
---
--- `allowed_path` accepts a string or a list; both shapes end up here as a
--- list so the rest of the module has one thing to iterate.
---@return string[]
local function configured_roots()
  local ok, config = pcall(require, 'chat.config')
  if not ok or type(config) ~= 'table' then
    return {}
  end
  if type(config.config) ~= 'table' then
    return {}
  end
  local allowed = config.config.allowed_path
  local list = {}
  if type(allowed) == 'string' then
    if allowed ~= '' then
      list[1] = allowed
    end
  elseif type(allowed) == 'table' then
    for _, entry in ipairs(allowed) do
      if type(entry) == 'string' and entry ~= '' then
        list[#list + 1] = entry
      end
    end
  end

  local normalized = {}
  for _, entry in ipairs(list) do
    normalized[#normalized + 1] = vim.fs.normalize(entry)
  end
  return normalized
end

--- Allowed roots a session gets when it starts in `cwd`.
---
--- One directory — the cwd itself — when that directory is inside a configured
--- root, otherwise none. A list rather than a scalar so the shape matches the
--- config option and can grow later without a cache migration.
---
--- The configured tree is *not* consulted for anything else here: a directory
--- the user did not allow yields an empty list, and `is_allowed_path` refuses
--- the path on the tree check anyway. Keeping the two layers independent means
--- a stale cache entry can never widen what the config permits.
---@param cwd string|nil Working directory of the session
---@return string[] roots
function M.roots_for_cwd(cwd)
  if type(cwd) ~= 'string' or cwd == '' then
    return {}
  end
  local normalized = vim.fs.normalize(cwd)
  for _, root in ipairs(configured_roots()) do
    if is_inside(normalized, root) then
      return { normalized }
    end
  end
  return {}
end

--- Record a session's allowed roots from its working directory.
---@param session_id string Session identifier
---@param cwd string|nil Working directory the session works in
---@return string[] roots The roots now stored on the session
function M.set_session_roots(session_id, cwd)
  local roots = M.roots_for_cwd(cwd)
  local ok, storage = pcall(require, 'chat.sessions.storage')
  if
    ok
    and type(storage) == 'table'
    and type(storage.sessions) == 'table'
  then
    local session = storage.sessions[session_id]
    if type(session) == 'table' then
      session.allowed_paths = roots
    end
  end
  return roots
end

--- Allowed roots of a session, as stored in its cache file.
---
--- A recorded value wins, so a session reopened later keeps the jail it was
--- created with. An **empty** one is derived from the cwd against the tree as
--- it stands now — that is what keeps a workspace registered at runtime
--- working: an integration directory that was outside `allowed_path` when the
--- session was created becomes a valid jail once `util.add_allowed_path` has
--- run, and a cwd still outside the tree derives to nothing.
---
--- `nil` means "no narrowing answer for this session", and there are two ways
--- to get there: an unknown id, or a record that carries neither roots nor a
--- directory (a synthetic session a caller filled with just the fields it
--- needed). Narrowing such a record to the empty set would refuse every path
--- for a session that was never given a place to work in.
---
--- An empty list is therefore the "nothing recorded" state, not a stored
--- verdict: a cwd the config does not allow derives to empty again, so such a
--- session may still touch nothing.
---@param session string|nil Session id, defaults to the current scope
---@return string[]|nil
function M.session_roots(session)
  local active = session
  if active == nil then
    active = scoped_session
  end
  if type(active) ~= 'string' or active == '' then
    return nil
  end

  local ok, storage = pcall(require, 'chat.sessions.storage')
  if not ok or type(storage) ~= 'table' then
    return nil
  end
  if type(storage.sessions) ~= 'table' then
    return nil
  end
  local record = storage.sessions[active]
  if type(record) ~= 'table' then
    return nil
  end

  local roots = {}
  if type(record.allowed_paths) == 'table' then
    for _, entry in ipairs(record.allowed_paths) do
      if type(entry) == 'string' and entry ~= '' then
        roots[#roots + 1] = vim.fs.normalize(entry)
      end
    end
  end
  if #roots > 0 then
    return roots
  end

  local cwd = record.cwd
  if type(cwd) ~= 'string' or cwd == '' then
    -- Neither roots nor a directory: nothing to narrow by.
    return nil
  end

  -- Nothing recorded, or recorded as empty: derive from the directory the
  -- session works in. This is also the migration path for a cache file written
  -- before the field existed.
  return M.roots_for_cwd(cwd)
end

--- Is `path` outside every root the session may use?
---@param path string Path to check (absolute)
---@param session string|nil Session to check for, defaults to the scope
---@return boolean
function M.is_outside_session_roots(path, session)
  if type(path) ~= 'string' or path == '' then
    return false
  end
  local roots = M.session_roots(session)
  if roots == nil then
    return false
  end

  local normalized = vim.fs.normalize(path)
  for _, root in ipairs(roots) do
    if is_inside(normalized, root) then
      return false
    end
  end
  return true
end

--- Working directories declared private by a session other than
--- `exclude_session`, keyed by normalized path: `{ [cwd] = true }`.
---
--- A directory claimed by two sessions means the same workspace was handed out
--- twice; it is not exclusive then, so it stays reachable by both. The
--- requesting session is left out: a session may always reach its own
--- workspace. `exclude_session` defaults to the current scope, so a caller
--- that thinks in terms of "this session's view" (`list_directory`,
--- `session_exclude_globs`) does not have to pass it explicitly.
---@param exclude_session string|nil Session that owns the check
---@return table<string, boolean>
function M.exclusive_session_cwds(exclude_session)
  if exclude_session == nil then
    exclude_session = scoped_session
  end
  local ok, storage = pcall(require, 'chat.sessions.storage')
  if not ok or type(storage) ~= 'table' then
    return {}
  end
  local sessions = storage.sessions
  if type(sessions) ~= 'table' then
    return {}
  end

  local owners = {} ---@type table<string, integer>
  local mine = {} ---@type table<string, boolean>

  for sid, s in pairs(sessions) do
    local cwd = type(s) == 'table' and s.cwd or nil
    if
      s.cwd_private == true
      and type(cwd) == 'string'
      and cwd ~= ''
    then
      local normalized = vim.fs.normalize(cwd)
      owners[normalized] = (owners[normalized] or 0) + 1
      if sid == exclude_session then
        mine[normalized] = true
      end
    end
  end

  local exclusive = {}
  for normalized, count in pairs(owners) do
    if count == 1 and not mine[normalized] then
      exclusive[normalized] = true
    end
  end
  return exclusive
end

--- Is `path` inside a workspace owned exclusively by another session?
---@param path string Path to check (absolute)
---@param session string|nil Session to check for, defaults to the scope
---@return boolean
function M.is_other_session_workspace(path, session)
  if type(path) ~= 'string' or path == '' then
    return false
  end
  local active = session
  if type(active) ~= 'string' or active == '' then
    active = scoped_session
  end
  if not active then
    return false
  end

  local normalized = vim.fs.normalize(path)
  for dir in pairs(M.exclusive_session_cwds(active)) do
    if is_inside(normalized, dir) then
      return true
    end
  end
  return false
end

--- ripgrep `--glob` patterns that hide other sessions' workspaces from a
--- search rooted at `dir`.
---
--- The gate in `is_allowed_path` stops a tool from *addressing* a neighbour's
--- workspace, and the per-session roots already refuse a root that lies inside
--- one — but a session whose cwd is an ancestor of a neighbour's workspace can
--- legitimately search that ancestor, and a recursive search would then walk
--- into the neighbour's directory and return its contents (rg prints matching
--- lines, not just file names). Only a workspace strictly below the root needs
--- a glob.
---@param dir string Search root (absolute path)
---@param session string|nil Session to check for, defaults to the scope
---@return string[] patterns, sorted so the command line stays stable
function M.session_exclude_globs(dir, session)
  local active = session
  if type(active) ~= 'string' or active == '' then
    active = scoped_session
  end
  if not active or type(dir) ~= 'string' or dir == '' then
    return {}
  end

  local root = vim.fs.normalize(dir):gsub('/+$', '')
  local globs = {}
  for other in pairs(M.exclusive_session_cwds(active)) do
    if vim.startswith(other, root .. '/') then
      globs[#globs + 1] = '!' .. other:sub(#root + 2) .. '/**'
    end
  end
  table.sort(globs)
  return globs
end

return M

