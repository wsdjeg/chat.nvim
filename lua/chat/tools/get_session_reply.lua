-- lua/chat/tools/get_session_reply.lua
-- 读取白名单中其他会话的最后一条助手回复（可等待目标忙完）

local M = {}

local util = require('chat.util')

---@class ChatToolsGetSessionReplyAction
---@field session_id string Target session id
---@field after_index? integer Only accept replies whose 0-based message index is greater than this (default -1 = any)
---@field wait_seconds? integer Wait up to this many seconds for the target to finish (default 0, max 300)
---@field max_bytes? integer Byte budget for the returned JSON (default 32768, allowed 2048-204800)

---@class ChatToolsGetSessionReplyResult
---@field content? string Result content
---@field error? string Error message
---@field mcp_tool_call_id? integer Synthetic async handle (waiting in progress)

-- Synthetic handle space for waits that outlive the tool call. Negative ids
-- mirror how MCP tools (and bitable's cold-token path) report asynchronous
-- work: the session framework accepts a `jobid` or an `mcp_tool_call_id` as
-- the async handle, and `cancel_progress` treats negative ids as non-job
-- handles. Starting well below the other allocators (MCP -1/-2, bitable
-- -1000000, lark http -2000000) keeps the spaces disjoint.
local HANDLE_BASE = -3000000
local next_handle = HANDLE_BASE
local pending_handles = {}

-- How often the wait loop re-checks the target. The target's own turn
-- finishes in seconds to minutes, so a few checks per second is plenty and
-- keeps the main loop responsive.
local POLL_INTERVAL = 300
local WAIT_SECONDS_MAX = 300

local DEFAULT_MAX_BYTES = 32 * 1024
local MAX_BYTES_LIMIT = 200 * 1024
local MIN_MAX_BYTES = 2048
-- Slack on the retry hint, same reason as get_history: the note grows when
-- it names a larger number, so under-estimating costs another round trip.
local REQUIRED_BYTES_PADDING = 128
-- Head of the in-flight reply returned while the target is still streaming.
local STREAMING_PREVIEW_BYTES = 1024

--- Encode the response, keeping the nullable fields present as JSON null.
--- Lua drops `nil` keys, but the shape is part of the contract: a caller
--- checks `reply == null`, never "the key is missing".
---@param response table
---@return string
local function encode(response)
  local out = {
    session_id = response.session_id,
    in_progress = response.in_progress,
    waited_ms = response.waited_ms,
    timed_out = response.timed_out,
    message_count = response.message_count,
    reply = response.reply or vim.NIL,
    streaming = response.streaming or vim.NIL,
    note = response.note or vim.NIL,
  }
  return vim.json.encode(out)
end

--- Find the last assistant message that carries content, at a 0-based index
--- greater than `after_index`. Bookkeeping entries (`on_complete`), user and
--- tool messages are skipped, as are assistant rounds that only carry tool
--- calls (their content is empty).
---@param messages table[] Target history
---@param after_index integer 0-based floor (default -1 accepts any reply)
---@return integer|nil index 0-based message index
---@return table|nil message
local function find_reply(messages, after_index)
  for i = #messages, 1, -1 do
    local index = i - 1
    if index <= after_index then
      return nil
    end
    local m = messages[i]
    if
      m.role == 'assistant'
      and type(m.content) == 'string'
      and m.content ~= ''
    then
      return index, m
    end
  end
  return nil
end

--- Names of the tools an assistant message called, for context.
---@param message table
---@return string[]
local function tool_call_names(message)
  local names = {}
  if type(message.tool_calls) ~= 'table' then
    return names
  end
  for _, call in ipairs(message.tool_calls) do
    local fn = type(call) == 'table' and call['function'] or nil
    local name = type(fn) == 'table' and fn.name or nil
    if type(name) == 'string' then
      table.insert(names, name)
    end
  end
  return names
end

--- True when the target has nothing left to do: no streaming request (nor
--- pending async tool, nor armed retry) and no queued message.
---@param target string Target session id
---@return boolean
local function target_is_idle(target)
  local sessions = require('chat.sessions')
  if sessions.is_in_progress(target) then
    return false
  end
  if require('chat.queue').has_pending(target) then
    return false
  end
  return true
end

--- Observe the target session once and build the response skeleton.
---@param target string Target session id
---@param after_index integer 0-based floor for acceptable replies
---@return table response
local function observe(target, after_index)
  local sessions = require('chat.sessions')
  local messages = sessions.get_messages(target) or {}

  local response = {
    session_id = target,
    in_progress = sessions.is_in_progress(target) and true or false,
    waited_ms = 0,
    timed_out = false,
    message_count = #messages,
    reply = nil,
    streaming = nil,
    note = nil,
  }

  local index, message = find_reply(messages, after_index)
  if message then
    local content = message.content
    response.reply = {
      index = index,
      created = message.created,
      content = content,
      content_truncated = false,
      original_bytes = #content,
      tool_calls = tool_call_names(message),
    }
  end

  -- Partial text of an in-flight reply. This is the target's transient state:
  -- an aborted turn drops it, so `in_progress` and `timed_out` are what tell
  -- the caller whether to keep waiting.
  local streaming = sessions.get_progress_message(target)
  if type(streaming) == 'string' and streaming ~= '' then
    response.streaming = {
      content = util.utf8_truncate(streaming, STREAMING_PREVIEW_BYTES),
      length = #streaming,
    }
  end

  return response
end

--- Explain why the response carries no reply (or why the wait gave up).
--- A reply that is present is final, so the wait outcome needs no note.
---@param response table Response built by observe()
---@param after_index integer 0-based floor that was applied
---@param idle boolean Target had nothing left to do
---@return string|nil note
local function note_for(response, after_index, idle)
  if response.reply then
    return nil
  end
  if response.timed_out then
    return string.format(
      'Timed out after %.1fs with no final reply yet. Call again with a '
        .. 'larger wait_seconds to keep waiting.',
      response.waited_ms / 1000
    )
  end

  local parts = {}
  if after_index >= 0 then
    table.insert(
      parts,
      string.format(
        'No assistant message with content after index %d.',
        after_index
      )
    )
  else
    table.insert(
      parts,
      'This session has no assistant message with content yet.'
    )
  end
  if response.streaming then
    table.insert(
      parts,
      'A reply is streaming right now (see streaming); call again with '
        .. 'wait_seconds to wait for the final text.'
    )
  elseif idle then
    table.insert(
      parts,
      'The session is idle: nothing more arrives unless it is sent a message.'
    )
  else
    table.insert(
      parts,
      'The session is busy; call again with wait_seconds to wait for the '
        .. 'final reply.'
    )
  end
  return table.concat(parts, ' ')
end

--- Encode the response within `max_bytes`, cutting `reply.content` when it
--- does not fit. The cut keeps the head of the text plus a note naming the
--- budget that would fit it whole, so a retry does not have to bisect.
---@param response table Response built by observe()
---@param max_bytes integer Byte budget for the whole encoded response
---@return string encoded JSON
local function encode_response(response, max_bytes)
  local encoded = encode(response)
  if #encoded <= max_bytes then
    return encoded
  end

  local reply = response.reply
  if not reply or type(reply.content) ~= 'string' or reply.content == '' then
    -- Nothing left to cut: the envelope alone exceeds the budget. Returning
    -- the response anyway beats hiding the state behind an error.
    return encoded
  end

  local original = reply.content
  local required = #encoded + REQUIRED_BYTES_PADDING
  local hint
  if required <= MAX_BYTES_LIMIT then
    hint = string.format('retry with max_bytes=%d', required)
  else
    hint = string.format(
      'it does not fit whole under the %d-byte ceiling',
      MAX_BYTES_LIMIT
    )
  end
  local note = string.format(
    '\n\n[Content truncated: reply is %d bytes, only the head fits the '
      .. '%d-byte result budget; %s.]',
    #original,
    max_bytes,
    hint
  )

  reply.original_bytes = #original
  reply.content_truncated = true

  -- Start from the measured overrun; JSON escaping (quotes, newlines) can
  -- inflate the encoded size, so the loop re-measures and shrinks again.
  local keep = #original - (#encoded - max_bytes) - #note - 16
  while keep > 0 do
    reply.content = util.utf8_truncate(original, keep) .. note
    encoded = encode(response)
    if #encoded <= max_bytes then
      return encoded
    end
    keep = keep - (#encoded - max_bytes) - 16
  end

  reply.content = note
  return encode(response)
end

--- Drop the wait state: close the timer and release the cancel handler.
---@param handle_id integer Synthetic handle
local function cleanup(handle_id)
  local state = pending_handles[handle_id]
  if not state then
    return
  end
  pending_handles[handle_id] = nil
  if state.timer then
    state.timer:stop()
    if not state.timer:is_closing() then
      state.timer:close()
    end
    state.timer = nil
  end
  require('chat.sessions.async').unregister_cancel_handler(handle_id)
end

--- Wait for the target to finish, then report its last reply.
---
--- Neovim must stay responsive, so the wait runs as an asynchronous tool: the
--- call returns a synthetic handle immediately and the answer arrives through
--- `ctx.callback` once the target is idle or the timeout expires.
---@param ctx ChatToolContext
---@param target string Target session id
---@param after_index integer 0-based floor for acceptable replies
---@param max_bytes integer Byte budget
---@param wait_seconds integer Maximum wait in seconds
---@return table handle `{ mcp_tool_call_id = <negative id> }`
local function start_wait(ctx, target, after_index, max_bytes, wait_seconds)
  local async = require('chat.sessions.async')
  local uv = vim.uv or vim.loop

  next_handle = next_handle - 1
  local handle_id = next_handle
  local handle = { mcp_tool_call_id = handle_id }
  local started = uv.hrtime()
  local timeout_ms = wait_seconds * 1000

  local state = {}
  pending_handles[handle_id] = state

  -- `/stop` (cancel_progress) invokes this instead of killing a job: stopping
  -- the timer releases the pending async entry, so no result is delivered.
  async.register_cancel_handler(handle_id, function()
    if not pending_handles[handle_id] then
      return false
    end
    cleanup(handle_id)
    return true
  end)

  local function elapsed_ms()
    return math.floor((uv.hrtime() - started) / 1e6)
  end

  local function deliver(timed_out)
    local response = observe(target, after_index)
    response.waited_ms = elapsed_ms()
    response.timed_out = timed_out
    response.note = note_for(response, after_index, target_is_idle(target))
    cleanup(handle_id)
    ctx.callback(vim.tbl_extend('force', handle, {
      content = encode_response(response, max_bytes),
    }))
  end

  local timer = uv.new_timer()
  state.timer = timer

  timer:start(
    POLL_INTERVAL,
    POLL_INTERVAL,
    vim.schedule_wrap(function()
      if not pending_handles[handle_id] then
        return -- cancelled
      end

      local sessions = require('chat.sessions')

      -- The requesting session is gone: there is nobody to receive a result,
      -- and delivering would append a tool message to a deleted session.
      if not ctx.session or not sessions.exists(ctx.session) then
        cleanup(handle_id)
        return
      end

      if not sessions.exists(target) then
        cleanup(handle_id)
        ctx.callback(vim.tbl_extend('force', handle, {
          error = 'Session not found: ' .. target,
        }))
        return
      end

      if target_is_idle(target) then
        deliver(false)
        return
      end

      if elapsed_ms() >= timeout_ms then
        deliver(true)
      end
    end)
  )

  return handle
end

--- Read the last assistant reply of another session, optionally waiting for
--- the target to finish its current turn.
---
--- The target session must have this session on its own access whitelist
--- (`allowed_sessions`): access is granted by the session being read, never
--- claimed by the caller.
--- @param action ChatToolsGetSessionReplyAction
--- @param ctx ChatToolContext
--- @return ChatToolsGetSessionReplyResult
function M.get_session_reply(action, ctx)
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
      error = 'Cannot read a reply from the current session: '
        .. target
        .. '. Use get_history for this session.',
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

  -- The model writes these values, so strings and floats must not raise.
  local after_index = math.floor(tonumber(action.after_index) or -1)
  if after_index < -1 then
    after_index = -1
  end

  local wait_seconds = math.floor(tonumber(action.wait_seconds) or 0)
  if wait_seconds < 0 then
    wait_seconds = 0
  end
  if wait_seconds > WAIT_SECONDS_MAX then
    wait_seconds = WAIT_SECONDS_MAX
  end

  local max_bytes = math.floor(tonumber(action.max_bytes) or DEFAULT_MAX_BYTES)
  if max_bytes < MIN_MAX_BYTES then
    max_bytes = MIN_MAX_BYTES
  end
  if max_bytes > MAX_BYTES_LIMIT then
    max_bytes = MAX_BYTES_LIMIT
  end

  -- Fast path: no wait requested, or the target already has nothing to do.
  -- Most calls land here and never touch the async machinery.
  if wait_seconds == 0 or target_is_idle(target) then
    local response = observe(target, after_index)
    response.note = note_for(response, after_index, target_is_idle(target))
    return { content = encode_response(response, max_bytes) }
  end

  return start_wait(ctx, target, after_index, max_bytes, wait_seconds)
end

--- Get tool schema for LLM
--- @return table Tool schema
function M.scheme()
  return {
    type = 'function',
    ['function'] = {
      name = 'get_session_reply',
      description = [[
Read the final assistant reply of another session.

The target session must have the current session on its access whitelist
(`allowed_sessions`); grant it with `/session-allow <session-id>` inside the
target session. Use get_accessible_sessions to list the sessions that already
allow this one.

Only the final answer counts: the last message with role `assistant` and
non-empty `content`. Bookkeeping entries, user and tool messages are skipped.
With `after_index` you require the reply to sit after a given 0-based message
index - pass the `message_count` returned by send_message_to_session so you
read the answer to that message instead of an older one.

`wait_seconds` waits for a busy target: the call returns as soon as the target
is idle (no streaming request, no queued messages) or the timeout expires.
Waiting runs as an asynchronous tool, so it never blocks Neovim and `/stop`
cancels it. Keep it modest and call again if `timed_out` is true.

Returns JSON: `session_id`, `in_progress`, `waited_ms`, `timed_out`,
`message_count`, `reply` (or null), `streaming` (partial text of an in-flight
reply, or null) and `note`. The reply content is capped by `max_bytes`
(default 32768, allowed 2048-204800); when cut, `content_truncated` is true
and `original_bytes` carries the full size.

Examples:
- @get_session_reply session_id="2024-01-15-10-30-00"
- @get_session_reply session_id="2024-01-15-10-30-00" wait_seconds=60
- @get_session_reply session_id="2024-01-15-10-30-00" after_index=12 wait_seconds=60
]],
      parameters = {
        type = 'object',
        properties = {
          session_id = {
            type = 'string',
            description = 'Target session id that has this session on its access whitelist',
          },
          after_index = {
            type = 'integer',
            description = 'Only accept a reply whose 0-based message index is greater than this (default -1: any reply)',
          },
          wait_seconds = {
            type = 'integer',
            description = 'Wait up to this many seconds for the target to become idle (default 0, max 300)',
          },
          max_bytes = {
            type = 'integer',
            description = 'Byte budget for the returned JSON (default 32768, allowed 2048-204800)',
          },
        },
        required = { 'session_id' },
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
      return 'get_session_reply'
    end
  end
  arguments = arguments or {}

  local parts = { 'get_session_reply' }
  if arguments.session_id then
    table.insert(parts, 'session_id=' .. tostring(arguments.session_id))
  end
  if arguments.after_index then
    table.insert(parts, 'after_index=' .. tostring(arguments.after_index))
  end
  if arguments.wait_seconds then
    table.insert(parts, 'wait_seconds=' .. tostring(arguments.wait_seconds))
  end
  return table.concat(parts, ' ')
end

return M

