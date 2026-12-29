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

-- jobid -> true once any content / thinking / tool delta was received.
-- Api-key errors before the first delta can be transparently retried with
-- another key (failover); after the first delta the output is visible and
-- must not be duplicated.
local streamed = {}

--- Compose the session error text for an API error response, appending the
--- auto-retry hint when one was claimed.
--- @param code string Error type from the payload
--- @param msg string Error message from the payload
--- @param hint string|nil Auto-retry hint (see chat.sessions.retry)
--- @return string
local function api_error_text(code, msg, hint)
  local text = string.format('Anthropic API Error (%s): %s', code, msg)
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

          if vim.trim(text) == '' then
            return
          end

          local ok, chunk = pcall(vim.json.decode, text)
          if not ok then
            log.error('Failed to decode JSON: ' .. text)
          elseif chunk then
            -- Handle different event types
            if chunk.type == 'message_start' then
              -- Handle usage info from message_start
              if chunk.message.usage then
                -- Normalize usage field names to match OpenAI format
                local normalized_usage = {
                  total_tokens = chunk.message.usage.input_tokens
                    + chunk.message.usage.output_tokens,
                  prompt_tokens = chunk.message.usage.input_tokens,
                  completion_tokens = chunk.message.usage.output_tokens,
                }
                sessions.set_progress_usage(id, normalized_usage)
              end
            elseif chunk.type == 'content_block_start' then
              -- Content block starting
              log.debug('content_block_start: ' .. chunk.index)
              -- Check if this is a tool_use block
              if
                chunk.content_block
                and chunk.content_block.type == 'tool_use'
              then
                log.debug('tool_use start: ' .. chunk.content_block.id)
                -- Initialize tool_use and pass to sessions
                local tool_use = {
                  id = chunk.content_block.id,
                  index = chunk.content_block.index or chunk.index,
                  type = 'function',
                  ['function'] = {
                    name = chunk.content_block.name,
                    arguments = '',
                  },
                }
                sessions.on_progress_tool_call(id, tool_use)
              end
            elseif chunk.type == 'content_block_delta' then
              -- Streaming content
              if chunk.delta and chunk.delta.type == 'text_delta' then
                if chunk.delta.text and #chunk.delta.text > 0 then
                  log.debug('handle text delta: ' .. chunk.delta.text)
                  streamed[id] = true
                  sessions.on_progress(id, chunk.delta.text)
                end
              elseif chunk.delta and chunk.delta.type == 'thinking_delta' then
                -- Thinking content streaming (similar to reasoning_content in OpenAI)
                if chunk.delta.thinking and #chunk.delta.thinking > 0 then
                  log.debug('handle thinking delta: ' .. chunk.delta.thinking)
                  streamed[id] = true
                  sessions.on_progress_reasoning_content(
                    id,
                    chunk.delta.thinking
                  )
                end
              elseif
                chunk.delta and chunk.delta.type == 'signature_delta'
              then
                -- Signature delta for thinking block (Moonshot/Kimi specific)
                -- This event appears at the end of a thinking block before content_block_stop
                -- No special handling needed, just acknowledge it
                log.debug('received signature_delta for thinking block')
              elseif
                chunk.delta and chunk.delta.type == 'input_json_delta'
              then
                -- Tool use streaming - accumulate JSON input (matching OpenAI protocol)
                log.debug('handle tool_input delta')
                if chunk.delta.partial_json then
                  streamed[id] = true
                  sessions.on_progress_tool_call(id, {
                    index = chunk.index,
                    ['function'] = {
                      arguments = chunk.delta.partial_json,
                    },
                  })
                end
              end
            elseif chunk.type == 'content_block_stop' then
              -- Content block finished
              log.debug('content_block_stop: ' .. chunk.index)
              -- Tool use completion is handled in on_exit when reason == 'tool_use'
            elseif chunk.type == 'message_delta' then
              -- Message update
              if chunk.delta and chunk.delta.stop_reason then
                sessions.set_progress_finish_reason(
                  id,
                  chunk.delta.stop_reason
                )
              end
              if chunk.usage then
                -- Normalize usage field names to match OpenAI format
                local normalized_usage = {
                  total_tokens = chunk.usage.total_tokens
                    or (chunk.usage.input_tokens + chunk.usage.output_tokens),
                  prompt_tokens = chunk.usage.input_tokens,
                  completion_tokens = chunk.usage.output_tokens,
                }
                sessions.set_progress_usage(id, normalized_usage)
              end
            elseif chunk.type == 'message_stop' then
              -- Message complete
              log.debug('message_stop')
              -- Only set finish_reason to 'stop' if not already set (e.g., by message_delta with 'tool_use')
              if not sessions.get_progress_finish_reason(id) then
                sessions.set_progress_finish_reason(id, 'stop')
              end
            elseif chunk.type == 'ping' then
              -- Keep-alive ping, ignore
              log.debug('received ping')
            elseif chunk.error then
              local error_msg = chunk.error.message or 'Unknown error'
              local error_type = chunk.error.type or 'unknown'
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
                  error_type,
                  error_msg,
                  had_stream
                )
              -- mark() reads the job -> key binding for the notice, so it
              -- must run before report_error() consumes it
              if rotate then
                failover.mark(id, session, error_type, error_msg)
              else
                -- Nowhere to rotate to: a plain rate limit still clears on
                -- its own, so claim an auto-retry and say so in the error.
                -- The retry itself is armed at the very end of on_exit.
                local retry_hint = no_reason
                  and require('chat.sessions.retry').claim_api_retry(
                    id,
                    session,
                    error_type,
                    error_msg,
                    had_stream
                  )
                local message = {
                  error = api_error_text(error_type, error_msg, retry_hint),
                  created = os.time(),
                }
                sessions.append_message(session, message)
                require('chat.windows').on_message(session, message)
                -- Persist the error so a restart / crash does not lose
                -- the failed turn
                sessions.write_cache(session)
              end
              -- Cool the failed key down in both branches
              tokens.report_error(id, error_type, error_msg)
            end
          end
        end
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
      if ok and chunk.error then
        local error_msg = chunk.error.message or 'Unknown error'
        local error_type = chunk.error.type or 'unknown'
        -- Decide the rotation BEFORE report_error() consumes the
        -- job -> key binding; should() reads it for the budget check
        -- and mark() for the UI notice
        local rotate = not rotating
          and not api_retrying
          and failover.should(id, session, error_type, error_msg, had_stream)
        if rotate then
          failover.mark(id, session, error_type, error_msg)
          rotating = true
        end
        local retry_hint
        if not rotating and not api_retrying then
          local hint = retry.claim_api_retry(
            id,
            session,
            error_type,
            error_msg,
            had_stream
          )
          if hint then
            api_retrying = true
            retry_hint = hint
          end
        end
        local message = {
          error = api_error_text(error_type, error_msg, retry_hint),
          created = os.time(),
        }
        sessions.append_message(session, message)
        require('chat.windows').on_message(session, message)
        sessions.write_cache(session)
        -- Cool the failed key down in both branches
        tokens.report_error(id, error_type, error_msg)
      end
    end

    log.debug(string.format('job exit code %d signal %d', code, signal))

    local reason = sessions.get_progress_finish_reason(id)
    log.debug('finish_reason: ' .. tostring(reason))
    -- A reply that streamed nothing but thinking content (no text block, no
    -- tool_use) has nothing worth committing: the identical request has to
    -- go out again, the same way a connection failure is retried. Truncated
    -- ('length') and tool rounds keep their own handling, which is why they
    -- are excluded. Decided before the dispatch below, because
    -- on_progress_done would otherwise flush the thinking buffer into a
    -- content-less assistant message.
    local reasoning_only = code == 0
      and signal == 0
      and not rotating
      and not api_retrying
      and reason ~= 'length'
      and reason ~= 'tool_use'
      and sessions.is_reasoning_only(id)
    if (reason == 'end_turn' or reason == 'stop') and not reasoning_only then
      sessions.on_progress_done(id)
      sessions.on_complete(session, id)
    elseif reason == 'tool_use' then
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
      -- Any other terminal reason: max_tokens, refusal, or a stream that
      -- ended without a stop_reason at all. The model already streamed a
      -- reply, so commit it to the history instead of dropping text the user
      -- saw on screen. An error reported for this turn (last message) owns
      -- the exit path.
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
      -- Match OpenAI protocol: only stop spinner if no pending async tools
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

    -- Send tool results back to server (same as OpenAI protocol)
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

--- Convert internal messages into the Anthropic wire shape.
---
--- User turns carrying `images` references are expanded here: the files are
--- read and base64-encoded at request time (see chat.protocol.images), so
--- the session history and the cache file keep only references.
---
--- @param messages table[] Internal request messages
--- @param session string|nil Session id, used for the image cwd and the
---   allowed-path check
--- @return string|nil system_prompt
--- @return table[] anthropic_messages
function M.convert_message(messages, session)
  local system_prompt = nil
  local anthropic_messages = {}
  local images = require('chat.protocol.images')
  local cwd = session and require('chat.sessions').getcwd(session) or nil
  for _, msg in ipairs(messages) do
    if msg.role == 'system' then
      -- Multiple system messages (session prompt + user profile) must be
      -- merged; overwriting here would silently drop all but the last.
      if system_prompt then
        system_prompt = system_prompt .. '\n\n' .. msg.content
      else
        system_prompt = msg.content
      end
    elseif msg.role == 'user' then
      local content = {}
      -- Text block first, then the image blocks: the same order the OpenAI
      -- and Gemini dialects use (see chat.protocol.images.apply), so a
      -- message looks the same in every provider's debug dump.
      if type(msg.content) == 'string' and msg.content ~= '' then
        table.insert(content, {
          type = 'text',
          text = msg.content,
        })
      end
      local refs = type(msg.images) == 'table' and msg.images or nil
      if refs and #refs > 0 then
        local parts, err = images.parts(refs, 'anthropic', cwd, session)
        if parts then
          for _, block in ipairs(parts) do
            table.insert(content, block)
          end
        else
          -- Validation runs in the protocol funnel before the provider is
          -- called, so this only fires when the file vanished in between.
          -- Keeping the turn alive with a note beats throwing out of the
          -- request builder, which would leave the user with no reply.
          log.error('Failed to load image: ' .. tostring(err))
          table.insert(content, {
            type = 'text',
            text = '[image unavailable: ' .. tostring(err) .. ']',
          })
        end
      end
      if #content == 0 then
        table.insert(content, {
          type = 'text',
          text = '',
        })
      end
      table.insert(anthropic_messages, {
        role = msg.role,
        content = content,
      })
    elseif msg.role == 'assistant' then
      local content = {}
      if msg.reasoning_content and msg.reasoning_content ~= '' then
        table.insert(content, {
          type = 'thinking',
          thinking = msg.reasoning_content,
          signature = msg.signature or '',
        })
      end
      if msg.tool_calls then
        for _, tool_call in ipairs(msg.tool_calls) do
          local input = {}
          if tool_call['function'].arguments then
            local ok, decoded =
              pcall(vim.json.decode, tool_call['function'].arguments)
            if ok and type(decoded) == 'table' then
              input = decoded
            else
              log.warn(
                'Failed to decode tool_call arguments: '
                  .. tostring(tool_call['function'].arguments)
              )
            end
          end
          table.insert(content, {
            type = 'tool_use',
            id = tool_call.id,
            name = tool_call['function'].name,
            input = input,
          })
        end
      end
      if msg.content and msg.content ~= '' then
        table.insert(content, {
          type = 'text',
          text = msg.content,
        })
      end
      table.insert(anthropic_messages, {
        role = msg.role,
        content = content,
      })
    elseif msg.role == 'tool' then
      -- Convert tool results
      -- Anthropic API expects tool_result content to be string or content blocks array
      table.insert(anthropic_messages, {
        role = 'user',
        content = {
          {
            type = 'tool_result',
            tool_use_id = msg.tool_call_id,
            content = {
              {
                type = 'text',
                text = msg.content,
              },
            },
          },
        },
      })
    end
  end

  return system_prompt, anthropic_messages
end

return M

