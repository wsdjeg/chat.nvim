-- test/tools/get_session_reply_spec.lua
-- get_session_reply: read another session's final assistant reply, optionally
-- waiting for it. The whitelist gate belongs to the target session.

local lu = require('luaunit')

local tools = require('chat.tools')
local sessions = require('chat.sessions')
local storage = require('chat.sessions.storage')
local config = require('chat.config')
local queue = require('chat.queue')

TestGetSessionReply = {}

function TestGetSessionReply:setUp()
  self.dir = vim.fn.tempname() .. '/sessions/'
  vim.fn.mkdir(self.dir, 'p')
  sessions.set_cache_dir(self.dir)

  config.setup({
    provider = 'test-provider',
    model = 'test-model',
    allowed_path = vim.fs.normalize(vim.fn.getcwd()),
  })

  self.write_cache_orig = storage.write_cache
  storage.write_cache = function()
    return true
  end

  self.progress_message_orig = sessions.get_progress_message
  self.is_in_progress_orig = sessions.is_in_progress
  self.has_pending_orig = queue.has_pending

  self.sessions_orig = storage.sessions
  storage.sessions = {}
end

function TestGetSessionReply:tearDown()
  sessions.get_progress_message = self.progress_message_orig
  sessions.is_in_progress = self.is_in_progress_orig
  queue.has_pending = self.has_pending_orig
  storage.write_cache = self.write_cache_orig
  storage.sessions = self.sessions_orig
  if vim.fn.isdirectory(self.dir) == 1 then
    vim.fn.delete(self.dir .. '..', 'rf')
  end
end

--- @param id string
--- @param opts? table
local function add_session(id, opts)
  opts = opts or {}
  storage.sessions[id] = {
    id = id,
    messages = opts.messages or {},
    provider = 'p',
    model = 'm',
    prompt = '',
    title = opts.title,
    cwd = opts.cwd or vim.fs.normalize(vim.fn.getcwd()),
    allowed_sessions = opts.allowed_sessions or {},
  }
end

--- A reader session plus a whitelisted target holding `messages`.
--- @param messages table[]
--- @return string target id
local function add_pair(messages)
  add_session('reader')
  add_session('target', {
    allowed_sessions = { 'reader' },
    messages = messages,
  })
  return 'target'
end

--- @param result table
--- @return table decoded
local function decode(result)
  lu.assertNotNil(result.content, result.error or 'no content returned')
  return vim.json.decode(result.content)
end

--- The nullable fields are always present; JSON null decodes to vim.NIL.
--- @param value any
--- @param label string
local function assertJsonNull(value, label)
  lu.assertEquals(vim.NIL, value, label .. ' should be JSON null')
end

-- ─── validation ─────────────────────────────────────────────────

function TestGetSessionReply:testWithoutSessionErrors()
  add_session('target')
  local result = tools.call('get_session_reply', {
    session_id = 'target',
  }, { cwd = vim.fn.getcwd() })
  lu.assertNotNil(result.error)
  lu.assertStrContains(result.error, 'No active session')
end

function TestGetSessionReply:testMissingSessionIdErrors()
  add_session('reader')
  local result = tools.call('get_session_reply', {}, {
    session = 'reader',
    cwd = vim.fn.getcwd(),
  })
  lu.assertNotNil(result.error)
  lu.assertStrContains(result.error, 'session_id is required')
end

function TestGetSessionReply:testSelfReadIsRefused()
  add_session('reader')
  local result = tools.call('get_session_reply', {
    session_id = 'reader',
  }, { session = 'reader', cwd = vim.fn.getcwd() })
  lu.assertNotNil(result.error)
  lu.assertStrContains(result.error, 'current session')
  lu.assertStrContains(result.error, 'get_history')
end

function TestGetSessionReply:testUnknownTargetErrors()
  add_session('reader')
  local result = tools.call('get_session_reply', {
    session_id = 'nope',
  }, { session = 'reader', cwd = vim.fn.getcwd() })
  lu.assertNotNil(result.error)
  lu.assertStrContains(result.error, 'not found')
end

--- The whitelist belongs to the target: an empty list refuses the read and
--- names the skill that would grant it.
function TestGetSessionReply:testWhitelistIsRequired()
  add_session('reader')
  add_session('target', {
    messages = { { role = 'assistant', content = 'secret' } },
  })

  local result = tools.call('get_session_reply', {
    session_id = 'target',
  }, { session = 'reader', cwd = vim.fn.getcwd() })

  lu.assertNotNil(result.error)
  lu.assertStrContains(result.error, 'does not allow this session')
  lu.assertStrContains(result.error, '/session-allow')
end

-- ─── sync fast path ─────────────────────────────────────────────

function TestGetSessionReply:testReturnsLastAssistantReply()
  add_pair({
    { role = 'user', content = 'question' },
    { role = 'assistant', content = 'first answer' },
    { role = 'user', content = 'again' },
    { role = 'assistant', content = 'second answer' },
    { role = 'tool', content = 'tool output' },
    { on_complete = true, usage = { total_tokens = 10 } },
  })

  local decoded = decode(tools.call('get_session_reply', {
    session_id = 'target',
  }, { session = 'reader', cwd = vim.fn.getcwd() }))

  lu.assertEquals('target', decoded.session_id)
  lu.assertEquals(false, decoded.in_progress)
  lu.assertEquals(false, decoded.timed_out)
  lu.assertEquals(0, decoded.waited_ms)
  lu.assertEquals(6, decoded.message_count)
  lu.assertEquals('second answer', decoded.reply.content)
  lu.assertEquals(3, decoded.reply.index) -- 0-based, bookkeeping skipped
  lu.assertEquals(false, decoded.reply.content_truncated)
  lu.assertEquals(#'second answer', decoded.reply.original_bytes)
  assertJsonNull(decoded.streaming, 'streaming')
  assertJsonNull(decoded.note, 'note')
end

--- An assistant round that only called tools has no content: it is not a
--- reply, so the previous real answer is returned instead.
function TestGetSessionReply:testSkipsToolCallOnlyAssistantRounds()
  add_pair({
    { role = 'assistant', content = 'the answer' },
    {
      role = 'assistant',
      tool_calls = { { ['function'] = { name = 'read_file' } } },
    },
  })

  local decoded = decode(tools.call('get_session_reply', {
    session_id = 'target',
  }, { session = 'reader', cwd = vim.fn.getcwd() }))

  lu.assertEquals('the answer', decoded.reply.content)
  lu.assertEquals(0, decoded.reply.index)
end

function TestGetSessionReply:testReplyToolCallsAreListed()
  add_pair({
    {
      role = 'assistant',
      content = 'done',
      tool_calls = {
        { ['function'] = { name = 'read_file' } },
        { ['function'] = { name = 'git_status' } },
      },
    },
  })

  local decoded = decode(tools.call('get_session_reply', {
    session_id = 'target',
  }, { session = 'reader', cwd = vim.fn.getcwd() }))

  lu.assertEquals({ 'read_file', 'git_status' }, decoded.reply.tool_calls)
end

--- `after_index` is the `message_count` returned by send_message_to_session:
--- an older answer sitting at or before it is not accepted.
function TestGetSessionReply:testAfterIndexSkipsOlderReplies()
  add_pair({
    { role = 'user', content = 'q1' }, -- 0
    { role = 'assistant', content = 'a1' }, -- 1
  })

  local skipped = decode(tools.call('get_session_reply', {
    session_id = 'target',
    after_index = 1,
  }, { session = 'reader', cwd = vim.fn.getcwd() }))

  assertJsonNull(skipped.reply, 'reply')
  lu.assertStrContains(
    skipped.note,
    'No assistant message with content after index 1'
  )
  lu.assertStrContains(skipped.note, 'idle')

  -- The baseline from send_message_to_session is the count before the push,
  -- so index 1 is still > 0 and the reply is accepted.
  local accepted = decode(tools.call('get_session_reply', {
    session_id = 'target',
    after_index = 0,
  }, { session = 'reader', cwd = vim.fn.getcwd() }))

  lu.assertEquals('a1', accepted.reply.content)
  lu.assertEquals(1, accepted.reply.index)
end

function TestGetSessionReply:testEmptyTargetHasNote()
  add_pair({})

  local decoded = decode(tools.call('get_session_reply', {
    session_id = 'target',
  }, { session = 'reader', cwd = vim.fn.getcwd() }))

  assertJsonNull(decoded.reply, 'reply')
  lu.assertEquals(0, decoded.message_count)
  lu.assertStrContains(decoded.note, 'no assistant message with content')
  lu.assertStrContains(decoded.note, 'idle')
end

--- While the target streams, the partial text is reported so a waiting caller
--- can see progress; `in_progress` flags that it is not final.
function TestGetSessionReply:testReportsStreamingPreview()
  add_pair({})

  local partial = 'partial text that is still growing'
  sessions.get_progress_message = function()
    return partial
  end
  sessions.is_in_progress = function()
    return true
  end

  local decoded = decode(tools.call('get_session_reply', {
    session_id = 'target',
  }, { session = 'reader', cwd = vim.fn.getcwd() }))

  lu.assertEquals(true, decoded.in_progress)
  lu.assertEquals(partial, decoded.streaming.content)
  lu.assertEquals(#partial, decoded.streaming.length)
  lu.assertStrContains(decoded.note, 'streaming')
end

-- ─── byte budget ────────────────────────────────────────────────

function TestGetSessionReply:testTruncatesOversizedReply()
  local big = string.rep('x', 5000)
  add_pair({
    { role = 'assistant', content = big },
  })

  local result = tools.call('get_session_reply', {
    session_id = 'target',
    max_bytes = 2048,
  }, { session = 'reader', cwd = vim.fn.getcwd() })

  lu.assertTrue(
    #result.content <= 2048,
    'content within budget: ' .. #result.content
  )

  local decoded = vim.json.decode(result.content)
  lu.assertEquals(true, decoded.reply.content_truncated)
  lu.assertEquals(5000, decoded.reply.original_bytes)
  lu.assertStrContains(decoded.reply.content, 'Content truncated')
  lu.assertStrContains(decoded.reply.content, 'retry with max_bytes=')
end

function TestGetSessionReply:testSmallReplyFitsBudgetUntouched()
  add_pair({
    { role = 'assistant', content = 'short answer' },
  })

  local result = tools.call('get_session_reply', {
    session_id = 'target',
    max_bytes = 2048,
  }, { session = 'reader', cwd = vim.fn.getcwd() })

  local decoded = vim.json.decode(result.content)
  lu.assertEquals('short answer', decoded.reply.content)
  lu.assertEquals(false, decoded.reply.content_truncated)
end

-- ─── wait path ──────────────────────────────────────────────────

--- A busy target makes the call return an asynchronous handle instead of
--- blocking Neovim; the answer arrives through ctx.callback once it is idle.
function TestGetSessionReply:testWaitsForBusyTargetThenDelivers()
  add_pair({
    { role = 'assistant', content = 'old answer' },
  })

  local busy = true
  sessions.is_in_progress = function(id)
    return id == 'target' and busy
  end

  local received = nil
  local handle = tools.call('get_session_reply', {
    session_id = 'target',
    after_index = 0,
    wait_seconds = 5,
  }, {
    session = 'reader',
    cwd = vim.fn.getcwd(),
    callback = function(res)
      received = res
    end,
  })

  lu.assertNotNil(handle.mcp_tool_call_id)
  lu.assertTrue(handle.mcp_tool_call_id < 0, 'synthetic negative handle')

  -- The target finishes its turn and writes the reply.
  vim.defer_fn(function()
    table.insert(storage.sessions['target'].messages, {
      role = 'assistant',
      content = 'the awaited answer',
    })
    busy = false
  end, 400)

  lu.assertTrue(
    vim.wait(5000, function()
      return received ~= nil
    end, 20),
    'callback delivered'
  )

  lu.assertEquals(handle.mcp_tool_call_id, received.mcp_tool_call_id)
  local decoded = vim.json.decode(received.content)
  lu.assertEquals('the awaited answer', decoded.reply.content)
  lu.assertEquals(false, decoded.timed_out)
  assertJsonNull(decoded.note, 'note')
  lu.assertTrue(decoded.waited_ms >= 0)
end

function TestGetSessionReply:testWaitTimesOut()
  add_pair({
    { role = 'assistant', content = 'old answer' },
  })

  sessions.is_in_progress = function(id)
    return id == 'target'
  end

  local received = nil
  local handle = tools.call('get_session_reply', {
    session_id = 'target',
    after_index = 0,
    wait_seconds = 1,
  }, {
    session = 'reader',
    cwd = vim.fn.getcwd(),
    callback = function(res)
      received = res
    end,
  })
  lu.assertTrue(handle.mcp_tool_call_id < 0)

  lu.assertTrue(
    vim.wait(5000, function()
      return received ~= nil
    end, 20),
    'callback delivered on timeout'
  )

  local decoded = vim.json.decode(received.content)
  lu.assertEquals(true, decoded.timed_out)
  -- The old answer sits at or before after_index, so it is not a reply here.
  assertJsonNull(decoded.reply, 'reply')
  lu.assertStrContains(decoded.note, 'Timed out')
  lu.assertTrue(decoded.waited_ms >= 1000, 'waited_ms ' .. decoded.waited_ms)
end

--- `/stop` on the waiting session releases the handle: no callback may fire
--- afterwards, otherwise a tool message lands in a cancelled turn.
function TestGetSessionReply:testCancelHandlerStopsTheWait()
  add_pair({})

  sessions.is_in_progress = function(id)
    return id == 'target'
  end

  local received = nil
  local handle = tools.call('get_session_reply', {
    session_id = 'target',
    wait_seconds = 5,
  }, {
    session = 'reader',
    cwd = vim.fn.getcwd(),
    callback = function(res)
      received = res
    end,
  })

  local async = require('chat.sessions.async')
  lu.assertTrue(async.cancel_handle(handle.mcp_tool_call_id), 'cancel handled')

  vim.wait(600, function()
    return false
  end)
  lu.assertNil(received, 'no result after cancel')
end

--- A target deleted mid-wait ends the wait with an error instead of leaking
--- the handle until the timeout.
function TestGetSessionReply:testTargetDeletedDuringWaitErrors()
  add_pair({})

  sessions.is_in_progress = function(id)
    return id == 'target'
  end

  local received = nil
  tools.call('get_session_reply', {
    session_id = 'target',
    wait_seconds = 5,
  }, {
    session = 'reader',
    cwd = vim.fn.getcwd(),
    callback = function(res)
      received = res
    end,
  })

  vim.defer_fn(function()
    storage.sessions['target'] = nil
  end, 200)

  lu.assertTrue(
    vim.wait(5000, function()
      return received ~= nil
    end, 20),
    'callback delivered'
  )
  lu.assertNotNil(received.error)
  lu.assertStrContains(received.error, 'not found')
end

-- ─── idle fast path / scheme ────────────────────────────────────

--- An idle target never enters the async machinery even with wait_seconds set.
function TestGetSessionReply:testIdleTargetReturnsImmediately()
  add_pair({
    { role = 'assistant', content = 'ready' },
  })

  sessions.is_in_progress = function()
    return false
  end

  local result = tools.call('get_session_reply', {
    session_id = 'target',
    wait_seconds = 60,
  }, {
    session = 'reader',
    cwd = vim.fn.getcwd(),
    callback = function()
      error('must not call back for an idle target')
    end,
  })

  lu.assertNotNil(result.content)
  lu.assertNil(result.mcp_tool_call_id)
  local decoded = vim.json.decode(result.content)
  lu.assertEquals('ready', decoded.reply.content)
end

function TestGetSessionReply:testSchemeValidates()
  local tool = require('chat.tools.get_session_reply')
  local errors = tools.validate_scheme(tool.scheme())
  lu.assertEquals(0, #errors, table.concat(errors, '\n  '))

  local scheme = tool.scheme()['function']
  lu.assertEquals('get_session_reply', scheme.name)
  lu.assertEquals({ 'session_id' }, scheme.parameters.required)
  lu.assertNotNil(scheme.parameters.properties.after_index)
  lu.assertNotNil(scheme.parameters.properties.wait_seconds)
  lu.assertNotNil(scheme.parameters.properties.max_bytes)
end

function TestGetSessionReply:testInfoFormatting()
  local tool = require('chat.tools.get_session_reply')

  lu.assertEquals(
    'get_session_reply session_id=t1 after_index=3 wait_seconds=60',
    tool.info({ session_id = 't1', after_index = 3, wait_seconds = 60 }, {})
  )
  lu.assertEquals(
    'get_session_reply session_id=t1',
    tool.info('{"session_id":"t1"}', {})
  )
  lu.assertEquals('get_session_reply', tool.info('not json', {}))
end

return TestGetSessionReply

