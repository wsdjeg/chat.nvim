-- Coverage for "a request that never starts must still tell the user".
--
-- A provider without an api key makes `chat.protocol.request` return no job
-- id. Before, only a log line was written: the chat window stayed empty, no
-- reply ever arrived, the queue requeued the message (keeping the session
-- listed as `in_progress` for the HTTP API) and a remote client (Nova) kept
-- its in-progress indicator forever because no `done` frame was ever sent.
--
-- These tests cover the three pieces that now close that gap:
--   * chat.protocol.request explains why nothing started
--   * chat.sessions.errors appends a visible error message + a `done` frame
--   * windows.send_message reports the failed turn as handled (queue drains)

local lu = require('luaunit')

local config = require('chat.config')
local sessions = require('chat.sessions')
local storage = require('chat.sessions.storage')
local windows = require('chat.windows')
local protocol = require('chat.protocol')
local spinners = require('chat.spinners')
local tokens = require('chat.tokens')
local queue = require('chat.queue')
local errors = require('chat.sessions.errors')

TestRequestFailureReason = {}

function TestRequestFailureReason:setUp()
  self.saved_provider = sessions.get_session_provider
  self.saved_api_key = config.config.api_key
  config.config.api_key = {}
  tokens.reset()
end

function TestRequestFailureReason:tearDown()
  sessions.get_session_provider = self.saved_provider
  config.config.api_key = self.saved_api_key
  package.preload['chat.providers.failtest'] = nil
  package.loaded['chat.providers.failtest'] = nil
  tokens.reset()
end

--- Register a provider whose `request` needs no api key at all (like ollama).
local function provider_without_key(request_result)
  package.preload['chat.providers.failtest'] = function()
    return {
      protocol = 'openai',
      request = function()
        return request_result
      end,
    }
  end
  package.loaded['chat.providers.failtest'] = nil
end

function TestRequestFailureReason:testMissingApiKeyIsExplained()
  -- `deepseek` is a key-based provider: without a key its request returns nil
  config.config.api_key = {}
  sessions.get_session_provider = function()
    return 'deepseek'
  end

  local jobid, err = protocol.request({ session = 's', messages = {} })
  lu.assertNil(jobid)
  lu.assertNotNil(err)
  lu.assertStrContains(err, 'No API key configured')
  lu.assertStrContains(err, 'deepseek')
  lu.assertStrContains(err, 'api_key.deepseek')
end

function TestRequestFailureReason:testUnknownProviderIsExplained()
  sessions.get_session_provider = function()
    return 'no-such-provider-at-all'
  end

  local jobid, err = protocol.request({ session = 's', messages = {} })
  lu.assertNil(jobid)
  lu.assertStrContains(err, 'Unknown provider')
  lu.assertStrContains(err, 'no-such-provider-at-all')
end

function TestRequestFailureReason:testMissingProviderIsExplained()
  sessions.get_session_provider = function()
    return nil
  end

  local jobid, err = protocol.request({ session = 's', messages = {} })
  lu.assertNil(jobid)
  lu.assertStrContains(err, 'No provider')
end

function TestRequestFailureReason:testSuccessReturnsNoReason()
  -- A provider that needs no key (ollama-like) still starts a request
  provider_without_key(4242)
  sessions.get_session_provider = function()
    return 'failtest'
  end

  local jobid, err = protocol.request({ session = 's', messages = {} })
  lu.assertEquals(4242, jobid)
  lu.assertNil(err)
end

function TestRequestFailureReason:testProviderWithKeyButNilReturnIsExplained()
  -- The key is configured, so the generic reason is used instead of blaming
  -- the api key
  config.config.api_key = { failtest = 'key' }
  provider_without_key(nil)
  sessions.get_session_provider = function()
    return 'failtest'
  end

  local jobid, err = protocol.request({ session = 's', messages = {} })
  lu.assertNil(jobid)
  lu.assertStrContains(err, 'Failed to start the request')
  lu.assertNotStrContains(err, 'No API key configured')
end

-- =========================================================================
-- chat.sessions.errors
-- =========================================================================

TestSessionErrors = {}

function TestSessionErrors:setUp()
  self.sid = 'errors-' .. tostring(math.random(100000, 999999))
  storage.sessions[self.sid] = {
    id = self.sid,
    messages = {},
    cwd = vim.fs.normalize(vim.fn.getcwd()),
  }
  self.orig = {}
  for _, name in ipairs({ 'on_message' }) do
    table.insert(self.orig, { module = windows, name = name, fn = windows[name] })
  end
  self.win_messages = {}
  windows.on_message = function(_, msg)
    table.insert(self.win_messages, msg)
  end

  -- capture the SSE `done` frame without opening a socket
  self.sse = package.loaded['chat.http.sse']
  self.published = {}
  if self.sse then
    table.insert(self.orig, {
      module = self.sse,
      name = 'publish_done',
      fn = self.sse.publish_done,
    })
    self.sse.publish_done = function(data)
      table.insert(self.published, data)
    end
  end
end

function TestSessionErrors:tearDown()
  for _, entry in ipairs(self.orig) do
    entry.module[entry.name] = entry.fn
  end
  storage.sessions[self.sid] = nil
end

function TestSessionErrors:testAppendStoresMessageAndNotifies()
  local msg = errors.append(self.sid, 'No API key configured')
  lu.assertNotNil(msg)
  lu.assertEquals('No API key configured', msg.error)
  lu.assertEquals(1, #storage.sessions[self.sid].messages)
  lu.assertEquals(
    'No API key configured',
    storage.sessions[self.sid].messages[1].error
  )
  lu.assertEquals(1, #self.win_messages)
end

function TestSessionErrors:testAppendFallsBackToGenericText()
  errors.append(self.sid, nil)
  lu.assertEquals(errors.FALLBACK, storage.sessions[self.sid].messages[1].error)
end

function TestSessionErrors:testAppendSkipsUnknownSession()
  lu.assertNil(errors.append('definitely-not-a-session', 'x'))
end

function TestSessionErrors:testAppendPublishesDoneFrameForSubscribers()
  if not self.sse then
    return
  end
  errors.append(self.sid, 'No API key configured')
  lu.assertEquals(1, #self.published)
  local frame = self.published[1]
  lu.assertEquals(self.sid, frame.session)
  lu.assertFalse(frame.complete)
  lu.assertTrue(frame.aborted)
  -- the reason travels with the frame so a client can show it without a
  -- second history request
  lu.assertEquals('No API key configured', frame.error)
end

-- =========================================================================
-- windows.send_message: a failed request is a finished turn
-- =========================================================================

TestSendMessageFailure = {}

function TestSendMessageFailure:setUp()
  self.sid = 'send-fail-' .. tostring(math.random(100000, 999999))
  storage.sessions[self.sid] = {
    id = self.sid,
    messages = {},
    cwd = vim.fs.normalize(vim.fn.getcwd()),
  }
  self.orig = {}

  local function save(module, name)
    table.insert(self.orig, { module = module, name = name, fn = module[name] })
  end

  save(sessions, 'get_session_provider')
  sessions.get_session_provider = function()
    return 'deepseek'
  end
  self.api_key_orig = config.config.api_key
  config.config.api_key = {}
  tokens.reset()

  save(spinners, 'start')
  self.spinner_starts = 0
  spinners.start = function()
    self.spinner_starts = self.spinner_starts + 1
  end
  save(windows, 'on_message')
  self.win_messages = {}
  windows.on_message = function(_, msg)
    table.insert(self.win_messages, msg)
  end
  save(protocol, 'request')
  self.protocol_calls = 0
  protocol.request = function()
    self.protocol_calls = self.protocol_calls + 1
    return nil, 'No API key configured for provider deepseek'
  end
end

function TestSendMessageFailure:tearDown()
  for _, entry in ipairs(self.orig) do
    entry.module[entry.name] = entry.fn
  end
  config.config.api_key = self.api_key_orig
  tokens.reset()
  storage.sessions[self.sid] = nil
end

function TestSendMessageFailure:testFailedRequestIsReportedAsHandled()
  -- Returning true lets the queue drop the entry. Leaving it pending kept
  -- `queue.has_pending()` true, so the HTTP API listed the session as
  -- `in_progress` forever and the user message was retried (duplicating
  -- the error) a couple more times.
  local handled = windows.send_message(self.sid, 'hello')
  lu.assertTrue(handled)
  lu.assertEquals(1, self.protocol_calls)
  lu.assertEquals(0, self.spinner_starts)
end

function TestSendMessageFailure:testFailedRequestAppendsReasonToHistory()
  windows.send_message(self.sid, 'hello')
  local msgs = storage.sessions[self.sid].messages
  local err
  for _, m in ipairs(msgs) do
    if m.error then
      err = m.error
    end
  end
  lu.assertNotNil(err, 'the reason must land in the history')
  lu.assertStrContains(err, 'No API key configured')
end

function TestSendMessageFailure:testFailedRequestStillAppendsUserMessage()
  -- The user's text stays in the history so it can be retried after fixing
  -- the configuration
  windows.send_message(self.sid, 'hello')
  lu.assertEquals('user', storage.sessions[self.sid].messages[1].role)
  lu.assertEquals('hello', storage.sessions[self.sid].messages[1].content)
end

function TestSendMessageFailure:testQueueDrainsAfterFailedSend()
  -- End-to-end: a queued message whose request cannot start must not stay
  -- pending (that is what kept the session `in_progress` for remote clients)
  queue.stop()
  queue.push(self.sid, { content = 'queued text', origin = 'http' })
  vim.wait(200, function()
    return not queue.has_pending(self.sid)
  end)
  lu.assertFalse(not not queue.has_pending(self.sid))
  lu.assertEquals(1, self.protocol_calls)
end

return TestRequestFailureReason, TestSessionErrors, TestSendMessageFailure

