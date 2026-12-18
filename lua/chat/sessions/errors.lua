-- Failures that happen without a job.
--
-- A request that never starts leaves nothing behind: no job id, no exit
-- handler, no progress entry. Reporting it only to the log made the turn look
-- like a silent hang -- the chat window stayed empty, a remote client (Nova)
-- kept its in-progress indicator forever, and the queue requeued the user
-- message on top of that, which kept `has_pending()` true and therefore the
-- session listed as `in_progress` for the HTTP API.
--
-- Everything a user cannot see is collected here: the reason becomes an error
-- message in the session history (visible in the result window, `GET
-- /messages` and the IM integrations), plus a `done` frame for SSE
-- subscribers so they drop their local in-progress state.
local M = {}

--- Fallback text when a caller has no more specific reason.
M.FALLBACK = 'Failed to start the request. Press r to retry.'

--- Append an error message to a session and make it visible everywhere.
--- @param session_id string The session identifier
--- @param message string|nil User-facing failure reason
--- @return table|nil msg The appended message, nil when the session is gone
function M.append(session_id, message)
  -- The storage table is the authoritative "session exists" check (that is
  -- exactly what `sessions.exists()` reads), and reading it directly keeps
  -- this helper safe in callers whose session bookkeeping is stubbed.
  local storage = require('chat.sessions.storage')
  if not storage.sessions[session_id] then
    return nil
  end

  local msg = {
    error = message or M.FALLBACK,
    created = os.time(),
  }
  require('chat.sessions.messages').append_message(session_id, msg)
  require('chat.windows').on_message(session_id, msg)
  storage.write_cache(session_id)

  -- The turn is finished even though nothing streamed: a subscribed client is
  -- waiting for `done` to clear its in-progress indicator, and the reason
  -- travels in the same frame so it can be shown without a history request.
  pcall(function()
    require('chat.http.sse').publish_done({
      session = session_id,
      complete = false,
      aborted = true,
      error = msg.error,
      content = '',
      reasoning_content = '',
    })
  end)

  return msg
end

return M

