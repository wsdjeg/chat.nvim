-- lua/chat/tools/send_message_to_session.lua
-- 向白名单中有当前会话的会话发送消息

local M = {}

---@class ChatToolsSendMessageToSessionAction
---@field session_id string Target session id
---@field content string Message content

---@class ChatToolsSendMessageToSessionResult
---@field content? string Result content
---@field error? string Error message

--- Send a message into another session's message queue.
---
--- The target session must have this session on its own access whitelist
--- (`allowed_sessions`): access is granted by the session being written to,
--- never claimed by the sender. The message travels through `chat.queue`, so
--- a busy target defers it until its current request finishes, and a `/name`
--- message is dispatched as a skill exactly like a typed one.
--- @param action ChatToolsSendMessageToSessionAction
--- @param ctx ChatToolContext
--- @return ChatToolsSendMessageToSessionResult
function M.send_message_to_session(action, ctx)
  action = action or {}
  local sessions = require('chat.sessions')

  if not ctx or not ctx.session or not sessions.exists(ctx.session) then
    return { error = 'No active session.' }
  end

  local target = action.session_id
  if type(target) ~= 'string' or vim.trim(target) == '' then
    return { error = 'session_id is required.' }
  end
  target = vim.trim(target)

  if target == ctx.session then
    return {
      error = 'Cannot send a message to the current session: ' .. target,
    }
  end

  if not sessions.exists(target) then
    return { error = 'Session not found: ' .. target }
  end

  if not sessions.is_session_allowed(target, ctx.session) then
    return {
      error = string.format(
        'Session %s does not allow this session (%s). '
          .. 'Run `/session-allow %s` inside that session first.',
        target,
        ctx.session,
        ctx.session
      ),
    }
  end

  local content = action.content
  if type(content) ~= 'string' or vim.trim(content) == '' then
    return { error = 'content is required.' }
  end

  -- Queued, not delivered inline: a busy target waits for its current request
  -- to finish, and the queue handles skill dispatch and the LLM request.
  require('chat.queue').push(target, {
    content = content,
    origin = 'tool',
  })

  local in_progress = sessions.is_in_progress(target)
  local content_out = string.format('Message queued to session %s.', target)
  if in_progress then
    content_out = content_out
      .. ' The session is in progress; it will be delivered when the current request finishes.'
  end
  return { content = content_out }
end

--- Get tool schema for LLM
--- @return table Tool schema
function M.scheme()
  return {
    type = 'function',
    ['function'] = {
      name = 'send_message_to_session',
      description = [[
Send a message to another session.

The target session must have the current session on its access whitelist.
The whitelist is empty by default: the target session opts in by running
`/session-allow <session-id>` (see get_accessible_sessions for the sessions
that already allow this one).

The message is queued into the target session's message queue. When the
target is not busy the queue processes it immediately; while it is streaming
a request the message waits until that request finishes. A message starting
with `/` is dispatched as a skill in the target session, the same as one
typed in its prompt window.

Examples:
- @send_message_to_session session_id="2024-01-15-10-30-00" content="Summarize what we discussed about the API refactor"
- @send_message_to_session session_id="2024-01-15-10-30-00" content="/clear"
]],
      parameters = {
        type = 'object',
        properties = {
          session_id = {
            type = 'string',
            description = 'Target session id that has this session on its access whitelist',
          },
          content = {
            type = 'string',
            description = 'Message content to send',
          },
        },
        required = { 'session_id', 'content' },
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
      return 'send_message_to_session'
    end
  end
  arguments = arguments or {}

  local parts = { 'send_message_to_session' }
  if arguments.session_id then
    table.insert(parts, 'session_id=' .. tostring(arguments.session_id))
  end
  if arguments.content then
    local display = require('chat.tool_display').format_message(arguments.content)
    if display ~= '' then
      table.insert(parts, display)
    end
  end
  return table.concat(parts, ' ')
end

return M

