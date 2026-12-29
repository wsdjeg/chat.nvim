-- Session progress: streaming output and job tracking
local M = {}

local job = require('job')
local continue = require('chat.sessions.continue')

local progress_reasoning_contents = {} ---@type table<string, string>
local progress_finish_reasons = {} ---@type table<string, string>
local progress_usage = {} ---@type table<string, table>
local jobid_session = {} ---@type table<integer, string>
local progress_messages = {} ---@type table<string, string>

--- Publish chat.nvim's own streaming state to the SSE subscribers.
---
--- Runs on every stream chunk, i.e. very often, so it must never be able to
--- break the message flow: a missing or broken SSE module, an encode failure
--- on invalid UTF-8, or a dead socket is always swallowed here. The hooks are
--- also what keeps `chat.http.sse` out of the provider path.
--- @param fn function Receives the sse module
local function publish(fn)
  local ok, sse = pcall(require, 'chat.http.sse')
  if not ok or not sse then
    return
  end
  -- Fast path: nobody subscribed, skip the payload entirely.
  local listening = false
  pcall(function()
    listening = sse.has_subscribers()
  end)
  if not listening then
    return
  end
  pcall(fn, sse)
end

--- Associates a session ID with a job ID for tracking streaming progress
--- @param session_id string The session identifier
--- @param jobid integer The job identifier for the streaming request
function M.set_session_jobid(session_id, jobid)
  if jobid > 0 then
    jobid_session[jobid] = session_id
  end
end

--- Retrieves the session ID associated with a job ID
--- @param jobid integer The job identifier
--- @return string|nil The session ID if found, nil otherwise
function M.get_progress_session(jobid)
  return jobid_session[jobid]
end

--- Retrieves the job ID of the request currently streaming for a session.
--- The reverse of get_progress_session(): callers that hold a session id
--- (e.g. the SSE snapshot) need the job id to read per-job streaming state.
--- A session runs one request at a time, so the first match is the one.
--- @param session_id string The session identifier
--- @return integer|nil The job id if a request is streaming, nil otherwise
function M.get_session_jobid(session_id)
  for jobid, sid in pairs(jobid_session) do
    if sid == session_id then
      return jobid
    end
  end
  return nil
end

--- Stores usage statistics for a job
--- @param jobid integer The job identifier
--- @param usage table Usage statistics table (prompt_tokens, completion_tokens, etc.)
function M.set_progress_usage(jobid, usage)
  progress_usage[jobid] = usage
  -- Feed provider-reported cache hits to the probe so `cache_stats()`
  -- exposes a hit ratio next to the prefix-divergence counters.
  local session_id = jobid_session[jobid]
  if session_id then
    local ok, probe = pcall(require, 'chat.sessions.cache_probe')
    if ok and probe then
      pcall(probe.record_usage, session_id, usage)
    end
  end
end

--- Retrieves usage statistics for a job
--- @param jobid integer The job identifier
--- @return table|nil Usage statistics table if available, nil otherwise
function M.get_progress_usage(jobid)
  return progress_usage[jobid]
end

--- Sets the finish reason for a streaming job
--- @param jobid integer The job identifier
--- @param reason string The finish reason (e.g., "stop", "length", "tool_calls")
function M.set_progress_finish_reason(jobid, reason)
  progress_finish_reasons[jobid] = reason
end

--- Gets the finish reason for a streaming job
--- @param jobid integer The job identifier
--- @return string|nil The finish reason if available, nil otherwise
function M.get_progress_finish_reason(jobid)
  return progress_finish_reasons[jobid]
end

--- Handles streaming text output from LLM response
--- Updates the progress message buffer and pushes text to the result window
--- @param jobid integer The job identifier for the streaming request
--- @param text string The text chunk received from the stream
function M.on_progress(jobid, text)
  local session_id = jobid_session[jobid]
  if session_id then
    local windows = require('chat.windows')

    if session_id == windows.current_session() then
      if
        not progress_messages[session_id]
        and not progress_reasoning_contents[session_id]
      then
        windows.push_text({
          is_start = true,
          content = text,
        })
      else
        if not progress_messages[session_id] then
          windows.push_text({
            content = '\n\n' .. text,
          })
        else
          windows.push_text({
            content = text,
          })
        end
      end
    end

    progress_messages[session_id] = (progress_messages[session_id] or '') .. text

    publish(function(sse)
      sse.publish_delta(session_id, 'content', text)
    end)
  end
end

--- Handles streaming reasoning content from LLM response (for models with reasoning tokens)
--- Updates the reasoning content buffer and pushes to the result window
--- @param jobid integer The job identifier for the streaming request
--- @param text string The reasoning text chunk received from the stream
function M.on_progress_reasoning_content(jobid, text)
  local session_id = jobid_session[jobid]
  if session_id then
    local windows = require('chat.windows')

    if session_id == windows.current_session() then
      if
        not progress_messages[session_id]
        and not progress_reasoning_contents[session_id]
      then
        windows.push_text({
          is_start = true,
          reasoning_content = text,
        })
      else
        windows.push_text({
          reasoning_content = text,
        })
      end
    end

    progress_reasoning_contents[session_id] = (
      progress_reasoning_contents[session_id] or ''
    ) .. text

    publish(function(sse)
      sse.publish_delta(session_id, 'reasoning_content', text)
    end)
  end
end

--- @class ChatProgressDoneOpt
--- @field tool_calls? ChatToolCall[]

--- Flush the in-flight response (content + reasoning) into an assistant
--- message. During an active continuation chain the content is appended to the
--- pending assistant message, so a truncated reply stays a single message.
--- Returns the target message, or nil if there is nothing to write.
--- @param session_id string The session identifier
--- @param opts ChatProgressDoneOpt|nil
--- @return table|nil
local function flush_progress(session_id, opts, notify)
  local has_content = progress_messages[session_id] ~= nil

  local reasoning_content
  if progress_reasoning_contents[session_id] then
    reasoning_content = progress_reasoning_contents[session_id]
    progress_reasoning_contents[session_id] = nil
  end

  local has_tool_calls = opts and opts.tool_calls and #opts.tool_calls > 0
  if not has_content and not reasoning_content and not has_tool_calls then
    return nil
  end

  -- Drain the streamed buffer before touching the message: append_message()
  -- notifies integrations from the message content, so the content has to be
  -- in place at append time. Filling it afterwards (as this used to) left
  -- message.content nil during the notification, so plain replies were never
  -- pushed to the chat platforms.
  local content
  if has_content then
    content = progress_messages[session_id]
    progress_messages[session_id] = nil
  end

  local pending = continue.get_pending(session_id)
  local message = pending
    or {
      role = 'assistant',
      created = os.time(),
    }

  if content and content ~= '' then
    message.content = (message.content or '') .. content
  end

  if reasoning_content and reasoning_content ~= '' then
    message.reasoning_content = (message.reasoning_content or '')
      .. reasoning_content
  end

  if has_tool_calls then
    message.tool_calls = opts.tool_calls
  end

  -- A pending message is already in the history: only new messages get
  -- appended. The continuation chain notifies integrations once, when it
  -- completes (see on_progress_done).
  if not pending then
    require('chat.sessions.messages').append_message(session_id, message, {
      notify = notify,
    })
  end

  return message
end

function M.on_progress_done(jobid, opts)
  local session_id = M.get_progress_session(jobid)

  -- Turn ended (text-only response, no tool calls): no further request will
  -- be sent for this turn, so drop the lazily activated tools. The next turn
  -- starts fresh from lazy loading (essential + find_tool). If this turn is
  -- later resumed (abort/retry/restart mid tool-call loop), the history scan
  -- re-includes the tools that were actually called.
  local has_tool_calls = opts and opts.tool_calls and #opts.tool_calls > 0
  if not has_tool_calls and session_id then
    require('chat.tools').clear_activated_tools(session_id)
  end

  local message = flush_progress(session_id, opts)

  -- If this completed a continuation chain, the assistant message was appended
  -- without content (to avoid pushing partial output to integrations); notify
  -- integrations of the now-complete content exactly once.
  if
    message
    and continue.get_pending(session_id) == message
    and message.content
    and message.content ~= ''
  then
    require('chat.integrations').on_response(session_id, message.content)
  end

  -- The unfinished message is now persisted: tell SSE subscribers to drop
  -- their local copy and render the final text from the history instead.
  if session_id then
    local finish_reason = progress_finish_reasons[jobid]
    publish(function(sse)
      sse.publish_done({
        session = session_id,
        complete = true,
        finish_reason = finish_reason,
        content = message and message.content or '',
        reasoning_content = message and message.reasoning_content or '',
        tool_calls = has_tool_calls and #opts.tool_calls or 0,
      })
    end)
  end

  -- A complete (non-truncated) response closes any continuation chain.
  continue.reset(session_id)

  -- Reset retry count on successful response
  require('chat.sessions.retry').reset_retry_count(session_id)

  -- A successful response also resets the api-key failover budget, so
  -- the next turn can rotate keys again
  require('chat.sessions.failover').reset(session_id)

  require('chat.sessions.storage').write_cache(session_id)
end

--- Handles a truncated response (finish_reason == "length"). Preserves the
--- partial output as the trailing assistant message so an auto-continuation
--- request can resume it directly, without a synthetic user message.
function M.on_progress_partial(jobid)
  local session_id = M.get_progress_session(jobid)
  if not session_id then
    return
  end

  -- Partial output must not reach the chat platforms: this is only a fragment
  -- of a reply that auto-continuation is still extending. The complete content
  -- is pushed once the chain finishes (see on_progress_done).
  local message = flush_progress(session_id, nil, false)
  if message then
    continue.set_pending(session_id, message)
  end

  -- The reply is *not* finished: the client must keep its buffer, because the
  -- continuation request appends more deltas to it. `content_length` lets a
  -- client that replaces state on every event stay in sync.
  publish(function(sse)
    sse.publish_partial({
      session = session_id,
      finish_reason = 'length',
      content_length = #(message and message.content or ''),
      reasoning_length = #(message and message.reasoning_content or ''),
      continuation = continue.get_count(session_id),
    })
  end)

  require('chat.sessions.storage').write_cache(session_id)
end

--- Handles job exit/cleanup when streaming ends or is interrupted
--- Clears all progress tracking data for the job
--- @param jobid integer The job identifier
--- @param code integer The exit code from the job
--- @param signal integer The signal that caused the exit (if any)
function M.on_progress_exit(jobid, code, signal)
  local session_id = M.get_progress_session(jobid)
  if session_id then
    -- Buffered output still present here means the request never reached
    -- on_progress_done: it was aborted (stopped by the user, a failing
    -- connection, a killed job) or died mid-stream. The content is discarded
    -- from memory, so the client has to drop its copy too -- otherwise it
    -- keeps showing a reply that is not in the history and will never be.
    if
      progress_messages[session_id] ~= nil
      or progress_reasoning_contents[session_id] ~= nil
    then
      publish(function(sse)
        sse.publish_done({
          session = session_id,
          complete = false,
          aborted = true,
          content = '',
          reasoning_content = '',
        })
      end)
    end

    progress_reasoning_contents[session_id] = nil
    progress_messages[session_id] = nil
  end
  progress_usage[jobid] = nil
  progress_finish_reasons[jobid] = nil
  jobid_session[jobid] = nil

  -- Only on_progress_tool_call_done clears the accumulated tool-call
  -- arguments, and an aborted or failed round never reaches it. Dropping them
  -- here keeps a dead round from leaking into the snapshot of a later request
  -- that reuses this job id.
  local ok, sess_tools = pcall(require, 'chat.sessions.tools')
  if ok and sess_tools then
    pcall(sess_tools.clear_job_tool_calls, jobid)
  end
end

--- Gets the current streaming message content for a session
--- @param session_id string The session identifier
--- @return string|nil The current message content being streamed, nil if none
function M.get_progress_message(session_id)
  return progress_messages[session_id]
end

--- Gets the current reasoning content for a session
--- @param session_id string The session identifier
--- @return string|nil The current reasoning content being streamed, nil if none
function M.get_progress_reasoning_content(session_id)
  return progress_reasoning_contents[session_id]
end

--- Detect a reply that carried nothing but reasoning content.
---
--- Some reasoning models stream their whole thinking block and then stop
--- without ever producing the answer: no content, no tool call. Committing
--- that would leave a content-less assistant message in the history and give
--- the user a turn with nothing to read, so the protocol exit handlers ask
--- this first and re-send the identical request instead.
---
--- Checked against the live progress buffers (not the history): the buffers
--- are still intact when the exit handler decides, and `on_progress_exit`
--- clears them afterwards.
--- @param jobid integer The job identifier
--- @return boolean True when the job streamed reasoning and nothing else
function M.is_reasoning_only(jobid)
  local session_id = jobid_session[jobid]
  if not session_id then
    return false
  end
  local content = progress_messages[session_id]
  if type(content) == 'string' and content ~= '' then
    return false
  end
  local reasoning = progress_reasoning_contents[session_id]
  if type(reasoning) ~= 'string' or reasoning == '' then
    return false
  end
  -- A tool call makes the turn actionable even without any text: the tool
  -- round continues on its own.
  local ok, sess_tools = pcall(require, 'chat.sessions.tools')
  if ok and sess_tools then
    local ok2, calls = pcall(sess_tools.get_job_tool_calls, jobid)
    if ok2 and type(calls) == 'table' and #calls > 0 then
      return false
    end
  end
  return true
end

--- Checks if a session has an active streaming request, pending async tools, or pending auto-retry
--- @param session_id string The session identifier
--- @return boolean True if the session has active progress, false otherwise
function M.is_in_progress(session_id)
  -- Check if there's an active job for this session
  for _, v in pairs(jobid_session) do
    if v == session_id then
      return true
    end
  end

  -- Check if there are pending async tools
  local async = require('chat.sessions.async')
  if async.has_pending_async_tools(session_id) then
    return true
  end

  -- Check if session is waiting for auto-retry
  local retry = require('chat.sessions.retry')
  if retry.is_retrying(session_id) then
    return true
  end

  return false
end

--- Checks whether a job is still running, treating job.nvim errors
--- (e.g. unknown job id) as not running.
--- @param jobid integer The job identifier
--- @return boolean True if the job is alive
local function is_job_alive(jobid)
  local ok, running = pcall(job.is_running, jobid)
  return ok and running == true
end

--- Force-finishes a pending async tool whose job already exited without
--- delivering a result. This happens when the tool's on_exit callback
--- crashed before invoking ctx.callback: job.nvim fires on_exit exactly
--- once, so kill() cannot re-fire it and the pending entry leaks forever,
--- leaving the session permanently "in progress" (stop/continue/send all
--- blocked). Appends a placeholder tool result so the assistant
--- tool_calls history stays valid for the next request, then releases
--- the pending entry.
--- @param session_id string The session identifier
--- @param jobid integer The dead job id (negative for MCP tools)
local function force_finish_dead_tool(session_id, jobid)
  local async = require('chat.sessions.async')
  local context = async.get_tool_context(session_id, jobid)

  if context and context.tool_call_id then
    local message = {
      role = 'tool',
      content = (context.tool_name or 'tool')
        .. ' was cancelled (job exited without delivering a result)',
      tool_call_id = context.tool_call_id,
      created = os.time(),
      tool_call_state = {
        name = context.tool_name,
        error = 'cancelled (job already exited)',
      },
    }
    require('chat.sessions.messages').append_message(session_id, message)
    require('chat.windows').on_tool_call_done(session_id, { message })
  end

  async.finish_async_tool(session_id, jobid)
end

--- Cancels any active streaming request, async tool calls, or pending auto-retry for a session
--- Stops LLM streaming jobs and cancels pending MCP tool requests
--- @param session_id string The session identifier
function M.cancel_progress(session_id)
  local function stop_spinner()
    if session_id == require('chat.windows').current_session() then
      require('chat.spinners').stop()
    end
  end

  -- Cancel any pending api-key failover rotation first
  require('chat.sessions.failover').cancel(session_id)

  -- Cancel any pending auto-retry first
  local retry = require('chat.sessions.retry')
  if retry.is_retrying(session_id) then
    retry.cancel_retry(session_id)
    stop_spinner()
    return
  end

  --- if the llm progress is running, stop llm progress and return
  for jobid, v in pairs(jobid_session) do
    if v == session_id then
      if is_job_alive(jobid) then
        job.stop(jobid, 2)
      else
        -- Dead job: its exit callback already fired once (possibly crashing
        -- before cleaning up), so kill() cannot re-fire it. Clear the
        -- leaked entry, otherwise is_in_progress keeps reporting this
        -- session busy forever and every action gets rejected.
        M.on_progress_exit(jobid, 0, 0)
        stop_spinner()
      end
      return
    end
  end

  local async = require('chat.sessions.async')
  local pending = async.pending_async_tools[session_id]

  -- Cancel MCP tool calls and async tool jobs
  if pending then
    async.cancelled_sessions[session_id] = true
    local ok, mcp = pcall(require('chat.mcp'))
    for _, id in ipairs(pending) do
      if id < 0 then
        -- Synthetic handle owned by a built-in tool that is waiting for a
        -- prerequisite (e.g. bitable fetching a tenant token). Let the tool
        -- abort first: firing the request anyway would write to the user's
        -- table after they cancelled. No callback follows, so release the
        -- pending entry right away.
        if async.cancel_handle(id) then
          force_finish_dead_tool(session_id, id)
        else
          local cancelled = false
          if ok and mcp then
            cancelled = mcp.cancel_request(id)
          end
          -- The MCP request is already gone (e.g. its callback crashed after
          -- completion but before ctx.callback was invoked): release the
          -- leaked pending entry directly.
          if not cancelled then
            force_finish_dead_tool(session_id, id)
          end
        end
      elseif is_job_alive(id) then
        job.stop(id, 2)
      else
        -- Dead job: on_exit already fired once (possibly crashing before
        -- invoking ctx.callback), kill() cannot re-fire it and the pending
        -- entry would leak forever, deadlocking the session. Force-finish
        -- to release the state.
        force_finish_dead_tool(session_id, id)
      end
    end

    -- Stop spinner
    stop_spinner()
  end
end

return M

