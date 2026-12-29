-- Coverage for lua/chat/protocol/openai.lua and gemini.lua
-- Stubs chat.sessions / chat.windows / chat.spinners / chat.sessions.retry
-- so streaming callbacks can be driven synchronously.
local lu = require('luaunit')

local real_sessions = package.loaded['chat.sessions']
local real_windows = package.loaded['chat.windows']
local real_spinners = package.loaded['chat.spinners']
local real_retry = package.loaded['chat.sessions.retry']
local real_continue = package.loaded['chat.sessions.continue']
if not real_sessions then
  real_sessions = require('chat.sessions')
end

-- Mutable stub state
local S = {}

local function sessions_stub()
  return {
    on_progress = function(id, text)
      table.insert(S.progress, text)
    end,
    on_progress_reasoning_content = function(id, text)
      table.insert(S.reasoning, text)
    end,
    on_progress_tool_call = function(id, tc)
      table.insert(S.tool_calls, tc)
    end,
    set_progress_finish_reason = function(id, r)
      S.finish_reason = r
    end,
    get_progress_finish_reason = function()
      return S.finish_reason
    end,
    set_progress_usage = function(id, u)
      S.usage = u
    end,
    get_progress_session = function()
      return S.session
    end,
    append_message = function(sid, msg)
      table.insert(S.appended, msg)
    end,
    write_cache = function(sid)
      S.cached = S.cached + 1
    end,
    on_progress_exit = function()
      S.exited = true
    end,
    on_progress_partial = function()
      S.partial = true
    end,
    on_progress_done = function()
      S.done = true
    end,
    on_complete = function()
      S.complete = true
    end,
    get_progress_message = function()
      return S.progress_text
    end,
    get_progress_reasoning_content = function()
      return S.reasoning_text
    end,
    -- reasoning-only detection: off unless a test opts in
    is_reasoning_only = function()
      return S.reasoning_only == true
    end,
    on_progress_tool_call_done = function()
      S.tool_done = true
    end,
    has_pending_async_tools = function()
      return S.pending_async
    end,
    send_tool_results = function()
      S.sent_tool_results = true
    end,
    nudge_if_dirty = function()
      S.nudged = true
    end,
    get_messages = function()
      return S.messages
    end,
    get_request_messages = function()
      return S.messages
    end,
  }
end

local function windows_stub()
  return {
    on_message = function(sid, msg)
      table.insert(S.ui_messages, msg)
    end,
    current_session = function()
      return S.session
    end,
  }
end

local function spinners_stub()
  return { stop = function()
    S.spinner_stopped = true
  end }
end

local function retry_stub()
  return {
    -- error text for a reasoning-only reply (see chat.sessions.retry)
    REASONING_ONLY_TEXT = 'Empty response: reasoning content only '
      .. '(no content, no tool call).',
    handle_exit_error = function()
      return S.retry_hint
    end,
    handle_reasoning_only = function()
      S.reasoning_retry_calls = (S.reasoning_retry_calls or 0) + 1
      return S.reasoning_retry_hint
    end,
    reset_retry_count = function() end,
    -- API rate-limit retry: default off, tests opt in via S
    claim_api_retry = function()
      return S.api_retry_hint
    end,
    has_api_retry = function()
      return S.api_retrying == true
    end,
    clear_api_retry = function() end,
    consume_api_retry = function()
      S.api_retry_consumed = S.api_retry_consumed + 1
      return S.api_retrying == true
    end,
  }
end

local function continue_stub()
  return {
    continue = function()
      S.continue_called = S.continue_called + 1
      return S.continue_result, S.continue_hint
    end,
  }
end

local function load_protocol_fresh(name)
  package.loaded['chat.sessions'] = sessions_stub()
  package.loaded['chat.windows'] = windows_stub()
  package.loaded['chat.spinners'] = spinners_stub()
  package.loaded['chat.sessions.retry'] = retry_stub()
  package.loaded['chat.sessions.continue'] = continue_stub()
  package.loaded['chat.protocol.' .. name] = nil
  return require('chat.protocol.' .. name)
end

local function restore_modules()
  package.loaded['chat.sessions'] = real_sessions
  package.loaded['chat.windows'] = real_windows
  package.loaded['chat.spinners'] = real_spinners
  package.loaded['chat.sessions.retry'] = real_retry
  package.loaded['chat.sessions.continue'] = real_continue
  package.loaded['chat.protocol.openai'] = nil
  package.loaded['chat.protocol.gemini'] = nil
  package.loaded['chat.protocol.anthropic'] = nil
end

local function reset_state()
  S = {
    session = 'sess-proto',
    progress = {},
    reasoning = {},
    progress_text = nil,
    reasoning_text = nil,
    tool_calls = {},
    appended = {},
    ui_messages = {},
    cached = 0,
    messages = {},
    finish_reason = nil,
    usage = nil,
    pending_async = false,
    retry_hint = nil,
    done = false,
    complete = false,
    tool_done = false,
    nudged = false,
    sent_tool_results = false,
    exited = false,
    partial = false,
    continue_called = 0,
    continue_result = 99,
    continue_hint = nil,
    spinner_stopped = false,
    -- API rate-limit auto-retry (see retry_stub): off unless a test opts in
    api_retry_hint = nil,
    api_retrying = false,
    api_retry_consumed = 0,
    -- reasoning-only reply detection: off unless a test opts in
    reasoning_only = false,
    reasoning_retry_hint = nil,
    reasoning_retry_calls = 0,
  }
end

--- Trigger on_stdout and let vim.schedule callbacks run
local function flush(timeout)
  vim.wait(timeout or 300, function()
    return false
  end, 30)
end

TestProtocolOpenAI = {}

function TestProtocolOpenAI:setUp()
  reset_state()
  self.proto = load_protocol_fresh('openai')
end

function TestProtocolOpenAI:tearDown()
  restore_modules()
end

function TestProtocolOpenAI:test_content_stream()
  self.proto.on_stdout(1, {
    'data: {"choices":[{"delta":{"content":"Hi"}}]}',
    '',
  })
  flush()
  lu.assertEquals(S.progress, { 'Hi' })
end

function TestProtocolOpenAI:test_content_stream_no_space_after_data()
  self.proto.on_stdout(2, {
    'data:{"choices":[{"delta":{"content":"NoSpace"}}]}',
    '',
  })
  flush()
  lu.assertEquals(S.progress, { 'NoSpace' })
end

function TestProtocolOpenAI:test_reasoning_content_stream()
  self.proto.on_stdout(3, {
    'data: {"choices":[{"delta":{"reasoning_content":"thinking..."}}]}',
    '',
  })
  flush()
  lu.assertEquals(S.reasoning, { 'thinking...' })
  lu.assertEquals(#S.progress, 0)
end

function TestProtocolOpenAI:test_openrouter_reasoning_field_stream()
  -- OpenRouter streams the thinking trace in `delta.reasoning` (next to an
  -- equivalent reasoning_details array), not DeepSeek's `reasoning_content`.
  -- Only reasoning_content was read, so OpenRouter reasoning was dropped.
  self.proto.on_stdout(33, {
    'data: {"choices":[{"delta":{"content":"","role":"assistant","reasoning":"The user said","reasoning_details":[{"type":"reasoning.text","text":"The user said","format":"unknown","index":0}]}}]}',
    '',
  })
  flush()
  lu.assertEquals(S.reasoning, { 'The user said' })
  lu.assertEquals(#S.progress, 0)
end

function TestProtocolOpenAI:test_reasoning_details_only_stream()
  -- Some gateways fill only the structured array.
  self.proto.on_stdout(34, {
    'data: {"choices":[{"delta":{"reasoning_details":[{"type":"reasoning.text","text":"only details"}]}}]}',
    '',
  })
  flush()
  lu.assertEquals(S.reasoning, { 'only details' })
end

function TestProtocolOpenAI:test_reasoning_content_takes_precedence()
  self.proto.on_stdout(35, {
    'data: {"choices":[{"delta":{"reasoning_content":"deepseek","reasoning":"openrouter"}}]}',
    '',
  })
  flush()
  lu.assertEquals(S.reasoning, { 'deepseek' })
end

function TestProtocolOpenAI:test_reasoning_then_content_stream()
  self.proto.on_stdout(36, {
    'data: {"choices":[{"delta":{"reasoning":"think"}}]}',
    '',
    'data: {"choices":[{"delta":{"content":"answer"}}]}',
    '',
  })
  flush()
  lu.assertEquals(S.reasoning, { 'think' })
  lu.assertEquals(S.progress, { 'answer' })
end

function TestProtocolOpenAI:test_sse_comment_does_not_corrupt_body_buffer()
  -- OpenRouter emits ": OPENROUTER PROCESSING" keep-alives. They used to be
  -- buffered as body lines and break the trailing JSON decode on exit,
  -- logging a bogus "Failed to decode JSON".
  self.proto.on_stdout(37, {
    ': OPENROUTER PROCESSING',
    '',
    'data: {"choices":[{"delta":{"content":"hi"}}]}',
    '',
    ': OPENROUTER PROCESSING',
    '',
  })
  flush()
  lu.assertEquals(S.progress, { 'hi' })
  self.proto.on_exit(37, 0, 0)
  flush()
  lu.assertEquals(#S.appended, 0, 'no decode error is appended')
end

function TestProtocolOpenAI:test_tool_calls_stream()
  self.proto.on_stdout(4, {
    'data: {"choices":[{"delta":{"tool_calls":[{"id":"t1","function":{"name":"f","arguments":"{}"}}]}}]}',
    '',
  })
  flush()
  lu.assertEquals(#S.tool_calls, 1)
  lu.assertEquals(S.tool_calls[1].id, 't1')
end

function TestProtocolOpenAI:test_finish_reason_and_usage()
  self.proto.on_stdout(5, {
    'data: {"choices":[{"delta":{},"finish_reason":"stop"}],"usage":{"total_tokens":42}}',
    '',
  })
  flush()
  lu.assertEquals(S.finish_reason, 'stop')
  lu.assertEquals(S.usage.total_tokens, 42)
end

function TestProtocolOpenAI:test_done_marker()
  self.proto.on_stdout(6, { 'data: [DONE]', '' })
  flush()
  lu.assertEquals(#S.appended, 0)
  lu.assertNil(S.usage)
end

function TestProtocolOpenAI:test_invalid_json_chunk()
  self.proto.on_stdout(7, { 'data: {invalid json', '' })
  flush()
  lu.assertEquals(#S.appended, 0)
end

function TestProtocolOpenAI:test_chunk_without_choices()
  self.proto.on_stdout(8, { 'data: {"id":"x"}', '' })
  flush()
  lu.assertEquals(#S.appended, 0)
end

function TestProtocolOpenAI:test_empty_content_delta_ignored()
  self.proto.on_stdout(9, {
    'data: {"choices":[{"delta":{"content":""}}]}',
    '',
  })
  flush()
  lu.assertEquals(#S.progress, 0)
end

function TestProtocolOpenAI:test_error_chunk()
  self.proto.on_stdout(10, {
    'data: {"error":{"code":429,"message":"rate limited"}}',
    '',
  })
  flush()
  lu.assertEquals(#S.appended, 1)
  lu.assertStrContains(S.appended[1].error, 'API Error (429)')
  lu.assertStrContains(S.appended[1].error, 'rate limited')
  lu.assertEquals(#S.ui_messages, 1)
  lu.assertEquals(S.cached, 1, 'error is persisted to the session cache')
end

function TestProtocolOpenAI:test_error_chunk_defaults()
  self.proto.on_stdout(11, { 'data: {"error":{}}', '' })
  flush()
  lu.assertEquals(#S.appended, 1)
  lu.assertStrContains(S.appended[1].error, 'API Error (unknown): Unknown error')
end

function TestProtocolOpenAI:test_multi_line_sse_event()
  -- Two data: lines in one event are joined with newline before decode
  self.proto.on_stdout(12, {
    'data: {"choices":',
    'data: [{"delta":{"content":"joined"}}]}',
    '',
  })
  flush()
  lu.assertEquals(S.progress, { 'joined' })
end

function TestProtocolOpenAI:test_on_stderr_noop()
  self.proto.on_stderr(13, { 'some curl noise' })
  flush(100)
  lu.assertEquals(#S.appended, 0)
end

function TestProtocolOpenAI:test_exit_without_session()
  S.session = nil
  self.proto.on_exit(14, 0, 0)
  flush()
  lu.assertTrue(S.exited, 'cleans up progress state')
  lu.assertEquals(#S.appended, 0)
end

function TestProtocolOpenAI:test_exit_reason_stop_sends_tool_results()
  S.finish_reason = 'stop'
  S.messages = { { role = 'tool', content = 'result' } }
  self.proto.on_exit(15, 0, 0)
  flush()
  lu.assertTrue(S.done)
  lu.assertTrue(S.complete)
  lu.assertTrue(S.sent_tool_results)
  lu.assertFalse(S.nudged)
  lu.assertTrue(S.spinner_stopped)
end

function TestProtocolOpenAI:test_exit_reason_stop_nudges_when_no_tools()
  S.finish_reason = 'stop'
  S.messages = { { role = 'assistant', content = 'done' } }
  self.proto.on_exit(16, 0, 0)
  flush()
  lu.assertTrue(S.nudged)
  lu.assertFalse(S.sent_tool_results)
end

function TestProtocolOpenAI:test_exit_skips_tool_results_when_pending_async()
  S.finish_reason = 'stop'
  S.pending_async = true
  S.messages = { { role = 'tool', content = 'result' } }
  self.proto.on_exit(17, 0, 0)
  flush()
  lu.assertFalse(S.sent_tool_results)
  lu.assertFalse(S.nudged)
end

function TestProtocolOpenAI:test_exit_skips_when_last_message_is_error()
  S.finish_reason = 'stop'
  S.messages = { { role = 'assistant', content = 'x' }, { error = 'API Error' } }
  self.proto.on_exit(18, 0, 0)
  flush()
  lu.assertFalse(S.sent_tool_results)
  lu.assertFalse(S.nudged)
end

function TestProtocolOpenAI:test_exit_reason_tool_calls()
  S.finish_reason = 'tool_calls'
  self.proto.on_exit(19, 0, 0)
  flush()
  lu.assertTrue(S.tool_done)
  lu.assertFalse(S.done)
end

function TestProtocolOpenAI:test_exit_cancelled_by_signal()
  S.finish_reason = 'stop'
  self.proto.on_exit(20, 0, 2)
  flush()
  lu.assertEquals(#S.appended, 1)
  lu.assertStrContains(S.appended[1].error, 'cancelled')
  lu.assertEquals(S.cached, 1)
end

function TestProtocolOpenAI:test_exit_curl_error_with_retry_hint()
  S.retry_hint = 'Auto-retrying (attempt 1/3)...'
  self.proto.on_exit(21, 6, 0)
  flush()
  lu.assertEquals(#S.appended, 1)
  lu.assertStrContains(S.appended[1].error, "Couldn't resolve host")
  lu.assertStrContains(S.appended[1].error, 'Auto-retrying')
  lu.assertEquals(S.cached, 1)
end

function TestProtocolOpenAI:test_exit_curl_error_unknown_code()
  self.proto.on_exit(22, 99, 0)
  flush()
  lu.assertEquals(#S.appended, 1)
  lu.assertStrContains(S.appended[1].error, 'exit code 99')
end

function TestProtocolOpenAI:test_exit_body_buffer_error_object()
  -- non-SSE lines accumulate into body buffer, decoded on exit
  self.proto.on_stdout(23, { '{"error":{"code":401,"message":"bad key"}}', '' })
  flush()
  self.proto.on_exit(23, 0, 0)
  flush()
  lu.assertEquals(#S.appended, 1)
  lu.assertStrContains(S.appended[1].error, 'API Error (401)')
  lu.assertEquals(S.cached, 1)
end

function TestProtocolOpenAI:test_exit_body_buffer_code_object()
  -- qwen style error: {"code":..., "msg":...}
  self.proto.on_stdout(24, { '{"code":1100,"msg":"invalid api key"}', '' })
  flush()
  S.finish_reason = nil
  self.proto.on_exit(24, 0, 0)
  flush()
  lu.assertEquals(#S.appended, 1)
  lu.assertStrContains(S.appended[1].error, 'API Error (1100)')
  lu.assertStrContains(S.appended[1].error, 'invalid api key')
  lu.assertEquals(S.cached, 1)
end

function TestProtocolOpenAI:test_exit_body_buffer_invalid_json()
  self.proto.on_stdout(25, { 'not json at all', '' })
  flush()
  self.proto.on_exit(25, 0, 0)
  flush()
  lu.assertEquals(#S.appended, 0)
end

function TestProtocolOpenAI:test_exit_no_finish_reason()
  S.finish_reason = nil
  self.proto.on_exit(26, 0, 0)
  flush()
  lu.assertFalse(S.done)
  lu.assertTrue(S.exited)
end

function TestProtocolOpenAI:test_exit_content_filter_flushes_streamed_text()
  -- Regression: a chunk that carries BOTH delta.content and
  -- finish_reason == "content_filter" (e.g. deepseek refusals) used to be
  -- streamed into the window, but no protocol branch ever flushed the
  -- buffer, so `on_progress_exit` dropped it and the text vanished from the
  -- message list after the turn.
  self.proto.on_stdout(40, {
    'data: {"choices":[{"delta":{"content":"抱歉，您的问题我无法识别。","role":"assistant"},"finish_reason":"content_filter","index":0}]}',
    '',
  })
  flush()
  lu.assertEquals(S.progress, { '抱歉，您的问题我无法识别。' })
  lu.assertEquals(S.finish_reason, 'content_filter')

  S.progress_text = '抱歉，您的问题我无法识别。'
  self.proto.on_exit(40, 0, 0)
  flush()
  lu.assertTrue(S.done, 'buffered content is flushed into an assistant message')
  lu.assertTrue(S.complete)
  lu.assertFalse(S.partial)
end

function TestProtocolOpenAI:test_exit_unknown_reason_without_content_is_noop()
  S.finish_reason = 'content_filter'
  self.proto.on_exit(41, 0, 0)
  flush()
  lu.assertFalse(S.done, 'nothing was streamed, nothing to flush')
  lu.assertTrue(S.exited)
end

function TestProtocolOpenAI:test_exit_unknown_reason_skips_after_error()
  S.finish_reason = 'content_filter'
  S.progress_text = 'partial'
  S.messages = { { error = 'API Error (429): rate limited' } }
  self.proto.on_exit(42, 0, 0)
  flush()
  lu.assertFalse(S.done, 'the error path owns the exit')
end

function TestProtocolOpenAI:test_exit_unknown_reason_not_on_failed_exit()
  S.finish_reason = 'content_filter'
  S.progress_text = 'partial'
  self.proto.on_exit(43, 28, 0)
  flush()
  lu.assertFalse(S.done, 'curl failures are retried, not committed')
end

function TestProtocolOpenAI:test_exit_unknown_reason_not_on_cancel()
  S.finish_reason = 'content_filter'
  S.progress_text = 'partial'
  self.proto.on_exit(45, 0, 2)
  flush()
  lu.assertFalse(S.done, 'a cancelled turn is not committed as a response')
  lu.assertTrue(S.exited)
end

function TestProtocolOpenAI:test_exit_reason_length_continues()
  S.finish_reason = 'length'
  self.proto.on_exit(27, 0, 0)
  flush()
  lu.assertTrue(S.partial)
  lu.assertEquals(S.continue_called, 1)
  -- No error appended on a successful continuation start
  lu.assertEquals(#S.appended, 0)
end

function TestProtocolOpenAI:test_exit_reason_length_shows_hint_when_failed()
  S.finish_reason = 'length'
  S.continue_result = nil
  S.continue_hint = 'Auto-continue limit reached (3).'
  self.proto.on_exit(28, 0, 0)
  flush()
  lu.assertTrue(S.partial)
  lu.assertEquals(S.continue_called, 1)
  lu.assertEquals(#S.appended, 1)
  lu.assertStrContains(S.appended[1].error, 'limit reached')
  lu.assertEquals(S.cached, 1)
end

function TestProtocolOpenAI:test_exit_length_cancelled_skips_continue()
  -- Cancelling after finish_reason was already received must not spawn a
  -- follow-up request against the user's intent.
  S.finish_reason = 'length'
  self.proto.on_exit(29, 0, 2)
  flush()
  lu.assertFalse(S.partial)
  lu.assertEquals(S.continue_called, 0)
  lu.assertEquals(#S.appended, 1)
  lu.assertStrContains(S.appended[1].error, 'cancelled')
end

function TestProtocolOpenAI:test_exit_length_curl_error_skips_continue()
  -- A connection failure must not continue either: the retry handler owns
  -- the turn and continuing here would race a second concurrent request.
  S.finish_reason = 'length'
  self.proto.on_exit(30, 28, 0)
  flush()
  lu.assertFalse(S.partial)
  lu.assertEquals(S.continue_called, 0)
  lu.assertEquals(#S.appended, 1)
  lu.assertStrContains(S.appended[1].error, 'Operation timeout')
end

TestProtocolGemini = {}

function TestProtocolGemini:setUp()
  reset_state()
  self.proto = load_protocol_fresh('gemini')
end

function TestProtocolGemini:tearDown()
  restore_modules()
end

function TestProtocolGemini:test_content_stream()
  self.proto.on_stdout(1, {
    '{"candidates":[{"content":{"parts":[{"text":"Hello "},{"text":"Gemini"}],"role":"model"}}]}',
  })
  flush()
  lu.assertEquals(S.progress, { 'Hello ', 'Gemini' })
end

function TestProtocolGemini:test_empty_text_part_ignored()
  self.proto.on_stdout(2, {
    '{"candidates":[{"content":{"parts":[{"text":""}],"role":"model"}}]}',
  })
  flush()
  lu.assertEquals(#S.progress, 0)
end

function TestProtocolGemini:test_finish_reason_stop()
  self.proto.on_stdout(3, { '{"candidates":[{"finishReason":"STOP"}]}' })
  flush()
  lu.assertEquals(S.finish_reason, 'stop')
end

function TestProtocolGemini:test_finish_reason_max_tokens()
  self.proto.on_stdout(4, { '{"candidates":[{"finishReason":"MAX_TOKENS"}]}' })
  flush()
  lu.assertEquals(S.finish_reason, 'length')
end

function TestProtocolGemini:test_finish_reason_safety()
  self.proto.on_stdout(5, { '{"candidates":[{"finishReason":"SAFETY"}]}' })
  flush()
  lu.assertEquals(S.finish_reason, 'content_filter')
end

function TestProtocolGemini:test_finish_reason_other()
  self.proto.on_stdout(6, { '{"candidates":[{"finishReason":"RECITATION"}]}' })
  flush()
  lu.assertEquals(S.finish_reason, 'recitation')
end

function TestProtocolGemini:test_usage_metadata()
  self.proto.on_stdout(7, {
    '{"usageMetadata":{"promptTokenCount":10,"candidatesTokenCount":5,"totalTokenCount":15}}',
  })
  flush()
  lu.assertEquals(S.usage.prompt_tokens, 10)
  lu.assertEquals(S.usage.completion_tokens, 5)
  lu.assertEquals(S.usage.total_tokens, 15)
end

function TestProtocolGemini:test_usage_metadata_defaults()
  self.proto.on_stdout(8, { '{"usageMetadata":{}}' })
  flush()
  lu.assertEquals(S.usage.prompt_tokens, 0)
  lu.assertEquals(S.usage.total_tokens, 0)
end

function TestProtocolGemini:test_error_chunk()
  self.proto.on_stdout(9, { '{"error":{"code":500,"message":"boom"}}' })
  flush()
  lu.assertEquals(#S.appended, 1)
  lu.assertStrContains(S.appended[1].error, 'Gemini API Error (500)')
  lu.assertEquals(S.cached, 1)
end

function TestProtocolGemini:test_error_chunk_defaults()
  self.proto.on_stdout(10, { '{"error":{}}' })
  flush()
  lu.assertEquals(#S.appended, 1)
  lu.assertStrContains(S.appended[1].error, 'unknown')
end

function TestProtocolGemini:test_invalid_line_accumulates()
  self.proto.on_stdout(11, { '{"error":{' })
  flush()
  -- buffered, no immediate error
  lu.assertEquals(#S.appended, 0)
end

function TestProtocolGemini:test_accumulated_buffer_error_on_exit()
  self.proto.on_stdout(12, { '{"error":{', '"code":503,"message":"split"}}' })
  flush()
  self.proto.on_exit(12, 0, 0)
  flush()
  -- joined buffer decodes into error object
  lu.assertEquals(#S.appended, 1)
  lu.assertStrContains(S.appended[1].error, 'Gemini API Error (503)')
  lu.assertEquals(S.cached, 1)
end

function TestProtocolGemini:test_on_stderr_noop()
  self.proto.on_stderr(13, { 'noise' })
  flush(100)
  lu.assertEquals(#S.appended, 0)
end

function TestProtocolGemini:test_exit_without_session()
  S.session = nil
  self.proto.on_exit(14, 0, 0)
  flush()
  lu.assertTrue(S.exited)
  lu.assertEquals(#S.appended, 0)
end

function TestProtocolGemini:test_exit_reason_stop()
  S.finish_reason = 'stop'
  self.proto.on_exit(15, 0, 0)
  flush()
  lu.assertTrue(S.done)
  lu.assertTrue(S.complete)
  lu.assertTrue(S.nudged)
  lu.assertTrue(S.spinner_stopped)
end

function TestProtocolGemini:test_exit_stop_skips_nudge_with_pending_async()
  S.finish_reason = 'stop'
  S.pending_async = true
  self.proto.on_exit(16, 0, 0)
  flush()
  lu.assertFalse(S.nudged)
end

function TestProtocolGemini:test_exit_tool_calls_reason_no_done()
  S.finish_reason = 'tool_calls'
  self.proto.on_exit(17, 0, 0)
  flush()
  lu.assertFalse(S.done)
  lu.assertTrue(S.exited)
end

function TestProtocolGemini:test_exit_cancelled_by_signal()
  self.proto.on_exit(18, 0, 2)
  flush()
  lu.assertEquals(#S.appended, 1)
  lu.assertStrContains(S.appended[1].error, 'cancelled')
  lu.assertEquals(S.cached, 1)
end

function TestProtocolGemini:test_exit_curl_error_with_hint()
  S.retry_hint = 'will retry'
  self.proto.on_exit(19, 28, 0)
  flush()
  lu.assertEquals(#S.appended, 1)
  lu.assertStrContains(S.appended[1].error, 'Operation timeout')
  lu.assertStrContains(S.appended[1].error, 'will retry')
end

function TestProtocolGemini:test_exit_curl_error_unknown_code()
  self.proto.on_exit(20, 77, 0)
  flush()
  lu.assertEquals(#S.appended, 1)
  lu.assertStrContains(S.appended[1].error, 'exit code 77')
end

function TestProtocolGemini:test_exit_nonzero_without_retry_hint()
  S.finish_reason = 'stop'
  self.proto.on_exit(21, 7, 0)
  flush()
  lu.assertEquals(#S.appended, 1)
  lu.assertStrContains(S.appended[1].error, 'Failed to connect')
end

function TestProtocolGemini:test_exit_reason_length_continues()
  S.finish_reason = 'length'
  self.proto.on_exit(22, 0, 0)
  flush()
  lu.assertTrue(S.partial)
  lu.assertEquals(S.continue_called, 1)
  lu.assertEquals(#S.appended, 0)
end

function TestProtocolGemini:test_exit_length_cancelled_skips_continue()
  S.finish_reason = 'length'
  self.proto.on_exit(23, 0, 2)
  flush()
  lu.assertFalse(S.partial)
  lu.assertEquals(S.continue_called, 0)
  lu.assertStrContains(S.appended[1].error, 'cancelled')
end

function TestProtocolGemini:test_exit_length_curl_error_skips_continue()
  S.finish_reason = 'length'
  self.proto.on_exit(24, 28, 0)
  flush()
  lu.assertFalse(S.partial)
  lu.assertEquals(S.continue_called, 0)
  lu.assertEquals(#S.appended, 1)
  lu.assertStrContains(S.appended[1].error, 'Operation timeout')
end

function TestProtocolGemini:test_exit_content_filter_flushes_streamed_text()
  -- Safety-filtered replies still carry text: commit it instead of dropping
  -- the buffer on exit.
  S.finish_reason = 'content_filter'
  S.progress_text = 'I cannot help with that.'
  self.proto.on_exit(25, 0, 0)
  flush()
  lu.assertTrue(S.done)
  lu.assertTrue(S.complete)
end

function TestProtocolGemini:test_exit_content_filter_without_content_is_noop()
  S.finish_reason = 'content_filter'
  self.proto.on_exit(26, 0, 0)
  flush()
  lu.assertFalse(S.done)
  lu.assertTrue(S.exited)
end

TestProtocolAnthropic = {}

function TestProtocolAnthropic:setUp()
  reset_state()
  self.proto = load_protocol_fresh('anthropic')
end

function TestProtocolAnthropic:tearDown()
  restore_modules()
end

function TestProtocolAnthropic:test_exit_reason_length_continues()
  S.finish_reason = 'length'
  self.proto.on_exit(1, 0, 0)
  flush()
  lu.assertTrue(S.partial)
  lu.assertEquals(S.continue_called, 1)
  lu.assertEquals(#S.appended, 0)
end

function TestProtocolAnthropic:test_exit_length_cancelled_skips_continue()
  S.finish_reason = 'length'
  self.proto.on_exit(2, 0, 2)
  flush()
  lu.assertFalse(S.partial)
  lu.assertEquals(S.continue_called, 0)
  lu.assertStrContains(S.appended[1].error, 'cancelled')
end

function TestProtocolAnthropic:test_exit_length_curl_error_skips_continue()
  S.finish_reason = 'length'
  self.proto.on_exit(3, 28, 0)
  flush()
  lu.assertFalse(S.partial)
  lu.assertEquals(S.continue_called, 0)
  lu.assertEquals(#S.appended, 1)
  lu.assertStrContains(S.appended[1].error, 'Operation timeout')
  lu.assertEquals(S.cached, 1)
end

function TestProtocolAnthropic:test_exit_reason_length_shows_hint_when_failed()
  S.finish_reason = 'length'
  S.continue_result = nil
  S.continue_hint = 'Response truncated by max_tokens; auto-continue is disabled. Press r to retry.'
  self.proto.on_exit(4, 0, 0)
  flush()
  lu.assertTrue(S.partial)
  lu.assertEquals(S.continue_called, 1)
  lu.assertEquals(#S.appended, 1)
  lu.assertStrContains(S.appended[1].error, 'truncated')
  lu.assertEquals(S.cached, 1)
end

function TestProtocolAnthropic:test_exit_unknown_stop_reason_flushes_streamed_text()
  -- e.g. stop_reason "refusal" / "max_tokens" variants: text already streamed
  -- must not be lost.
  S.finish_reason = 'refusal'
  S.progress_text = 'I cannot answer that.'
  self.proto.on_exit(5, 0, 0)
  flush()
  lu.assertTrue(S.done)
  lu.assertTrue(S.complete)
end

function TestProtocolAnthropic:test_exit_unknown_stop_reason_without_content_is_noop()
  S.finish_reason = 'refusal'
  self.proto.on_exit(6, 0, 0)
  flush()
  lu.assertFalse(S.done)
  lu.assertTrue(S.exited)
end

-----------------------------------------------------------------------
-- Late stdout chunks after the job already exited.
--
-- Both on_stdout and on_exit deliver their work through vim.schedule.
-- When on_exit is queued first (fast job failure / cancelled request), its
-- callback releases the per-job buffers (sse_buffers/body_buffers = nil)
-- before a stdout chunk that was queued afterwards runs its deferred half.
-- That chunk used to do table.insert(nil, line) and raise
-- "bad argument #1 to 'insert' (table expected, got nil)".
-----------------------------------------------------------------------

--- Queue on_exit first, then a stdout chunk (its synchronous half still
--- runs before the exit callback), and assert the deferred stdout half
--- does not crash on the released buffers.
local function assert_no_late_chunk_crash(proto, jobid)
  vim.cmd('messages clear')
  proto.on_exit(jobid, 0, 0)
  proto.on_stdout(jobid, { 'late stdout chunk' })
  flush()
  local messages = vim.fn.execute('messages')
  lu.assertNotStrContains(messages, 'bad argument #1')
  lu.assertNotStrContains(messages, 'Error executing vim.schedule')
  return messages
end

function TestProtocolOpenAI:test_late_stdout_after_exit_does_not_raise()
  assert_no_late_chunk_crash(self.proto, 50)
  lu.assertTrue(S.exited)
  -- The late chunk belongs to a finished turn: nothing may be appended
  lu.assertEquals(#S.appended, 0)
end

function TestProtocolOpenAI:test_late_sse_chunk_after_exit_does_not_raise()
  vim.cmd('messages clear')
  self.proto.on_exit(51, 0, 0)
  self.proto.on_stdout(51, { 'data: {"choices":[{"delta":{"content":"late"}}]}', '' })
  flush()
  local messages = vim.fn.execute('messages')
  lu.assertNotStrContains(messages, 'bad argument #1')
  lu.assertNotStrContains(messages, 'Error executing vim.schedule')
  lu.assertEquals(#S.progress, 0, 'dead job output is dropped')
end

function TestProtocolAnthropic:test_late_stdout_after_exit_does_not_raise()
  assert_no_late_chunk_crash(self.proto, 60)
  lu.assertTrue(S.exited)
end

function TestProtocolGemini:test_late_stdout_after_exit_does_not_raise()
  assert_no_late_chunk_crash(self.proto, 70)
  lu.assertTrue(S.exited)
end

-----------------------------------------------------------------------
-- Multi-key failover: an exit-body / SSE error must rotate the api key
-- instead of surfacing the error, when the job is bound to a key and
-- another usable key exists.
-----------------------------------------------------------------------

local tokens = require('chat.tokens')
local failover = require('chat.sessions.failover')
local config = require('chat.config')

TestProtocolFailover = {}

function TestProtocolFailover:setUp()
  reset_state()
  self.proto = load_protocol_fresh('openai')
  self.saved_api_key = config.config.api_key
  config.config.api_key = { testprov = { 'k1', 'k2' } }
  tokens.reset()
  failover.cancel('sess-proto')
  self.real_defer = failover._defer
  self.deferred = {}
  failover._defer = function(fn, delay)
    table.insert(self.deferred, { fn = fn, delay = delay })
    return { stop = function() end }
  end
end

function TestProtocolFailover:tearDown()
  restore_modules()
  config.config.api_key = self.saved_api_key
  tokens.reset()
  failover.cancel('sess-proto')
  failover._defer = self.real_defer
end

function TestProtocolFailover:test_exit_body_error_rotates_key()
  -- Regression: the volcengine coding-plan quota error arrives as a
  -- buffered 4xx body (no SSE framing). failover.should() used to run
  -- AFTER tokens.report_error() had already dropped the job -> key
  -- binding, so the rotation budget check always failed and the error
  -- leaked to the user even though a second key was available.
  -- Since af839bb the raw API error is surfaced (session + window +
  -- cache) even while rotating, so the user sees WHY the key was
  -- switched.
  tokens.bind(31, 'testprov', 1)
  self.proto.on_stdout(31, {
    '{"error":{"code":"AccountQuotaExceeded","message":"You have exceeded the 5-hour usage quota"}}',
    '',
  })
  flush()
  self.proto.on_exit(31, 0, 0)
  flush()
  -- The error is surfaced and persisted alongside the rotation
  lu.assertEquals(#S.appended, 1)
  lu.assertStrContains(S.appended[1].error, 'AccountQuotaExceeded')
  lu.assertStrContains(S.appended[1].error, '5-hour usage quota')
  lu.assertEquals(#S.ui_messages, 1)
  lu.assertEquals(S.cached, 1)
  -- Rotation scheduled with the second key
  lu.assertEquals(#self.deferred, 1)
  lu.assertEquals(failover.get_attempts('sess-proto'), 1)
  -- Key #1 cooled down, the next request picks key #2
  lu.assertEquals(tokens.next('testprov'), 'k2')
end

function TestProtocolFailover:test_sse_error_rotates_key()
  tokens.bind(32, 'testprov', 1)
  self.proto.on_stdout(32, {
    'data: {"error":{"code":"rate_limit_exceeded","message":"rate limited, retry later"}}',
    '',
  })
  flush()
  self.proto.on_exit(32, 0, 0)
  flush()
  lu.assertEquals(#S.appended, 0)
  lu.assertEquals(#self.deferred, 1)
  lu.assertEquals(failover.get_attempts('sess-proto'), 1)
  lu.assertEquals(tokens.next('testprov'), 'k2')
end

