-- SSE tests: chat.nvim's own event stream of unfinished messages.
--
-- Covers the sse module (framing, subscriber bookkeeping, snapshot/publish),
-- the two routes (GET /stream and GET /sessions/{id}/stream), the chunked
-- response guard, and the progress/tool-call hooks that feed the stream.
--
-- These tests never open a real socket: the "client" is a table whose write()
-- records the bytes, so chunk framing and event payloads are asserted directly.
local lu = require('luaunit')
local job = require('job') -- test stub (interception mode)
local config = require('chat.config')
local sessions = require('chat.sessions')
local storage = require('chat.sessions.storage')
local progress = require('chat.sessions.progress')
local continue = require('chat.sessions.continue')
local sse = require('chat.http.sse')
local routes = require('chat.http.routes')
local response = require('chat.http.response')

local real_windows = package.loaded['chat.windows'] or require('chat.windows')

local API_KEY = 'sse-test-key'

--- Fake uv handle: records every write, tracks close state.
local function make_client()
  return {
    written = {},
    closed = false,
    is_closing = function()
      return false
    end,
    write = function(self, data, cb)
      self.written[#self.written + 1] = data
      if cb then
        cb()
      end
      return true
    end,
    close = function(self)
      self.closed = true
    end,
  }
end

--- Decode HTTP/1.1 chunked framing: return the payload of every chunk.
local function payloads(client)
  local list = {}
  for _, raw in ipairs(client.written) do
    local size, body = raw:match('^(%x+)\r\n(.-)\r\n$')
    if size then
      table.insert(list, body)
    end
  end
  return list
end

--- Joined chunk payloads, for substring assertions.
local function stream_text(client)
  return table.concat(payloads(client), '\x00')
end

--- Find the frame of a given event in the recorded payloads.
--- @return string|nil payload, table|nil decoded JSON
local function find_event(client, event)
  for _, body in ipairs(payloads(client)) do
    local head, data = body:match('^event: (%S+)\ndata: (.-)\n\n$')
    if head == event then
      local ok, decoded = pcall(vim.json.decode, data)
      return data, (ok and decoded or nil)
    end
  end
  return nil, nil
end

local sid_seq = 0

--- Create a session directly in storage (second-resolution ids from
--- sessions.new() collide when several tests run inside one second).
local function new_session()
  sid_seq = sid_seq + 1
  local sid = '2099-02-02-00-00-' .. string.format('%02d', sid_seq)
  storage.sessions[sid] = {
    id = sid,
    messages = {},
    provider = 'test-provider',
    model = 'test-model',
    cwd = vim.fn.getcwd(),
  }
  return sid
end

------------------------------------------------------------------------
-- module level
------------------------------------------------------------------------

TestSSEModule = {}

local test_storage_dir
local test_cache_dir

function TestSSEModule:setUp()
  test_storage_dir = vim.fn.tempname() .. '_sse_test/'
  vim.fn.mkdir(test_storage_dir, 'p')
  config.setup({
    provider = 'test-provider',
    model = 'test-model',
    storage_dir = test_storage_dir,
    allowed_path = vim.fn.getcwd(),
    memory = {
      enable = true,
      storage_dir = test_storage_dir .. 'memory/',
    },
    http = {
      host = '127.0.0.1',
      port = 9878,
      api_key = API_KEY,
      sse = {
        enable = true,
        -- No keep-alive timer in tests: nothing to flush while assertions run
        keepalive = 0,
        max_subscribers = 3,
      },
    },
  })

  test_cache_dir = vim.fn.tempname() .. '_sse_cache/'
  sessions.set_cache_dir(test_cache_dir)

  sse.shutdown()
  job.intercept()
end

function TestSSEModule:tearDown()
  sse.shutdown()
  job.reset()
  require('chat.sessions.async').pending_async_tools = {}
  require('chat.sessions.async').cancelled_sessions = {}
  if test_cache_dir and vim.fn.isdirectory(test_cache_dir) == 1 then
    vim.fn.delete(test_cache_dir, 'rf')
  end
  vim.fn.delete(storage.trash_dir, 'rf')
  if test_storage_dir and vim.fn.isdirectory(test_storage_dir) == 1 then
    vim.fn.delete(test_storage_dir, 'rf')
  end
end

function TestSSEModule:test_chunk_framing()
  lu.assertEquals('5\r\nhello\r\n', sse._chunk('hello'))
  -- lowercase hex length, matching what HTTP/1.1 clients expect
  lu.assertEquals('10\r\n' .. string.rep('x', 16) .. '\r\n', sse._chunk(
    string.rep('x', 16)
  ))
end

function TestSSEModule:test_format_event_table_payload()
  local frame = sse.format_event('delta', {
    session = 's1',
    content = 'hi',
  })
  local head, data = frame:match('^event: (%S+)\ndata: (.-)\n\n$')
  lu.assertEquals('delta', head)
  local decoded = vim.json.decode(data)
  lu.assertEquals('s1', decoded.session)
  lu.assertEquals('hi', decoded.content)
end

function TestSSEModule:test_format_event_never_breaks_the_data_line()
  -- JSON escapes newlines, so a multi-line chunk cannot split the frame
  local frame = sse.format_event('delta', {
    session = 's1',
    content = 'line1\nline2\r\nline3',
  })
  local lines = vim.split(frame, '\n')
  lu.assertEquals(4, #lines) -- event:, data:, blank, (trailing)
  lu.assertStrContains(frame, '\n\n')
end

function TestSSEModule:test_format_event_string_payload()
  local frame = sse.format_event('ping', 'raw')
  lu.assertEquals('event: ping\ndata: raw\n\n', frame)
end

function TestSSEModule:test_has_subscribers_and_count()
  lu.assertFalse(sse.has_subscribers())
  lu.assertEquals(0, sse.subscriber_count())

  local c = make_client()
  local sub = sse.subscribe(c)
  lu.assertNotNil(sub)
  lu.assertTrue(sse.has_subscribers())
  lu.assertEquals(1, sse.subscriber_count())

  sse.close(sub)
  lu.assertFalse(sse.has_subscribers())
  lu.assertEquals(0, sse.subscriber_count())
end

function TestSSEModule:test_can_subscribe_respects_enable_flag()
  config.config.http.sse.enable = false
  local ok, err = sse.can_subscribe()
  lu.assertFalse(ok)
  lu.assertStrContains(err, 'disabled')
  lu.assertNil(sse.subscribe(make_client()))
  config.config.http.sse.enable = true
end

function TestSSEModule:test_can_subscribe_respects_max_subscribers()
  for _ = 1, 3 do
    lu.assertNotNil(sse.subscribe(make_client()))
  end
  local ok, err = sse.can_subscribe()
  lu.assertFalse(ok)
  lu.assertStrContains(err, 'too many SSE subscribers')
  lu.assertNil(sse.subscribe(make_client()))
  lu.assertEquals(3, sse.subscriber_count())
end

function TestSSEModule:test_close_terminates_chunked_body()
  local c = make_client()
  local sub = sse.subscribe(c)
  sse.close(sub)
  -- The last write is the zero-length chunk that ends the body
  lu.assertEquals('0\r\n\r\n', c.written[#c.written])
end

function TestSSEModule:test_hello_sends_retry_then_snapshot()
  local sid = new_session()
  local c = make_client()
  local sub = sse.subscribe(c)
  sse.hello(sub)

  lu.assertEquals('retry: ' .. tostring(sse.RETRY_MS) .. '\n\n', payloads(c)[1])

  local raw, decoded = find_event(c, 'snapshot')
  lu.assertNotNil(raw)
  lu.assertNotNil(decoded)
  lu.assertEquals('table', type(decoded.sessions))
end

function TestSSEModule:test_describe_includes_pending_continuation()
  local sid = new_session()
  local jobid = job.start('curl mock', {})
  progress.set_session_jobid(sid, jobid)

  -- A truncated fragment is stored on the pending message; the running
  -- request keeps appending into the progress buffer.
  continue.set_pending(sid, {
    role = 'assistant',
    content = 'first fragment',
    reasoning_content = 'think-1',
  })
  progress.on_progress(jobid, ' + second')

  local entry = sse.describe(sid)
  lu.assertEquals('first fragment + second', entry.content)
  lu.assertEquals('think-1', entry.reasoning_content)
  lu.assertEquals(sid, entry.session)
  lu.assertEquals('test-provider', entry.provider)

  continue.reset(sid)
  progress.on_progress_exit(jobid, 0, 0)
end

function TestSSEModule:test_describe_returns_nil_for_unknown_session()
  lu.assertNil(sse.describe('does-not-exist'))
end

function TestSSEModule:test_snapshot_lists_generating_sessions_only()
  local active = new_session()
  local idle = new_session()

  local jobid = job.start('curl mock', {})
  progress.set_session_jobid(active, jobid)
  progress.on_progress(jobid, 'streaming')

  local entries = sse.snapshot()
  local ids = {}
  for _, e in ipairs(entries) do
    ids[e.session] = true
  end
  lu.assertTrue(ids[active], 'in-progress session must be in the snapshot')
  lu.assertNil(ids[idle], 'idle session must not be in the snapshot')

  -- Session filter narrows the result to one session
  lu.assertEquals(1, #sse.snapshot(active))
  lu.assertEquals(active, sse.snapshot(active)[1].session)

  progress.on_progress_exit(jobid, 0, 0)
end

function TestSSEModule:test_snapshot_keeps_continuation_between_requests()
  local sid = new_session()

  -- Between two continuation requests there is no live job, but the reply is
  -- unfinished: the snapshot must still carry it, otherwise a client that
  -- (re)connects in that gap would lose the partial answer.
  continue.set_pending(sid, {
    role = 'assistant',
    content = 'partial answer',
  })

  local entries = sse.snapshot()
  lu.assertEquals(1, #entries)
  lu.assertEquals('partial answer', entries[1].content)
  lu.assertFalse(entries[1].in_progress)

  continue.reset(sid)
end

------------------------------------------------------------------------
-- tool calls in the snapshot
--
-- `tool_call` events are incremental, so a client subscribing in the middle
-- of a tool round cannot rebuild the arguments already streamed. The snapshot
-- therefore carries the accumulated fragments; these tests pin that down.
------------------------------------------------------------------------

function TestSSEModule:test_describe_includes_streaming_tool_calls()
  local sid = new_session()
  local jobid = job.start('curl mock', {})
  progress.set_session_jobid(sid, jobid)
  local sess_tools = require('chat.sessions.tools')

  sess_tools.on_progress_tool_call(jobid, {
    index = 0,
    id = 'call_1',
    type = 'function',
    ['function'] = { name = 'read_file', arguments = '{"path":' },
  })
  sess_tools.on_progress_tool_call(jobid, {
    index = 0,
    ['function'] = { arguments = '"README.md"}' },
  })

  local entry = sse.describe(sid)
  lu.assertEquals(1, #entry.tool_calls)
  lu.assertEquals(0, entry.tool_calls[1].index)
  lu.assertEquals('call_1', entry.tool_calls[1].id)
  lu.assertEquals('read_file', entry.tool_calls[1].name)
  -- Both fragments, concatenated: the whole point of the snapshot path
  lu.assertEquals('{"path":"README.md"}', entry.tool_calls[1].arguments)

  sess_tools.clear_job_tool_calls(jobid)
  progress.on_progress_exit(jobid, 0, 0)
end

function TestSSEModule:test_describe_tool_calls_empty_without_live_job()
  local sid = new_session()
  local entry = sse.describe(sid)
  -- Always an array, never nil: a client can iterate unconditionally
  lu.assertEquals('table', type(entry.tool_calls))
  lu.assertEquals(0, #entry.tool_calls)
end

function TestSSEModule:test_get_job_tool_calls_orders_by_index()
  local sid = new_session()
  local jobid = job.start('curl mock', {})
  progress.set_session_jobid(sid, jobid)
  local sess_tools = require('chat.sessions.tools')

  -- Anthropic starts its tool call index at 1, and a parallel round may emit
  -- later indices first: the accessor must not depend on arrival order.
  sess_tools.on_progress_tool_call(jobid, {
    index = 2,
    id = 'b',
    ['function'] = { name = 'second', arguments = '{}' },
  })
  sess_tools.on_progress_tool_call(jobid, {
    index = 1,
    id = 'a',
    ['function'] = { name = 'first', arguments = '{}' },
  })

  local entries = sess_tools.get_job_tool_calls(jobid)
  lu.assertEquals(2, #entries)
  lu.assertEquals(1, entries[1].index)
  lu.assertEquals('first', entries[1].name)
  lu.assertEquals(2, entries[2].index)
  lu.assertEquals('second', entries[2].name)

  -- Copies: a client-side mutation must not corrupt the streaming state
  entries[1].name = 'mutated'
  lu.assertEquals('first', sess_tools.get_job_tool_calls(jobid)[1].name)

  sess_tools.clear_job_tool_calls(jobid)
  progress.on_progress_exit(jobid, 0, 0)
end

function TestSSEModule:test_get_job_tool_calls_empty_for_unknown_job()
  local entries = require('chat.sessions.tools').get_job_tool_calls(-1)
  lu.assertEquals('table', type(entries))
  lu.assertEquals(0, #entries)
end

function TestSSEModule:test_on_progress_exit_clears_leaked_tool_calls()
  local sid = new_session()
  local jobid = job.start('curl mock', {})
  progress.set_session_jobid(sid, jobid)
  local sess_tools = require('chat.sessions.tools')

  -- An aborted round never reaches on_progress_tool_call_done, so the
  -- fragments would leak into the snapshot of a later request reusing this
  -- job id.
  sess_tools.on_progress_tool_call(jobid, {
    index = 0,
    id = 'call_1',
    ['function'] = { name = 'read_file', arguments = '{"path":' },
  })
  progress.on_progress_exit(jobid, 2, 0)

  lu.assertEquals(0, #sess_tools.get_job_tool_calls(jobid))
end

function TestSSEModule:test_snapshot_carries_streaming_tool_calls()
  local sid = new_session()
  local jobid = job.start('curl mock', {})
  progress.set_session_jobid(sid, jobid)
  local sess_tools = require('chat.sessions.tools')

  sess_tools.on_progress_tool_call(jobid, {
    index = 0,
    id = 'call_1',
    ['function'] = { name = 'read_file', arguments = '{"path":"a.lua"}' },
  })

  local entries = sse.snapshot()
  lu.assertEquals(1, #entries)
  lu.assertEquals(sid, entries[1].session)
  lu.assertEquals('read_file', entries[1].tool_calls[1].name)
  lu.assertEquals('{"path":"a.lua"}', entries[1].tool_calls[1].arguments)

  sess_tools.clear_job_tool_calls(jobid)
  progress.on_progress_exit(jobid, 0, 0)
end

function TestSSEModule:test_publish_delta_reaches_subscriber()
  local sid = new_session()
  local c = make_client()
  sse.subscribe(c)

  sse.publish_delta(sid, 'content', 'hello')

  local _, decoded = find_event(c, 'delta')
  lu.assertNotNil(decoded)
  lu.assertEquals(sid, decoded.session)
  lu.assertEquals('hello', decoded.content)
end

function TestSSEModule:test_publish_delta_skips_empty_text()
  local sid = new_session()
  local c = make_client()
  local sub = sse.subscribe(c)

  sse.publish_delta(sid, 'content', '')
  sse.publish_delta(nil, 'content', 'x')
  lu.assertEquals(0, #c.written)

  sse.close(sub)
end

function TestSSEModule:test_session_scoped_subscriber_ignores_other_sessions()
  local wanted = new_session()
  local other = new_session()

  local c = make_client()
  local sub = sse.subscribe(c, { session = wanted })

  sse.publish_delta(other, 'content', 'not mine')
  sse.publish_delta(wanted, 'content', 'mine')

  local list = payloads(c)
  lu.assertEquals(1, #list, 'only the matching session may be written')
  local _, decoded = find_event(c, 'delta')
  lu.assertEquals('mine', decoded.content)

  sse.close(sub)
end

function TestSSEModule:test_publish_done_carries_completion_state()
  local sid = new_session()
  local c = make_client()
  local sub = sse.subscribe(c)

  sse.publish_done({
    session = sid,
    complete = false,
    aborted = true,
  })

  local _, decoded = find_event(c, 'done')
  lu.assertNotNil(decoded)
  lu.assertEquals(false, decoded.complete)
  lu.assertEquals(true, decoded.aborted)

  sse.close(sub)
end

function TestSSEModule:test_publish_tool_call_delta()
  local sid = new_session()
  local c = make_client()
  local sub = sse.subscribe(c)

  sse.publish_tool_call(sid, {
    index = 0,
    name = 'read_file',
    arguments_delta = '{"path":',
  })

  local _, decoded = find_event(c, 'tool_call')
  lu.assertNotNil(decoded)
  lu.assertEquals(0, decoded.index)
  lu.assertEquals('read_file', decoded.name)
  lu.assertEquals('{"path":', decoded.arguments_delta)

  sse.close(sub)
end

function TestSSEModule:test_shutdown_closes_every_subscriber()
  local c1 = make_client()
  local c2 = make_client()
  sse.subscribe(c1)
  sse.subscribe(c2)
  lu.assertEquals(2, sse.subscriber_count())

  sse.shutdown()
  lu.assertEquals(0, sse.subscriber_count())
  lu.assertFalse(sse.has_subscribers())
  -- A graceful shutdown ends both chunked bodies
  lu.assertEquals('0\r\n\r\n', c1.written[#c1.written])
  lu.assertEquals('0\r\n\r\n', c2.written[#c2.written])
end

------------------------------------------------------------------------
-- HTTP routes
------------------------------------------------------------------------

TestSSERoutes = {}

function TestSSERoutes:setUp()
  TestSSEModule.setUp(self)
end

function TestSSERoutes:tearDown()
  TestSSEModule.tearDown(self)
end

--- Dispatch one request through the real router.
--- @return table client (written bytes), number|nil status, string|nil body
local function req(method, path, opts)
  opts = opts or {}
  local headers = opts.headers
    or {
      ['x-api-key'] = API_KEY,
    }
  local c = make_client()
  routes.handle_request(c, method, path, headers, '', 0)
  if #c.written == 0 then
    return c, nil, nil
  end
  local head, body = c.written[1]:match('^(.-)\r\n\r\n(.*)$')
  if not head then
    return c, nil, nil
  end
  local status = tonumber(head:match('^HTTP/1%.1 (%d+)'))
  return c, status, body
end

function TestSSERoutes:test_stream_route_sends_streaming_headers()
  local c, status = req('GET', '/stream')

  lu.assertEquals(200, status)
  local head = c.written[1]
  lu.assertStrContains(head, 'Content-Type: text/event-stream')
  lu.assertStrContains(head, 'Transfer-Encoding: chunked')
  lu.assertStrContains(head, 'Cache-Control: no-cache')
  -- No Content-Length: the size of a live stream is unknown up front
  lu.assertNotStrContains(head, 'Content-Length')
  -- The connection stays open until the stream ends
  lu.assertStrContains(head, 'Connection: keep-alive')
end

function TestSSERoutes:test_stream_route_orders_retry_before_snapshot()
  local sid = new_session()
  local jobid = job.start('curl mock', {})
  progress.set_session_jobid(sid, jobid)
  progress.on_progress(jobid, 'live text')

  local c = req('GET', '/stream')
  local list = payloads(c)

  -- The retry hint precedes the snapshot, so a reconnecting client applies
  -- its backoff before rendering the initial state.
  lu.assertEquals('retry: ' .. tostring(sse.RETRY_MS) .. '\n\n', list[1])
  lu.assertStrContains(list[2], 'event: snapshot')

  local _, decoded = find_event(c, 'snapshot')
  lu.assertNotNil(decoded)
  lu.assertEquals(1, #decoded.sessions)
  lu.assertEquals(sid, decoded.sessions[1].session)
  lu.assertEquals('live text', decoded.sessions[1].content)

  progress.on_progress_exit(jobid, 0, 0)
end

function TestSSERoutes:test_stream_route_session_query_filters_snapshot()
  local wanted = new_session()
  local other = new_session()

  local jobid1 = job.start('curl mock', {})
  progress.set_session_jobid(wanted, jobid1)
  progress.on_progress(jobid1, 'a')

  local jobid2 = job.start('curl mock', {})
  progress.set_session_jobid(other, jobid2)
  progress.on_progress(jobid2, 'b')

  local c = req('GET', '/stream?session=' .. wanted)
  local _, decoded = find_event(c, 'snapshot')
  lu.assertEquals(1, #decoded.sessions)
  lu.assertEquals(wanted, decoded.sessions[1].session)

  progress.on_progress_exit(jobid1, 0, 0)
  progress.on_progress_exit(jobid2, 0, 0)
end

function TestSSERoutes:test_session_stream_route_streams_that_session()
  local sid = new_session()
  local jobid = job.start('curl mock', {})
  progress.set_session_jobid(sid, jobid)
  progress.on_progress(jobid, 'scoped')

  local c, status = req('GET', '/sessions/' .. sid .. '/stream')
  lu.assertEquals(200, status)

  -- A delta for another session must not reach this subscriber
  local other = new_session()
  sse.publish_delta(other, 'content', 'wrong')
  sse.publish_delta(sid, 'content', 'right')

  local _, decoded = find_event(c, 'delta')
  lu.assertEquals('right', decoded.content)

  progress.on_progress_exit(jobid, 0, 0)
end

function TestSSERoutes:test_session_stream_404_for_unknown_session()
  local c, status, body = req('GET', '/sessions/nope/stream')
  lu.assertEquals(404, status)
  lu.assertStrContains(body, 'Session not found')
  -- Not a stream: the rejection is a normal JSON response
  lu.assertFalse(response.is_streaming(c))
end

function TestSSERoutes:test_stream_route_503_when_disabled()
  config.config.http.sse.enable = false
  local c, status, body = req('GET', '/stream')
  lu.assertEquals(503, status)
  lu.assertStrContains(body, 'disabled')
  lu.assertFalse(response.is_streaming(c))
  config.config.http.sse.enable = true
end

function TestSSERoutes:test_stream_route_503_when_subscriber_limit_reached()
  for _ = 1, 3 do
    lu.assertNotNil(sse.subscribe(make_client()))
  end
  local c, status, body = req('GET', '/stream')
  lu.assertEquals(503, status)
  lu.assertStrContains(body, 'too many SSE subscribers')
  lu.assertFalse(response.is_streaming(c))
end

function TestSSERoutes:test_stream_route_requires_api_key()
  local c, status = req('GET', '/stream', {
    headers = { ['x-api-key'] = 'wrong' },
  })
  lu.assertEquals(401, status)
  lu.assertFalse(response.is_streaming(c))
end

function TestSSERoutes:test_regular_senders_are_noops_once_streaming()
  local c = make_client()
  lu.assertFalse(response.is_streaming(c))
  lu.assertTrue(response.start_stream(c))
  lu.assertTrue(response.is_streaming(c))

  local before = #c.written
  response.send_json(c, 500, { error = 'Internal Server Error' })
  response.send_response(c, 404)
  response.send_error(c, 401, 'Unauthorized')
  response.send_raw(c, 200, 'text/plain', 'x')
  lu.assertEquals(before, #c.written, 'no sender may append outside a chunk')

  response.end_stream(c)
  lu.assertFalse(response.is_streaming(c))
  lu.assertEquals('0\r\n\r\n', c.written[#c.written])
end

------------------------------------------------------------------------
-- progress / tool-call hooks feeding the stream
------------------------------------------------------------------------

TestSSEProgressHooks = {}

function TestSSEProgressHooks:setUp()
  TestSSEModule.setUp(self)

  package.loaded['chat.windows'] = {
    is_open = function()
      return false
    end,
    open = function() end,
    current_session = function()
      return ''
    end,
    push_text = function() end,
    on_message = function() end,
    on_tool_call_start = function() end,
    on_tool_call_done = function() end,
    render_result_buf = function() end,
    set_result_win_title = function() end,
    send_message = function()
      return true
    end,
  }
end

function TestSSEProgressHooks:tearDown()
  package.loaded['chat.windows'] = real_windows
  TestSSEModule.tearDown(self)
end

function TestSSEProgressHooks:test_on_progress_publishes_delta()
  local sid = new_session()
  local c = make_client()
  sse.subscribe(c)

  local jobid = job.start('curl mock', {})
  progress.set_session_jobid(sid, jobid)
  progress.on_progress(jobid, 'tok1')
  progress.on_progress(jobid, 'tok2')

  local _, first = find_event(c, 'delta')
  lu.assertEquals('tok1', first.content)

  -- Two deltas, not one buffered blob: the client appends fragments
  local count = 0
  for _, body in ipairs(payloads(c)) do
    if body:match('^event: delta\n') then
      count = count + 1
    end
  end
  lu.assertEquals(2, count)

  progress.on_progress_exit(jobid, 0, 0)
end

function TestSSEProgressHooks:test_on_progress_reasoning_publishes_delta()
  local sid = new_session()
  local c = make_client()
  sse.subscribe(c)

  local jobid = job.start('curl mock', {})
  progress.set_session_jobid(sid, jobid)
  progress.on_progress_reasoning_content(jobid, 'thinking')

  local _, decoded = find_event(c, 'delta')
  lu.assertEquals('thinking', decoded.reasoning_content)
  lu.assertNil(decoded.content)

  progress.on_progress_exit(jobid, 0, 0)
end

function TestSSEProgressHooks:test_no_subscriber_means_no_stream_work()
  local sid = new_session()
  local jobid = job.start('curl mock', {})
  progress.set_session_jobid(sid, jobid)

  -- Nothing subscribed: the hook must be a no-op (no require, no payload)
  progress.on_progress(jobid, 'unused')
  lu.assertEquals('unused', progress.get_progress_message(sid))

  progress.on_progress_exit(jobid, 0, 0)
end

function TestSSEProgressHooks:test_on_progress_done_publishes_complete()
  local sid = new_session()
  local c = make_client()
  sse.subscribe(c)

  local jobid = job.start('curl mock', {})
  progress.set_session_jobid(sid, jobid)
  progress.set_progress_finish_reason(jobid, 'stop')
  progress.on_progress(jobid, 'final answer')
  progress.on_progress_done(jobid, { tool_calls = {} })

  local _, decoded = find_event(c, 'done')
  lu.assertNotNil(decoded, 'a finished reply must emit a done event')
  lu.assertEquals(true, decoded.complete)
  lu.assertEquals('stop', decoded.finish_reason)
  lu.assertEquals('final answer', decoded.content)

  -- The buffer is drained into the history, so nothing is left streaming
  lu.assertNil(progress.get_progress_message(sid))
end

function TestSSEProgressHooks:test_on_progress_partial_publishes_continuation()
  local sid = new_session()
  local c = make_client()
  sse.subscribe(c)

  local jobid = job.start('curl mock', {})
  progress.set_session_jobid(sid, jobid)
  progress.on_progress(jobid, 'truncated frag')
  progress.on_progress_partial(jobid)

  local _, decoded = find_event(c, 'partial')
  lu.assertNotNil(decoded, 'a max_tokens truncation must emit a partial event')
  lu.assertEquals('length', decoded.finish_reason)
  -- "truncated frag" is 14 bytes: the client keeps this many characters
  lu.assertEquals(14, decoded.content_length)
  -- The counter reports continuations issued *so far*: this fragment just
  -- ended, the continuation request itself has not been started yet.
  lu.assertEquals(0, decoded.continuation)

  -- The fragment is preserved as the pending continuation target
  lu.assertNotNil(continue.get_pending(sid))

  continue.reset(sid)
  progress.on_progress_exit(jobid, 0, 0)
end

function TestSSEProgressHooks:test_on_progress_exit_publishes_abort()
  local sid = new_session()
  local c = make_client()
  sse.subscribe(c)

  local jobid = job.start('curl mock', {})
  progress.set_session_jobid(sid, jobid)
  progress.on_progress(jobid, 'half a reply')
  -- Aborted: the job dies without reaching on_progress_done
  progress.on_progress_exit(jobid, 2, 0)

  local _, decoded = find_event(c, 'done')
  lu.assertNotNil(decoded, 'an aborted reply must tell the client to drop it')
  lu.assertEquals(false, decoded.complete)
  lu.assertEquals(true, decoded.aborted)
  lu.assertNil(progress.get_progress_message(sid))
end

function TestSSEProgressHooks:test_on_progress_exit_without_buffer_is_silent()
  local sid = new_session()
  local c = make_client()
  sse.subscribe(c)

  local jobid = job.start('curl mock', {})
  progress.set_session_jobid(sid, jobid)
  -- A job that exits after a clean on_progress_done has nothing buffered
  progress.on_progress_exit(jobid, 0, 0)

  lu.assertEquals(0, #c.written)
end

function TestSSEProgressHooks:test_tool_call_deltas_are_published()
  local sid = new_session()
  local c = make_client()
  sse.subscribe(c)

  local jobid = job.start('curl mock', {})
  progress.set_session_jobid(sid, jobid)

  require('chat.sessions.tools').on_progress_tool_call(jobid, {
    index = 0,
    id = 'call_1',
    type = 'function',
    ['function'] = { name = 'read_file', arguments = '{"path":' },
  })

  local _, decoded = find_event(c, 'tool_call')
  lu.assertNotNil(decoded)
  lu.assertEquals('read_file', decoded.name)
  lu.assertEquals('{"path":', decoded.arguments_delta)

  -- A delta without an index cannot be attributed and is skipped
  require('chat.sessions.tools').on_progress_tool_call(jobid, {
    type = 'function',
    ['function'] = { arguments = 'x' },
  })
  local before = #c.written
  require('chat.sessions.tools').on_progress_tool_call(jobid, {
    index = 99,
    ['function'] = { arguments = '' },
  })
  lu.assertEquals(before, #c.written, 'an empty delta must not be published')

  progress.on_progress_exit(jobid, 0, 0)
end

function TestSSEProgressHooks:test_stream_survives_a_broken_sse_module()
  local sid = new_session()
  local jobid = job.start('curl mock', {})
  progress.set_session_jobid(sid, jobid)

  -- Simulate an SSE module that fails on every publish: streaming content
  -- must still be buffered, the hook errors are swallowed.
  local saved = package.loaded['chat.http.sse']
  package.loaded['chat.http.sse'] = {
    has_subscribers = function()
      error('boom')
    end,
  }

  local ok = pcall(progress.on_progress, jobid, 'still works')
  lu.assertTrue(ok, 'a broken SSE module must not break streaming')
  lu.assertEquals('still works', progress.get_progress_message(sid))

  package.loaded['chat.http.sse'] = saved
  progress.on_progress_exit(jobid, 0, 0)
end

return { TestSSEModule, TestSSERoutes, TestSSEProgressHooks }

