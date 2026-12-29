local M = {}

local curl = require('chat.curl')
local log = require('chat.log')
local sessions = require('chat.sessions')
local tokens = require('chat.tokens')
local failover = require('chat.sessions.failover')

local sse_buffers = {}
local body_buffers = {}

-- jobid -> release generation. Both on_stdout and on_exit push their work
-- through vim.schedule, so an exit handler can run while stdout chunks are
-- still queued. Releasing the buffers (sse_buffers/body_buffers = nil) then
-- makes those deferred chunks insert into nil and throw
-- "bad argument #1 to 'insert' (table expected, got nil)". Each release
-- bumps the generation; a chunk drops itself when the generation it
-- captured on arrival is gone.
local released = {}

-- jobid -> true once any content / reasoning / tool delta was received.
-- Api-key errors before the first delta can be transparently retried with
-- another key (failover); after the first delta the output is visible and
-- must not be duplicated.
local streamed = {}

--- Compose the session error text for an API error response, appending the
--- auto-retry hint when one was claimed.
--- @param code string|number Error code / type from the payload
--- @param msg string Error message from the payload
--- @param hint string|nil Auto-retry hint (see chat.sessions.retry)
--- @return string
local function api_error_text(code, msg, hint)
  local text = string.format('API Error (%s): %s', code, msg)
  if hint then
    text = text .. '\n' .. hint
  end
  return text
end

--- Extract the thinking text of a streaming delta.
---
--- Providers disagree on the field name: DeepSeek style payloads use
--- `reasoning_content`, while OpenRouter streams the trace in `reasoning`
--- (often next to an equivalent `reasoning_details` array). Some gateways
--- only fill `reasoning_details`. Normalising here keeps the window display
--- working for every of them.
---
--- @param delta table decoded `choices[1].delta` object
--- @return string|nil text non-empty reasoning text, nil when absent
local function get_reasoning(delta)
  for _, field in ipairs({ 'reasoning_content', 'reasoning' }) do
    local value = delta[field]
    if type(value) == 'string' and #value > 0 then
      return value
    end
  end
  local details = delta.reasoning_details
  if type(details) == 'table' and details ~= vim.NIL then
    local parts = {}
    for _, item in ipairs(details) do
      if
        type(item) == 'table'
        and type(item.text) == 'string'
        and #item.text > 0
      then
        table.insert(parts, item.text)
      end
    end
    if #parts > 0 then
      return table.concat(parts, '')
    end
  end
  return nil
end

function M.on_stdout(id, data)
  -- Remember which buffer generation this chunk belongs to
  local generation = released[id] or 0
  if not sse_buffers[id] then
    sse_buffers[id] = {}
  end
  if not body_buffers[id] then
    body_buffers[id] = {}
  end
  vim.schedule(function()
    -- on_exit released the buffers while this chunk was still queued
    -- (fast job failure, user cancel): the chunk belongs to a finished
    -- turn, inserting into the detached tables would throw
    if (released[id] or 0) ~= generation then
      return
    end
    for _, line in ipairs(data) do
      log.debug(line)
      if vim.startswith(line, 'data:') then
        local v = line:sub(6)
        if v:sub(1, 1) == ' ' then
          v = v:sub(2)
        end
        table.insert(sse_buffers[id], v)
      elseif line == '' then
        if #sse_buffers[id] > 0 then
          local text = table.concat(sse_buffers[id], '\n')
          sse_buffers[id] = {}
          if vim.trim(text) == '[DONE]' then
            log.debug('handle data DONE')
          else
            local ok, chunk = pcall(vim.json.decode, text)
            if not ok then
              log.error('Failed to decode JSON: ' .. text)
            elseif chunk and chunk.choices and #chunk.choices > 0 then
              local choice = chunk.choices[1]
              if choice.delta then
                local delta = choice.delta
                local reasoning_text = get_reasoning(delta)
                if delta.tool_calls and delta.tool_calls ~= vim.NIL then
                  log.debug('handle tool_calls chunk')
                  streamed[id] = true
                  for _, tool_call in ipairs(delta.tool_calls) do
                    sessions.on_progress_tool_call(id, tool_call)
                  end
                elseif reasoning_text then
                  log.debug('handle reasoning content: ' .. reasoning_text)
                  streamed[id] = true
                  sessions.on_progress_reasoning_content(id, reasoning_text)
                elseif
                  delta.content
                  and delta.content ~= vim.NIL
                  and #delta.content > 0
                then
                  log.debug('handle content: ' .. delta.content)
                  streamed[id] = true
                  sessions.on_progress(id, delta.content)
                end
              end
              if choice.finish_reason and choice.finish_reason ~= vim.NIL then
                sessions.set_progress_finish_reason(id, choice.finish_reason)
              end
            elseif chunk.error then
              local error_msg = chunk.error.message or 'Unknown error'
              local error_code = chunk.error.code
                or chunk.error.type
                or 'unknown'
              local session = sessions.get_progress_session(id)
              local had_stream = streamed[id] ~= nil
              local no_reason = sessions.get_progress_finish_reason(id) == nil
              -- Api-key errors (rate limit / quota / server) rotate the key
              -- and transparently re-send the request; a UI notice is
              -- shown once the rotated request starts (multi-token
              -- support).
              local rotate = no_reason
                and failover.should(
                  id,
                  session,
                  error_code,
                  error_msg,
                  had_stream
                )
              -- mark() reads the job -> key binding for the notice, so it
              -- must run before report_error() consumes it
              if rotate then
                failover.mark(id, session, error_code, error_msg)
              else
                -- Nowhere to rotate to: a plain rate limit still clears on
                -- its own, so claim an auto-retry and say so in the error.
                -- The retry itself is armed at the very end of on_exit.
                local retry_hint = no_reason
                  and require('chat.sessions.retry').claim_api_retry(
                    id,
                    session,
                    error_code,
                    error_msg,
                    had_stream
                  )
                local message = {
                  error = api_error_text(error_code, error_msg, retry_hint),
                  created = os.time(),
                }
                sessions.append_message(session, message)
                require('chat.windows').on_message(session, message)
                -- Persist the error so a restart / crash does not lose
                -- the failed turn
                sessions.write_cache(session)
              end
              -- Cool the failed key down in both branches
              tokens.report_error(id, error_code, error_msg)
            else
              log.debug('Received chunk without choices: ' .. text)
            end

            if chunk and chunk.usage and chunk.usage ~= vim.NIL then
              log.debug('handle usage')
              sessions.set_progress_usage(id, chunk.usage)
            end
          end
        end
      elseif vim.startswith(line, ':') then
        -- SSE comment / keep-alive, e.g. OpenRouter's " OPENROUTER
        -- PROCESSING". It carries no payload and must never reach the body
        -- buffer: it would corrupt the trailing JSON document decoded on
        -- exit and log a bogus "Failed to decode JSON".
        log.debug('ignore sse comment: ' .. line)
      else
        table.insert(body_buffers[id], line)
      end
    end
  end)
end

function M.on_stderr(id, data)
  vim.schedule(function()
    for _, line in ipairs(data) do
      log.debug(string.format('jobid %d, stderr %s', id, line))
    end
  end)
end

function M.on_exit(id, code, signal)
  vim.schedule(function()
    local retry = require('chat.sessions.retry')
    local session = sessions.get_progress_session(id)
    if not session then
      log.warn('on_exit: session not found for job ' .. id .. ', cleaning up')
      sessions.on_progress_exit(id, code, signal)
      sse_buffers[id] = nil
      body_buffers[id] = nil
      released[id] = (released[id] or 0) + 1
      streamed[id] = nil
      failover.clear(id)
      retry.clear_api_retry(id)
      tokens.unbind(id)
      return
    end

    -- A rotation marked by the stream error handler must suppress the
    -- error message, connection retry and follow-up requests below
    local rotating = failover.is_pending(id)
    -- Same for a rate-limit auto-retry claimed while decoding the error
    -- payload: it is armed after cleanup, never raced into the dying job
    local api_retrying = retry.has_api_retry(id)
    local had_stream = streamed[id] ~= nil
    streamed[id] = nil

    if body_buffers[id] and #body_buffers[id] > 0 then
      local text = table.concat(body_buffers[id], '\n')

      body_buffers[id] = {}
      local ok, chunk = pcall(vim.json.decode, text)
      if not ok then
        log.error('Failed to decode JSON: ' .. text)
      elseif ok and chunk.error then
        local error_msg = chunk.error.message or 'Unknown error'
        local error_code = chunk.error.code or chunk.error.type or 'unknown'
        -- Decide the rotation BEFORE report_error() consumes the
        -- job -> key binding; should() reads it for the budget check
        -- and mark() for the UI notice
        local rotate = not rotating
          and not api_retrying
          and failover.should(id, session, error_code, error_msg, had_stream)
        if rotate then
          failover.mark(id, session, error_code, error_msg)
          rotating = true
        end
        local retry_hint
        if not rotating and not api_retrying then
          local hint = retry.claim_api_retry(
            id,
            session,
            error_code,
            error_msg,
            had_stream
          )
          if hint then
            api_retrying = true
            retry_hint = hint
          end
        end
        local message = {
          error = api_error_text(error_code, error_msg, retry_hint),
          created = os.time(),
        }
        sessions.append_message(session, message)
        require('chat.windows').on_message(session, message)
        sessions.write_cache(session)
        -- Cool the failed key down in both branches
        tokens.report_error(id, error_code, error_msg)
      elseif ok and chunk.code then
        local error_msg = chunk.msg or 'Unknown error'
        local error_code = chunk.code or chunk.type or 'unknown'
        -- Decide the rotation BEFORE report_error() consumes the
        -- job -> key binding; should() reads it for the budget check
        -- and mark() for the UI notice
        local rotate = not rotating
          and not api_retrying
          and failover.should(id, session, error_code, error_msg, had_stream)
        if rotate then
          failover.mark(id, session, error_code, error_msg)
          rotating = true
        end
        local retry_hint
        if not rotating and not api_retrying then
          local hint = retry.claim_api_retry(
            id,
            session,
            error_code,
            error_msg,
            had_stream
          )
          if hint then
            api_retrying = true
            retry_hint = hint
          end
        end
        local message = {
          error = api_error_text(error_code, error_msg, retry_hint),
          created = os.time(),
        }
        sessions.append_message(session, message)
        require('chat.windows').on_message(session, message)
        sessions.write_cache(session)
        -- Cool the failed key down in both branches
        tokens.report_error(id, error_code, error_msg)
      end
    end

    log.debug(string.format('job exit code %d signal %d', code, signal))
    local reason = sessions.get_progress_finish_reason(id)
    -- A reply that streamed nothing but reasoning content (no content, no
    -- tool call) has nothing worth committing: the identical request has to
    -- go out again, the same way a connection failure is retried. Truncated
    -- ('length') and tool-call rounds keep their own handling, which is why
    -- they are excluded. Decided before the dispatch below, because
    -- on_progress_done would otherwise flush the reasoning buffer into a
    -- content-less assistant message.
    local reasoning_only = code == 0
      and signal == 0
      and not rotating
      and not api_retrying
      and reason ~= 'length'
      and reason ~= 'tool_calls'
      and sessions.is_reasoning_only(id)
    if reason == 'stop' and not reasoning_only then
      sessions.on_progress_done(id)
      sessions.on_complete(session, id)
    elseif reason == 'tool_calls' then
      sessions.on_progress_tool_call_done(id)
    elseif reason == 'length' and code == 0 and signal == 0 then
      -- Only auto-continue on a clean exit. A cancelled (signal 2) or failed
      -- (code ~= 0) job must not spawn a follow-up request: the cancel and
      -- retry handlers below own that turn, and continuing here would race
      -- a retry into a second concurrent request.
      sessions.on_progress_partial(id)
      local continue = require('chat.sessions.continue')
      local jobid, hint = continue.continue(session)
      if not jobid and hint then
        local message = {
          error = hint,
          created = os.time(),
        }
        sessions.append_message(session, message)
        require('chat.windows').on_message(session, message)
        sessions.write_cache(session)
      end
    elseif
      code == 0
      and signal == 0
      and not rotating
      and not api_retrying
      and not reasoning_only
    then
      -- Any other terminal reason: content_filter, function_call,
      -- insufficient_system_resource, or a stream that ended without a
      -- finish_reason at all. The model already streamed a reply, so commit
      -- it to the history instead of dropping text the user saw on screen.
      -- An error reported for this turn (last message) owns the exit path.
      local pending = sessions.get_progress_message(session)
        or sessions.get_progress_reasoning_content(session)
      local session_messages = sessions.get_messages(session)
      local last = session_messages and session_messages[#session_messages]
      if pending and not (last and last.error) then
        sessions.on_progress_done(id)
        sessions.on_complete(session, id)
      end
    end
    sessions.on_progress_exit(id, code, signal)
    if session == require('chat.windows').current_session() then
      if not sessions.has_pending_async_tools(session) then
        require('chat.spinners').stop()
      end
    end
    if signal == 2 then
      -- User cancelled: drop any pending rotation or retry, the turn
      -- belongs to the user now
      failover.clear(id)
      retry.clear_api_retry(id)
      rotating = false
      api_retrying = false
      local message = {
        error = 'Request cancelled by user. Press r to retry.',
        created = os.time(),
      }
      sessions.append_message(session, message)
      require('chat.windows').on_message(session, message)
      sessions.write_cache(session)
    elseif code ~= 0 then
      -- Connection-level failures keep the retry module unless a key
      -- rotation is already pending
      if not rotating and not api_retrying then
        local retry_hint = retry.handle_exit_error(session, code)

        -- Always append error message (with retry hint if available)
        local error_msg = curl.get_error_message(code)
          or string.format(
            'Curl failed with exit code %d. Run `curl --help` for details.',
            code
          )

        if retry_hint then
          error_msg = error_msg .. '\n' .. retry_hint
        end

        local message = {
          error = error_msg,
          created = os.time(),
        }
        sessions.append_message(session, message)
        require('chat.windows').on_message(session, message)
        sessions.write_cache(session)
      end
    end
    if
      not rotating
      and not api_retrying
      and not reasoning_only
      and code == 0
      and signal == 0
      and reason ~= 'length'
    then
      local session_messages = sessions.get_messages(session)
      if
        #session_messages == 0 or session_messages[#session_messages].error
      then
        log.error('API error detected, skip sending tool results')
      else
        local messages = sessions.get_request_messages(session)
        -- The request ends with the context notice: judge by the real
        -- last message whether tool results are still in flight.
        local stripped =
          require('chat.context').strip_trailing_notice(messages)
        if stripped[#stripped].role == 'tool' then
          if not sessions.has_pending_async_tools(session) then
            sessions.send_tool_results(session)
          end
        else
          -- Turn is complete (content only, no pending tool results)
          -- Skip nudge if async tools are still running
          if not sessions.has_pending_async_tools(session) then
            sessions.nudge_if_dirty(session)
          end
        end
      end
    end

    -- Clean up buffers to prevent memory leak
    sse_buffers[id] = nil
    body_buffers[id] = nil
    released[id] = (released[id] or 0) + 1
    tokens.unbind(id)

    -- Everything is cleaned up: schedule the rotated request with the
    -- next api key
    if rotating then
      failover.consume(id, session)
    end
    -- Or the rate-limit retry claimed for this job
    if api_retrying then
      retry.consume_api_retry(id, session)
    end
    -- Or the reasoning-only reply seen above: nothing reached the history,
    -- so the identical request goes out again on the shared retry budget
    if reasoning_only then
      local hint = retry.handle_reasoning_only(session)
      if hint then
        local message = {
          error = retry.REASONING_ONLY_TEXT .. '\n' .. hint,
          created = os.time(),
        }
        sessions.append_message(session, message)
        require('chat.windows').on_message(session, message)
        sessions.write_cache(session)
      end
    end
  end)
end

return M

