-- lua/chat/tools/get_accessible_sessions.lua
-- 列出白名单里包含当前会话的会话

local M = {}

local util = require('chat.util')

---@class ChatToolsGetAccessibleSessionsAction
---@field include_preview? boolean Include the last message preview (default: true)
---@field limit? integer Maximum number of sessions to return (default: 20)

---@class ChatToolsGetAccessibleSessionsResult
---@field content? string Result content
---@field error? string Error message

--- Build one entry describing a session the caller may access.
--- @param id string Target session id
--- @param include_preview boolean Include a truncated last-message preview
--- @return table entry
local function build_entry(id, include_preview)
  local sessions = require('chat.sessions')
  local messages = sessions.get_messages(id) or {}

  local entry = {
    id = id,
    title = sessions.get_session_title(id) or '',
    cwd = sessions.getcwd(id) or '',
    provider = sessions.get_session_provider(id) or '',
    model = sessions.get_session_model(id) or '',
    message_count = #messages,
    in_progress = sessions.is_in_progress(id) and true or false,
  }

  if include_preview and #messages > 0 then
    local last = messages[#messages]
    local content = type(last.content) == 'string' and last.content or ''
    if content ~= '' then
      entry.last_message = {
        role = last.role,
        preview = util.utf8_truncate(content:gsub('[\r\n]+', ' '), 200),
      }
    end
  end

  return entry
end

--- List the sessions that granted the current session access.
---
--- A session appears here only when its own `allowed_sessions` whitelist
--- contains `ctx.session` (see `chat.sessions.list_accessible_sessions`):
--- access is granted by the session being read, never claimed by the caller.
--- @param action ChatToolsGetAccessibleSessionsAction
--- @param ctx ChatToolContext
--- @return ChatToolsGetAccessibleSessionsResult
function M.get_accessible_sessions(action, ctx)
  action = action or {}
  local sessions = require('chat.sessions')

  if not ctx or not ctx.session or not sessions.exists(ctx.session) then
    return { error = 'No active session.' }
  end

  -- The model writes this value, so a string or float must not raise.
  local limit = math.floor(tonumber(action.limit) or 20)
  if limit < 1 then
    limit = 1
  end

  local include_preview = action.include_preview
  if include_preview == nil then
    include_preview = true
  end

  local ids = sessions.list_accessible_sessions(ctx.session)

  local entries = {}
  for i = 1, math.min(#ids, limit) do
    table.insert(entries, build_entry(ids[i], include_preview))
  end

  return {
    content = vim.json.encode({
      session = ctx.session,
      total = #ids,
      returned = #entries,
      sessions = entries,
      note = #ids == 0
          and 'No session allows this session yet. Run /session-allow <session-id> inside the target session.'
        or nil,
    }),
  }
end

--- Get tool schema for LLM
--- @return table Tool schema
function M.scheme()
  return {
    type = 'function',
    ['function'] = {
      name = 'get_accessible_sessions',
      description = [[
List the other sessions that allow this session to access them.

A session appears in the result only when its own access whitelist
(`allowed_sessions`) contains the current session id. The whitelist is empty
by default, so a fresh session returns an empty list until the target session
grants access with `/session-allow <session-id>`.

Each entry carries: `id`, `title`, `cwd`, `provider`, `model`,
`message_count`, `in_progress` and (unless `include_preview=false`) a
truncated `last_message` preview.

Sessions listed here are exactly the ones `send_message_to_session` accepts.

Examples:
- @get_accessible_sessions
- @get_accessible_sessions limit=5
- @get_accessible_sessions include_preview=false
]],
      parameters = {
        type = 'object',
        properties = {
          include_preview = {
            type = 'boolean',
            description = 'Include a truncated preview of the last message (default: true)',
          },
          limit = {
            type = 'integer',
            description = 'Maximum number of sessions to return (default: 20)',
            minimum = 1,
          },
        },
        required = {},
      },
    },
  }
end

--- Format tool info for display
--- @param action string|table Action string (JSON) or table
--- @param ctx ChatToolContext
--- @return string Formatted info
function M.info(action, ctx)
  local arguments = action
  if type(action) == 'string' then
    local ok, decoded = pcall(vim.json.decode, action)
    if ok and type(decoded) == 'table' then
      arguments = decoded
    else
      return 'get_accessible_sessions'
    end
  end
  arguments = arguments or {}

  local parts = { 'get_accessible_sessions' }
  if arguments.limit then
    table.insert(parts, 'limit=' .. tostring(arguments.limit))
  end
  if arguments.include_preview == false then
    table.insert(parts, 'include_preview=false')
  end
  if ctx and ctx.session then
    table.insert(parts, 'session=' .. ctx.session)
  end
  return table.concat(parts, ' ')
end

return M

