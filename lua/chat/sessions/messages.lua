-- Session messages: append, get, request messages
local M = {}

local storage = require('chat.sessions.storage')
local util = require('chat.util')
local usage_util = require('chat.usage')

-- Messages already sanitized in this process, keyed weakly by table
-- reference.
--
-- Tool outputs (git commands, file reads) may contain bytes that are not
-- valid UTF-8 (e.g. GBK-encoded filenames), and vim.json.encode passes them
-- through, so strict providers reject the request body with
-- InvalidParameter.NonUTF8Body. Every message entering the history is
-- sanitized once; the registry avoids re-scanning all messages on every
-- request while still repairing caches written by older versions.
local sanitized = setmetatable({}, { __mode = 'k' })

--- Sanitize a string to valid UTF-8, replacing invalid byte sequences with
--- U+FFFD. Non-string values pass through unchanged.
---@param value any
---@return any
local function sanitize_value(value)
  if type(value) == 'string' then
    return util.sanitize_utf8(value)
  end
  return value
end

--- Sanitize a message's string fields in place: content, reasoning_content,
--- tool_calls arguments and image references. Runs at most once per message
--- table.
---@param message table
local function ensure_sanitized(message)
  if sanitized[message] then
    return
  end
  message.content = sanitize_value(message.content)
  message.reasoning_content = sanitize_value(message.reasoning_content)
  -- Images are references only (`path`, `media_type`); a filename from a
  -- GBK filesystem would otherwise make every request that resends the
  -- message fail to encode.
  if type(message.images) == 'table' then
    for _, image in ipairs(message.images) do
      if type(image) == 'table' then
        image.path = sanitize_value(image.path)
        image.media_type = sanitize_value(image.media_type)
      end
    end
  end
  if type(message.tool_calls) == 'table' then
    for _, tool_call in ipairs(message.tool_calls) do
      if
        type(tool_call) == 'table'
        and type(tool_call['function']) == 'table'
        and type(tool_call['function'].arguments) == 'string'
      then
        tool_call['function'].arguments =
          sanitize_value(tool_call['function'].arguments)
      end
    end
  end
  sanitized[message] = true
end

--- @class ChatAppendMessageOpt
--- @field notify? boolean Notify integrations about this assistant reply
---   (default true). Set false when the content is still incomplete, e.g. a
---   truncated response awaiting auto-continuation, so partial output never
---   reaches the chat platforms.

--- Appends a message to a session's message history
--- Updates usage statistics if provided and notifies integrations for assistant responses
--- @param session_id string The session identifier
--- @param message ChatMessage The message object to append
--- @param opts ChatAppendMessageOpt|nil
function M.append_message(session_id, message, opts)
  opts = opts or {}

  -- Sanitize to valid UTF-8 before storing, so invalid bytes from tool
  -- output never enter the request history or the session cache.
  ensure_sanitized(message)

  -- The message must already carry its content when appended: integrations
  -- are notified here, and only here (plus the single continuation-complete
  -- notification in progress.on_progress_done).
  if
    opts.notify ~= false
    and message.role == 'assistant'
    and message.content
    and message.content ~= ''
  then
    require('chat.integrations').on_response(session_id, message.content)
  end

  -- Record the time when user sends a message
  if message.role == 'user' then
    storage.sessions[session_id].last_user_message_time = os.time()
    -- A new user turn breaks any auto-continuation chain from a previous
    -- truncated response, so the continuation budget resets.
    require('chat.sessions.continue').reset(session_id)
  end

  table.insert(storage.sessions[session_id].messages, message)

  if message.usage then
    local s = storage.sessions[session_id]
    if s.usage then
      s.usage = usage_util.add(s.usage, message.usage)
    else
      -- Legacy/cleared session: rebuild the running total from the history
      -- so messages appended before the counter existed are not lost.
      s.usage = usage_util.sum(s.messages)
    end
  end
end

--- Retrieves all messages from a session's history
--- Returns a copy of the messages array with all message fields
--- @param session_id string The session identifier
--- @return table Array of message objects with all fields preserved
function M.get_messages(session_id)
  local message = {}
  for _, m in ipairs(storage.sessions[session_id].messages) do
    local copy = {
      role = m.role,
      content = m.content,
      reasoning_content = m.reasoning_content,
      images = m.images,
      tool_calls = m.tool_calls,
      tool_call_id = m.tool_call_id,
      created = m.created,
      on_complete = m.on_complete,
      usage = m.usage,
      error = m.error,
      notice = m.notice,
      tool_call_state = m.tool_call_state,
    }
    table.insert(message, copy)
  end
  return message
end

--- Deletes a message at the given index from a session's history
--- Forces usage statistics recalculation on next access
--- @param session_id string The session identifier
--- @param index integer The 1-based index of the message to delete
--- @return boolean True if deleted successfully, false if index is out of range
function M.delete_message(session_id, index)
  local messages = storage.sessions[session_id].messages
  if index < 1 or index > #messages then
    return false
  end
  table.remove(messages, index)
  -- Force usage recalculation on next access
  storage.sessions[session_id].usage = nil
  return true
end

--- Gets messages formatted for LLM API request
--- Prepends system prompt and user profile if configured, applies context truncation
--- All string content is sanitized to valid UTF-8, which also repairs history
--- polluted by non-UTF-8 tool output in legacy caches
--- reasoning_content is intentionally excluded: providers ignore or reject
--- reasoning on input, and resending it inflates token counts and breaks the
--- prefix cache (see the inline comment in the copy loop)
---
--- `images` travels as references (`{ path, media_type }`): the bytes are
--- read and base64-encoded by the protocol layer when it builds the request
--- body, so the history, the cache file and the prefix fingerprint all stay
--- tiny (see chat.protocol.images).
--- @param session_id string The session identifier
--- @return table Array of messages formatted for API request (system, user, assistant, tool roles only)
function M.get_request_messages(session_id)
  local message = {}
  local session = storage.sessions[session_id]

  if session.prompt and #session.prompt > 0 then
    -- A prompt loaded from a non-UTF-8 encoded file would break every
    -- request in this session; sanitize in place so the next cache write
    -- persists valid UTF-8.
    session.prompt = sanitize_value(session.prompt)
    table.insert(message, {
      role = 'system',
      content = session.prompt,
    })
  end

  -- Inject user profile as system context
  local profile_msg = require('chat.user').get_profile_system_message()
  if profile_msg then
    table.insert(message, {
      role = 'system',
      content = sanitize_value(profile_msg),
    })
  end

  for _, m in ipairs(session.messages) do
    if vim.tbl_contains({ 'user', 'assistant', 'tool' }, m.role) then
      -- Sanitize in place: repairs history polluted by non-UTF-8 tool
      -- output (e.g. git output with GBK-encoded filenames), healing
      -- legacy caches on the first request.
      ensure_sanitized(m)
      -- reasoning_content is deliberately NOT copied into requests:
      -- providers ignore or reject reasoning on input (DeepSeek docs:
      -- "the reasoning_content field in the input should be removed"),
      -- and providers that do not reject it still tokenize and bill it.
      -- Resending a reasoning-heavy window inflated requests by tens of
      -- thousands of tokens and made the request shape depend on which
      -- history path built it, breaking the provider prefix cache. The
      -- history keeps reasoning_content for UI display, the /messages
      -- endpoint and the get_history tool.
      table.insert(message, {
        role = m.role,
        content = m.content,
        images = m.images,
        tool_calls = m.tool_calls,
        tool_call_id = m.tool_call_id,
      })
    end
  end

  -- Apply context truncation
  local cfg = require('chat.config').config.context or {}
  if cfg.enable ~= false then
    local context = require('chat.context')
    message = context.truncate_messages(message, cfg)
  end

  return message
end

--- Search a session's messages for a text query.
---
--- Matches are case-insensitive literal substring matches against `content`
--- and `reasoning_content`. Returns the match count plus the 1-based indices
--- of the matching messages.
--- @param session_id string The session identifier
--- @param query string Non-empty search text
--- @return table|nil Result table { count, indices } or nil when the session
---   does not exist
function M.search_messages(session_id, query)
  local session = storage.sessions[session_id]
  if not session then
    return nil
  end

  -- Case-insensitive lookup via lowercased copy is byte-length stable for
  -- ASCII and CJK content (the common cases in chat history).
  local q = query:lower()
  local indices = {}

  for i, m in ipairs(session.messages) do
    local matched = false
    for _, field in ipairs({ 'content', 'reasoning_content' }) do
      local v = m[field]
      if type(v) == 'string' and v ~= '' then
        matched = v:lower():find(q, 1, true) ~= nil
        if matched then
          break
        end
      end
    end
    if matched then
      table.insert(indices, i)
    end
  end

  return { count = #indices, indices = indices }
end

return M

