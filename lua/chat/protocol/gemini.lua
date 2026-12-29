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

-- jobid -> true once any content delta was received. Api-key errors
-- before the first delta can be transparently retried with another key
-- (failover); after the first delta the output is visible and must not be
-- duplicated.
local streamed = {}

--- Compose the session error text for an API error response, appending the
--- auto-retry hint when one was claimed.
--- @param code string Error code (plus optional status) from the payload
--- @param msg string Error message from the payload
--- @param hint string|nil Auto-retry hint (see chat.sessions.retry)
--- @return string
local function api_error_text(code, msg, hint)
  local text = string.format('Gemini API Error (%s): %s', code, msg)
  if hint then
    text = text .. '\n' .. hint
  end
  return text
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

      -- Gemini uses JSON lines for streaming
      -- Format: {"candidates":[{"content":{"parts":[{"text":"..."}],"role":"model"},"finishReason":"STOP"}]}
      if line and #line > 0 then
        local ok, chunk = pcall(vim.json.decode, line)
        if not ok then
          -- Try accumulating if incomplete
          table.insert(sse_buffers[id], line)
        elseif chunk then
          if chunk.candidates and #chunk.candidates > 0 then
            local candidate = chunk.candidates[1]

            -- Handle content
            if candidate.content and candidate.content.parts then
              for _, part in ipairs(candidate.content.parts) do
                if part.text and #part.text > 0 then
                  log.debug('handle content: ' .. part.text)
                  streamed[id] = true
                  sessions.on_progress(id, part.text)
                end
              end
            end

            -- Handle finish reason
            if candidate.finishReason then
              -- Map Gemini finish reasons to standard format
              local finish_reason = candidate.finishReason:lower()
              if finish_reason == 'stop' then
                sessions.set_progress_finish_reason(id, 'stop')
              elseif finish_reason == 'max_tokens' then
                sessions.set_progress_finish_reason(id, 'length')
              elseif finish_reason == 'safety' then
                sessions.set_progress_finish_reason(id, 'content_filter')
              else
                sessions.set_progress_finish_reason(id, finish_reason)
              end
            end
          end

          -- Handle usage metadata
          if chunk.usageMetadata then
            sessions.set_progress_usage(id, {
              prompt_tokens = chunk.usageMetadata.promptTokenCount or 0,
              completion_tokens = chunk.usageMetadata.candidatesTokenCount
                or 0,
              total_tokens = chunk.usageMetadata.totalTokenCount or 0,
            })
          end

          -- Handle errors
          if chunk.error then
            local error_msg = chunk.error.message or 'Unknown error'
            local error_code = chunk.error.code or 'unknown'
            -- Gemini error status (e.g. RESOURCE_EXHAUSTED, UNAVAILABLE)
            -- carries the rate-limit signal, fold it into the detection text
            local status = chunk.error.status
            if type(status) == 'string' then
              error_code = error_code .. ' ' .. status
            end
            local session = sessions.get_progress_session(id)
            local had_stream = streamed[id] ~= nil
            local no_reason = sessions.get_progress_finish_reason(id) == nil
            -- Api-key errors (rate limit / quota / server) rotate the key
            -- and transparently re-send the request; a UI notice is shown
            -- once the rotated request starts (multi-token support).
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
          end
        end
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

    -- Handle accumulated buffer
    if sse_buffers[id] and #sse_buffers[id] > 0 then
      local text = table.concat(sse_buffers[id], '\n')
      local ok, chunk = pcall(vim.json.decode, text)
      if ok and chunk.error then
        local error_msg = chunk.error.message or 'Unknown error'
        local error_code = chunk.error.code or 'unknown'
        local status = chunk.error.status
        if type(status) == 'string' then
          error_code = error_code .. ' ' .. status
        end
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
    -- A reply that streamed nothing but thinking content (no text part, no
    -- tool call) has nothing worth committing: the identical request has to
    -- go out again, the same way a connection failure is retried. A
    -- truncated ('length') reply keeps its own continuation handling, which
    -- is why it is excluded. Decided before the dispatch below, because
    -- on_progress_done would otherwise flush the buffer into a content-less
    -- assistant message.
    local reasoning_only = code == 0
      and signal == 0
      and not rotating
      and not api_retrying
      and reason ~= 'length'
      and sessions.is_reasoning_only(id)
    if reason == 'stop' and not reasoning_only then
      sessions.on_progress_done(id)
      sessions.on_complete(session, id)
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
      -- Any other terminal reason: content_filter (safety), recitation, or a
      -- stream that ended without a finishReason at all. The model already
      -- streamed a reply, so commit it to the history instead of dropping
      -- text the user saw on screen. An error reported for this turn (last
      -- message) owns the exit path.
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
      require('chat.spinners').stop()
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
      -- rotation or a rate-limit retry is already pending
      if not rotating and not api_retrying then
        -- Check if error is retryable (connection failure or timeout)
        local retry_hint = retry.handle_exit_error(session, code)

        -- Always append error message (with retry hint if available)
        local error_msg = curl.get_error_message(code)
          or string.format('Curl failed with exit code %d', code)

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

    -- Turn is complete (content only, no pending tool results)
    -- Skip nudge if async tools are still running
    if
      not rotating
      and not api_retrying
      and not reasoning_only
      and code == 0
      and signal == 0
      and reason == 'stop'
    then
      if not sessions.has_pending_async_tools(session) then
        sessions.nudge_if_dirty(session)
      end
    end

    -- Clean up buffers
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

