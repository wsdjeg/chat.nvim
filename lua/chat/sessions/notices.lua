-- UI-only notice lines.
--
-- A notice is a record with no `role`: it is stored in the session history
-- and rendered with the notice icon, so the information stays readable in the
-- result window, in `GET /messages` and in `@get_history` (`kind = "notice"`),
-- but `get_request_messages` skips every message without a role, so the model
-- never sees it.
--
-- That is what separates a notice from a receipt (`skills.notify`): a receipt
-- is a transient popup that vanishes as soon as it scrolls away, which is
-- right for a state change the user just made ("Title: x"), but wrong for a
-- state query whose ANSWER is the information the user came for.
--
-- Not to be confused with `chat.sessions.errors`, its sibling: an error marks
-- a turn that ended without a reply and therefore also publishes the SSE
-- `done` frame a remote client is waiting for. A notice is informational and
-- aborts nothing.
local M = {}

--- Append a notice line to a session and make it visible everywhere.
--- @param session_id string The session identifier
--- @param text string Notice text (kept out of the request messages)
--- @return table|nil msg The appended message, nil when the session is gone
---   or the text is empty
function M.append(session_id, text)
  -- The storage table is the authoritative "session exists" check (that is
  -- exactly what `sessions.exists()` reads), and reading it directly keeps
  -- this helper safe in callers whose session bookkeeping is stubbed.
  local storage = require('chat.sessions.storage')
  if not storage.sessions[session_id] then
    return nil
  end
  if type(text) ~= 'string' or text == '' then
    return nil
  end

  local msg = {
    notice = text,
    created = os.time(),
  }
  require('chat.sessions.messages').append_message(session_id, msg)
  require('chat.windows').on_message(session_id, msg)
  storage.write_cache(session_id)
  return msg
end

return M

