--- Session-scoped path isolation.
---
--- `allowed_path` is one global tree, but a session does not own all of it: a
--- private workspace (`<cwd_root>/lark-<chat_id>`, `<cwd_root>/telegram-<id>`,
--- ...) belongs to exactly one session while still sitting *inside* that shared
--- root. The tree check alone therefore answers "allowed" for a neighbour's
--- private directory, so session A could read or overwrite session B's files:
--- the check was global, but the risk it guards against is per-session.
---
--- This module subtracts the working directories declared private by another
--- session from the tree. Ownership is explicit, never guessed from the path
--- shape: `sessions.new_with_id(id, cwd)` is the entry point integrations use
--- to give a chat its own workspace, and it records `cwd_private = true` on
--- the session. A guess on the directory layout would treat the project root
--- itself as somebody's private workspace whenever exactly one session happens
--- to sit there, locking the other sessions out of the whole tree.
---
--- Directories that are not marked private stay universally reachable: the
--- Neovim cwd every plain session starts in, and anything a session reached
--- through `/cwd`, are shared by design.
---
--- The session a check runs for comes from `tools.call`, which sets the scope
--- around every dispatch. No tool has to thread the session through by hand,
--- and a new tool inherits the rule for free.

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
    if normalized == dir or vim.startswith(normalized, dir .. '/') then
      return true
    end
  end
  return false
end

--- ripgrep `--glob` patterns that hide other sessions' workspaces from a
--- search rooted at `dir`.
---
--- The gate in `is_allowed_path` stops a tool from *addressing* a neighbour's
--- workspace, but a recursive search rooted at a shared ancestor would still
--- walk into it and return its contents (rg prints matching lines, not just
--- file names). Only a workspace strictly below the root needs a glob: a root
--- inside a workspace is already refused.
---@param dir string Search root (absolute path)
---@return string[] patterns, sorted so the command line stays stable
function M.session_exclude_globs(dir)
  local active = scoped_session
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

