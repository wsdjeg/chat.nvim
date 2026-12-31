-- Direct dispatch coverage for lua/chat/http/routes.lua
-- Calls routes.handle_request with a fake uv client.
local lu = require('luaunit')
local routes = require('chat.http.routes')
local sessions = require('chat.sessions')
local config = require('chat.config')

local real_windows = package.loaded['chat.windows'] or require('chat.windows')
local real_protocol = package.loaded['chat.protocol'] or require('chat.protocol')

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

--- Dispatch a request, return (client, status_code, body_text)
local function req(method, path, body, extra_headers)
  body = body or ''
  local headers = vim.tbl_extend('force', {
    ['x-api-key'] = 'routes-test-key',
  }, extra_headers or {})
  local c = make_client()
  routes.handle_request(c, method, path, headers, body, #body)
  if #c.written == 0 then
    return c, nil, nil
  end
  local head, body_text = c.written[1]:match('^(.-)\r\n\r\n(.*)$')
  local status = tonumber(head:match('^HTTP/1%.1 (%d+)'))
  return c, status, body_text
end

TestHTTPRoutes = {}

local test_storage_dir
local test_cache_dir
local upload_root

function TestHTTPRoutes:setUp()
  test_storage_dir = vim.fn.tempname() .. '_routes_test/'
  vim.fn.mkdir(test_storage_dir, 'p')
  config.setup({
    storage_dir = test_storage_dir,
    http = {
      enabled = true,
      host = '127.0.0.1',
      port = 9877,
      api_key = 'routes-test-key',
    },
    memory = {
      enable = true,
      storage_dir = test_storage_dir .. 'memory/',
    },
  })

  test_cache_dir = vim.fn.tempname() .. '/'
  sessions.set_cache_dir(test_cache_dir)

  -- upload area inside cwd (allowed_path) for upload tests
  upload_root = vim.fn.getcwd() .. '/.tmp_upload_test_' .. os.time() .. '_' .. math.random(1000, 9999)
  vim.fn.mkdir(upload_root, 'p')
  config.config.allowed_path = vim.fn.getcwd()

  -- Stub windows so session ops don't touch real UI
  package.loaded['chat.windows'] = {
    is_open = function()
      return false
    end,
    open = function() end,
    current_session = function()
      return ''
    end,
    render_result_buf = function() end,
    set_result_win_title = function() end,
    send_message = function()
      return true -- treat queue pushes as handled
    end,
    on_message = function() end,
  }

  self.sid = sessions.new()
  -- 释放「当前秒」id，避免测试内新建会话触发 #7 同秒冲突
  local storage = require('chat.sessions.storage')
  local sid = 'routes-' .. self.sid .. '-' .. math.random(100000, 999999)
  storage.sessions[sid] = storage.sessions[self.sid]
  storage.sessions[sid].id = sid
  storage.sessions[self.sid] = nil
  self.sid = sid
end

function TestHTTPRoutes:tearDown()
  package.loaded['chat.windows'] = real_windows
  package.loaded['chat.protocol'] = real_protocol
  package.loaded['logger.base'] = nil
  config.config.allowed_path = vim.fn.getcwd()
  vim.fn.delete(test_cache_dir, 'rf')
  -- The trash is a *sibling* of the cache directory, so deleting the cache
  -- directory leaves it behind. Clean both.
  local storage = require('chat.sessions.storage')
  vim.fn.delete(storage.trash_dir, 'rf')
  if test_storage_dir and vim.fn.isdirectory(test_storage_dir) == 1 then
    vim.fn.delete(test_storage_dir, 'rf')
  end
  if upload_root and vim.fn.isdirectory(upload_root) == 1 then
    vim.fn.delete(upload_root, 'rf')
  end
end

local function wait_for_write(c)
  vim.wait(1000, function()
    return #c.written > 0
  end, 20)
end

-- ─── auth ───────────────────────────────────────────────

function TestHTTPRoutes:test_auth_required()
  local c = make_client()
  routes.handle_request(c, 'GET', '/sessions', {}, '', 0)
  lu.assertTrue(#c.written > 0)
  lu.assertStrContains(c.written[1], '401')
  -- 401 carries a JSON body so clients can tell an auth rejection
  -- apart from a dropped connection
  lu.assertStrContains(c.written[1], 'Content-Type: application/json')
  lu.assertStrContains(c.written[1], '"error":"Unauthorized"')

  -- wrong key: same shape
  local _, status, body_text = req('GET', '/sessions', '', { ['x-api-key'] = 'nope' })
  lu.assertEquals(status, 401)
  lu.assertStrContains(body_text, 'Unauthorized')
end

function TestHTTPRoutes:test_unknown_route_404()
  local _, status = req('GET', '/nope')
  lu.assertEquals(status, 404)
end

-- ─── GET /sessions ──────────────────────────────────────

function TestHTTPRoutes:test_list_sessions()
  sessions.set_session_title(self.sid, 'My Title')
  sessions.append_message(self.sid, {
    role = 'user',
    content = string.rep('x', 200),
    created = os.time(),
  })
  local _, status, body = req('GET', '/sessions')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  local mine = vim.tbl_filter(function(s)
    return s.id == self.sid
  end, data)
  lu.assertEquals(#mine, 1)
  lu.assertEquals(mine[1].title, 'My Title')
  lu.assertEquals(mine[1].message_count, 1)
  lu.assertStrContains(mine[1].last_message.content, '...')
  -- usage is zero for sessions without assistant usage records
  lu.assertEquals(mine[1].usage.total_tokens, 0)
  lu.assertEquals(mine[1].usage.prompt_tokens, 0)
  lu.assertEquals(mine[1].usage.completion_tokens, 0)
  lu.assertEquals(mine[1].usage.cached_tokens, 0)
  -- pin defaults to false; in_progress is nil-or-boolean
  lu.assertFalse(mine[1].pin)
  lu.assertNil(mine[1].in_progress)
end

function TestHTTPRoutes:test_list_sessions_title_from_first_user()
  local sid2 = sessions.new()
  sessions.append_message(sid2, {
    role = 'user',
    content = string.rep('y', 80),
    created = os.time(),
  })
  local _, status, body = req('GET', '/sessions')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  local mine = vim.tbl_filter(function(s)
    return s.id == sid2
  end, data)
  lu.assertEquals(#mine[1].title, 53, 'title truncated to 50 + ...')
  lu.assertStrContains(mine[1].title, '...')
end

-- ─── GET /sessions/:id ──────────────────────────────────

function TestHTTPRoutes:test_get_session()
  local _, status, body = req('GET', '/sessions/' .. self.sid)
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.id, self.sid)
  lu.assertEquals(data.message_count, 0)
  lu.assertNil(data.last_message)
  lu.assertEquals(data.usage.total_tokens, 0)
  lu.assertEquals(data.usage.prompt_tokens, 0)
  lu.assertEquals(data.usage.completion_tokens, 0)
  lu.assertEquals(data.usage.cached_tokens, 0)
end

function TestHTTPRoutes:test_get_session_404()
  local _, status = req('GET', '/sessions/does-not-exist')
  lu.assertEquals(status, 404)
end

-- ─── GET /sessions usage tokens ─────────────────────────

function TestHTTPRoutes:test_sessions_usage_tokens()
  sessions.append_message(self.sid, {
    role = 'user',
    content = 'hello',
    created = os.time(),
  })
  sessions.append_message(self.sid, {
    role = 'assistant',
    content = 'hi there',
    created = os.time(),
    usage = {
      total_tokens = 120,
      prompt_tokens = 100,
      completion_tokens = 20,
    },
  })
  sessions.append_message(self.sid, {
    role = 'assistant',
    content = 'more',
    created = os.time(),
    usage = {
      total_tokens = 50,
      prompt_tokens = 30,
      completion_tokens = 20,
      prompt_cache_hit_tokens = 10,
    },
  })

  -- GET /sessions/:id returns summed usage
  local _, status, body = req('GET', '/sessions/' .. self.sid)
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.usage.total_tokens, 170)
  lu.assertEquals(data.usage.prompt_tokens, 130)
  lu.assertEquals(data.usage.completion_tokens, 40)
  -- deepseek-style cache field is normalized into cached_tokens
  lu.assertEquals(data.usage.cached_tokens, 10)

  -- GET /sessions returns the same usage for this session
  local _, status2, body2 = req('GET', '/sessions')
  lu.assertEquals(status2, 200)
  local list = vim.json.decode(body2)
  local mine = vim.tbl_filter(function(s)
    return s.id == self.sid
  end, list)
  lu.assertEquals(#mine, 1)
  lu.assertEquals(mine[1].usage.total_tokens, 170)
  lu.assertEquals(mine[1].usage.prompt_tokens, 130)
  lu.assertEquals(mine[1].usage.completion_tokens, 40)
  lu.assertEquals(mine[1].usage.cached_tokens, 10)
end

function TestHTTPRoutes:test_sessions_usage_independent_per_session()
  -- Seed a second session directly in storage: sessions.new() ids are
  -- second-resolution timestamps and would collide with self.sid when
  -- called within the same second.
  local sid2 = '2099-01-01-00-00-00'
  require('chat.sessions.storage').sessions[sid2] = {
    id = sid2,
    messages = {},
    provider = 'test-provider',
    model = 'test-model',
    cwd = vim.fn.getcwd(),
  }
  sessions.append_message(self.sid, {
    role = 'assistant',
    content = 'first',
    created = os.time(),
    usage = { total_tokens = 30, prompt_tokens = 20, completion_tokens = 10 },
  })
  sessions.append_message(sid2, {
    role = 'assistant',
    content = 'second',
    created = os.time(),
    usage = { total_tokens = 7, prompt_tokens = 5, completion_tokens = 2 },
  })

  local _, status, body = req('GET', '/sessions')
  lu.assertEquals(status, 200)
  local by_id = {}
  for _, s in ipairs(vim.json.decode(body)) do
    by_id[s.id] = s
  end
  lu.assertEquals(by_id[self.sid].usage.total_tokens, 30)
  lu.assertEquals(by_id[self.sid].usage.prompt_tokens, 20)
  lu.assertEquals(by_id[self.sid].usage.completion_tokens, 10)
  lu.assertEquals(by_id[sid2].usage.total_tokens, 7)
  lu.assertEquals(by_id[sid2].usage.prompt_tokens, 5)
  lu.assertEquals(by_id[sid2].usage.completion_tokens, 2)
end

function TestHTTPRoutes:test_sessions_usage_zero_after_clear()
  sessions.append_message(self.sid, {
    role = 'assistant',
    content = 'spent',
    created = os.time(),
    usage = { total_tokens = 99, prompt_tokens = 90, completion_tokens = 9 },
  })
  lu.assertTrue(sessions.clear(self.sid))

  local _, status, body = req('GET', '/sessions/' .. self.sid)
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.message_count, 0)
  lu.assertEquals(data.usage.total_tokens, 0)
  lu.assertEquals(data.usage.prompt_tokens, 0)
  lu.assertEquals(data.usage.completion_tokens, 0)
  lu.assertEquals(data.usage.cached_tokens, 0)
  lu.assertNotNil(data.cleared_at)
end

-- ─── GET /sessions/:id/raw ──────────────────────────────

function TestHTTPRoutes:test_get_session_raw()
  sessions.append_message(self.sid, {
    role = 'user',
    content = 'cached',
    created = os.time(),
  })
  sessions.write_cache(self.sid)
  local c = make_client()
  routes.handle_request(c, 'GET', '/sessions/' .. self.sid .. '/raw', {
    ['x-api-key'] = 'routes-test-key',
  }, '', 0)
  wait_for_write(c)
  lu.assertTrue(#c.written > 0, 'async read should respond')
  lu.assertStrContains(c.written[1], '200')
  lu.assertStrContains(c.written[1], 'cached')
end

function TestHTTPRoutes:test_get_session_raw_missing_file()
  -- session exists but cache file was never written -> 404
  local c = make_client()
  routes.handle_request(c, 'GET', '/sessions/' .. self.sid .. '/raw', {
    ['x-api-key'] = 'routes-test-key',
  }, '', 0)
  wait_for_write(c)
  lu.assertTrue(#c.written > 0)
  lu.assertStrContains(c.written[1], '404')
end

-- ─── GET /providers and /skills ─────────────────────────

function TestHTTPRoutes:test_list_providers()
  local _, status, body = req('GET', '/providers')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertTrue(#data > 0, 'provider files found')
  -- sorted
  for i = 2, #data do
    lu.assertTrue(data[i - 1].name <= data[i].name, 'sorted by name')
  end
end

function TestHTTPRoutes:test_list_providers_reports_display_name()
  -- Rendering only: `name` stays the value a client sends back to
  -- PUT /session/:id/provider, and `display_name` falls back to `name` for a
  -- provider that does not declare one.
  package.preload['chat.providers.routes_fake'] = function()
    return {
      display_name = 'Routes Fake',
      available_models = function() return { 'rf-model' } end,
    }
  end
  package.loaded['chat.providers.routes_fake'] = nil
  local providers = require('chat.providers')
  local real_list = providers.list
  providers.list = function() return { 'routes_fake' } end

  local _, status, body = req('GET', '/providers')
  providers.list = real_list
  package.preload['chat.providers.routes_fake'] = nil
  package.loaded['chat.providers.routes_fake'] = nil

  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals('routes_fake', data[1].name, 'name is the module name')
  lu.assertEquals('Routes Fake', data[1].display_name)
  lu.assertEquals({ 'rf-model' }, data[1].models)
end

function TestHTTPRoutes:test_list_providers_display_name_defaults_to_name()
  local _, status, body = req('GET', '/providers')
  lu.assertEquals(status, 200)
  for _, entry in ipairs(vim.json.decode(body)) do
    lu.assertEquals('string', type(entry.display_name), entry.name .. ' has a display_name')
  end
end

function TestHTTPRoutes:test_list_skills()
  local _, status, body = req('GET', '/skills')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertTrue(#data > 0)
  lu.assertEquals(type(data[1].name), 'string')
end

-- ─── POST /session/new ──────────────────────────────────

function TestHTTPRoutes:test_new_session_default()
  local _, status, body = req('POST', '/session/new', '')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertTrue(sessions.exists(data.id))
  lu.assertEquals(data.message_count, 0)
  lu.assertEquals(data.usage.total_tokens, 0)
  lu.assertEquals(data.usage.prompt_tokens, 0)
  lu.assertEquals(data.usage.completion_tokens, 0)
  lu.assertEquals(data.usage.cached_tokens, 0)
end

function TestHTTPRoutes:test_new_session_with_provider_model()
  local _, status, body = req(
    'POST',
    '/session/new',
    '{"provider":"openai","model":"gpt-4o"}'
  )
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.provider, 'openai')
  lu.assertEquals(data.model, 'gpt-4o')
  lu.assertEquals(data.usage.total_tokens, 0)
  lu.assertEquals(data.usage.prompt_tokens, 0)
  lu.assertEquals(data.usage.completion_tokens, 0)
  lu.assertEquals(data.usage.cached_tokens, 0)
end

function TestHTTPRoutes:test_new_session_provider_only_auto_model()
  -- provider without model: first available model is auto-selected
  package.loaded['chat.providers.routes-auto-test'] = nil
  package.preload['chat.providers.routes-auto-test'] = function()
    return {
      available_models = function()
        return { 'auto-model-1', 'auto-model-2' }
      end,
    }
  end
  local _, status, body = req(
    'POST',
    '/session/new',
    '{"provider":"routes-auto-test"}'
  )
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.provider, 'routes-auto-test')
  lu.assertEquals(data.model, 'auto-model-1')
  package.preload['chat.providers.routes-auto-test'] = nil
  package.loaded['chat.providers.routes-auto-test'] = nil
end

function TestHTTPRoutes:test_new_session_with_reasoning_effort()
  local _, status, body = req(
    'POST',
    '/session/new',
    '{"provider":"openai","model":"gpt-4o","reasoning_effort":"low"}'
  )
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.reasoning_effort, 'low')
  lu.assertEquals(sessions.get_session_reasoning_effort(data.id), 'low')
end

function TestHTTPRoutes:test_new_session_unknown_reasoning_rejected()
  -- An unknown level is rejected before the session is created, so it cannot
  -- leave a stranded session behind.
  local _, status, body = req(
    'POST',
    '/session/new',
    '{"reasoning_effort":"ultra"}'
  )
  lu.assertEquals(status, 400)
  lu.assertStrContains(body, 'Unknown reasoning effort')
end

function TestHTTPRoutes:test_new_session_without_effort_keeps_config_default()
  local _, status, body = req('POST', '/session/new', '')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  -- no field given: the config default copied into the new session survives
  lu.assertEquals(
    data.reasoning_effort,
    config.config.reasoning_effort
  )
end

function TestHTTPRoutes:test_new_session_provider_only_unknown_module()
  -- An unknown provider module is rejected instead of being written into the
  -- new session: that session would only fail later, at request time.
  local _, status, body = req(
    'POST',
    '/session/new',
    '{"provider":"routes-ghost-test"}'
  )
  lu.assertEquals(status, 400)
  lu.assertStrContains(body, 'Unknown provider')
end

function TestHTTPRoutes:test_new_session_invalid_body_ignored()
  local _, status, body = req('POST', '/session/new', 'not-json{')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertTrue(sessions.exists(data.id))
  lu.assertEquals(data.usage.total_tokens, 0)
  lu.assertEquals(data.usage.prompt_tokens, 0)
  lu.assertEquals(data.usage.completion_tokens, 0)
  lu.assertEquals(data.usage.cached_tokens, 0)
end

function TestHTTPRoutes:test_new_session_empty_fields_ignored()
  local _, status, body = req('POST', '/session/new', '{"provider":"","model":42}')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  -- empty/wrong-typed fields ignored, default provider retained
  lu.assertEquals(data.provider, 'test-provider')
  lu.assertEquals(data.usage.total_tokens, 0)
  lu.assertEquals(data.usage.prompt_tokens, 0)
  lu.assertEquals(data.usage.completion_tokens, 0)
  lu.assertEquals(data.usage.cached_tokens, 0)
end

-- ─── DELETE /session/:id ────────────────────────────────

function TestHTTPRoutes:test_delete_session()
  local sid = sessions.new()
  local _, status = req('DELETE', '/session/' .. sid)
  lu.assertEquals(status, 204)
  lu.assertFalse(sessions.exists(sid))
end

function TestHTTPRoutes:test_delete_session_404()
  local _, status = req('DELETE', '/session/ghost')
  lu.assertEquals(status, 404)
end

function TestHTTPRoutes:test_delete_session_in_progress_409()
  local progress = require('chat.sessions.progress')
  progress.set_session_jobid(self.sid, 99999)
  local _, status, body = req('DELETE', '/session/' .. self.sid)
  lu.assertEquals(status, 409)
  lu.assertStrContains(body, 'in progress')
  progress.on_progress_exit(99999, 0, 0)
end

-- ─── POST /session/:id/stop ─────────────────────────────

function TestHTTPRoutes:test_stop_session()
  local _, status = req('POST', '/session/' .. self.sid .. '/stop', '')
  lu.assertEquals(status, 204)
end

function TestHTTPRoutes:test_stop_session_404()
  local _, status = req('POST', '/session/ghost/stop', '')
  lu.assertEquals(status, 404)
end

-- ─── POST /session/:id/clear ────────────────────────────

function TestHTTPRoutes:test_clear_session()
  sessions.append_message(self.sid, {
    role = 'user',
    content = 'x',
    created = os.time(),
  })
  local _, status = req('POST', '/session/' .. self.sid .. '/clear', '')
  lu.assertEquals(status, 204)
  lu.assertEquals(#sessions.get_messages(self.sid), 0)
end

function TestHTTPRoutes:test_clear_session_404()
  local _, status = req('POST', '/session/ghost/clear', '')
  lu.assertEquals(status, 404)
end

function TestHTTPRoutes:test_clear_session_in_progress_409()
  local progress = require('chat.sessions.progress')
  progress.set_session_jobid(self.sid, 99998)
  local _, status = req('POST', '/session/' .. self.sid .. '/clear', '')
  lu.assertEquals(status, 409)
  progress.on_progress_exit(99998, 0, 0)
end

-- ─── PUT /session/:id/provider ──────────────────────────

function TestHTTPRoutes:test_set_provider()
  local _, status = req(
    'PUT',
    '/session/' .. self.sid .. '/provider',
    '{"provider":"anthropic"}'
  )
  lu.assertEquals(status, 204)
  lu.assertEquals(sessions.get_session_provider(self.sid), 'anthropic')
end

function TestHTTPRoutes:test_set_provider_404()
  local _, status = req('PUT', '/session/ghost/provider', '{"provider":"x"}')
  lu.assertEquals(status, 404)
end

function TestHTTPRoutes:test_set_provider_invalid_json()
  local _, status = req('PUT', '/session/' .. self.sid .. '/provider', '{bad')
  lu.assertEquals(status, 400)
end

function TestHTTPRoutes:test_set_provider_missing()
  local _, status = req('PUT', '/session/' .. self.sid .. '/provider', '{}')
  lu.assertEquals(status, 400)
end

function TestHTTPRoutes:test_set_provider_wrong_type()
  local _, status = req(
    'PUT',
    '/session/' .. self.sid .. '/provider',
    '{"provider":123}'
  )
  lu.assertEquals(status, 400)
end

function TestHTTPRoutes:test_set_provider_auto_picks_first_model()
  -- provider without model: first available model is auto-selected
  package.loaded['chat.providers.routes-auto-test'] = nil
  package.preload['chat.providers.routes-auto-test'] = function()
    return {
      available_models = function()
        return { 'auto-model-1', 'auto-model-2' }
      end,
    }
  end
  local _, status = req(
    'PUT',
    '/session/' .. self.sid .. '/provider',
    '{"provider":"routes-auto-test"}'
  )
  lu.assertEquals(status, 204)
  lu.assertEquals(sessions.get_session_provider(self.sid), 'routes-auto-test')
  lu.assertEquals(sessions.get_session_model(self.sid), 'auto-model-1')
  package.preload['chat.providers.routes-auto-test'] = nil
  package.loaded['chat.providers.routes-auto-test'] = nil
end

function TestHTTPRoutes:test_set_provider_with_model_skips_auto()
  -- explicit model wins over auto-selection
  package.loaded['chat.providers.routes-auto-test'] = nil
  package.preload['chat.providers.routes-auto-test'] = function()
    return {
      available_models = function()
        return { 'auto-model-1', 'auto-model-2' }
      end,
    }
  end
  local _, status = req(
    'PUT',
    '/session/' .. self.sid .. '/provider',
    '{"provider":"routes-auto-test","model":"explicit-model"}'
  )
  lu.assertEquals(status, 204)
  lu.assertEquals(sessions.get_session_model(self.sid), 'explicit-model')
  package.preload['chat.providers.routes-auto-test'] = nil
  package.loaded['chat.providers.routes-auto-test'] = nil
end

function TestHTTPRoutes:test_set_provider_no_models_keeps_model()
  -- empty model list: keep the current model
  package.loaded['chat.providers.routes-empty-test'] = nil
  package.preload['chat.providers.routes-empty-test'] = function()
    return {
      available_models = function()
        return {}
      end,
    }
  end
  local before = sessions.get_session_model(self.sid)
  local _, status = req(
    'PUT',
    '/session/' .. self.sid .. '/provider',
    '{"provider":"routes-empty-test"}'
  )
  lu.assertEquals(status, 204)
  lu.assertEquals(sessions.get_session_model(self.sid), before)
  package.preload['chat.providers.routes-empty-test'] = nil
  package.loaded['chat.providers.routes-empty-test'] = nil
end

function TestHTTPRoutes:test_set_provider_unknown_module_rejected()
  -- An unknown provider module is refused up front: writing it into the
  -- session would only fail later, at request time, with a nil jobid.
  local provider_before = sessions.get_session_provider(self.sid)
  local model_before = sessions.get_session_model(self.sid)
  local _, status, body = req(
    'PUT',
    '/session/' .. self.sid .. '/provider',
    '{"provider":"routes-ghost-test"}'
  )
  lu.assertEquals(status, 400)
  lu.assertStrContains(body, 'Unknown provider')
  lu.assertEquals(sessions.get_session_provider(self.sid), provider_before)
  lu.assertEquals(sessions.get_session_model(self.sid), model_before)
end

function TestHTTPRoutes:test_set_provider_in_progress_409()
  -- set_session_provider refuses while streaming; 204 would tell the caller
  -- the switch happened when the session still has the old provider.
  local progress = require('chat.sessions.progress')
  progress.set_session_jobid(self.sid, 99997)
  local provider_before = sessions.get_session_provider(self.sid)
  local _, status, body = req(
    'PUT',
    '/session/' .. self.sid .. '/provider',
    '{"provider":"anthropic"}'
  )
  lu.assertEquals(status, 409)
  lu.assertStrContains(body, 'in progress')
  lu.assertEquals(sessions.get_session_provider(self.sid), provider_before)
  progress.on_progress_exit(99997, 0, 0)
end

-- ─── PUT /session/:id/model ─────────────────────────────

function TestHTTPRoutes:test_set_model()
  local _, status = req(
    'PUT',
    '/session/' .. self.sid .. '/model',
    '{"model":"gpt-4o-mini"}'
  )
  lu.assertEquals(status, 204)
  lu.assertEquals(sessions.get_session_model(self.sid), 'gpt-4o-mini')
end

function TestHTTPRoutes:test_set_model_missing()
  local _, status = req('PUT', '/session/' .. self.sid .. '/model', '{}')
  lu.assertEquals(status, 400)
end

function TestHTTPRoutes:test_set_model_in_progress_409()
  -- set_session_model refuses while streaming; 204 would tell the caller the
  -- model changed when the session still has the old one.
  local progress = require('chat.sessions.progress')
  progress.set_session_jobid(self.sid, 99996)
  local model_before = sessions.get_session_model(self.sid)
  local _, status, body = req(
    'PUT',
    '/session/' .. self.sid .. '/model',
    '{"model":"gpt-4o-mini"}'
  )
  lu.assertEquals(status, 409)
  lu.assertStrContains(body, 'in progress')
  lu.assertEquals(sessions.get_session_model(self.sid), model_before)
  progress.on_progress_exit(99996, 0, 0)
end

-- ─── PUT /session/:id/reasoning ─────────────────────────

function TestHTTPRoutes:test_set_reasoning()
  local _, status = req(
    'PUT',
    '/session/' .. self.sid .. '/reasoning',
    '{"reasoning_effort":"medium"}'
  )
  lu.assertEquals(status, 204)
  lu.assertEquals(sessions.get_session_reasoning_effort(self.sid), 'medium')
end

function TestHTTPRoutes:test_set_reasoning_effort_alias()
  -- `effort` is accepted as a shorter alias for `reasoning_effort`
  local _, status = req(
    'PUT',
    '/session/' .. self.sid .. '/reasoning',
    '{"effort":"low"}'
  )
  lu.assertEquals(status, 204)
  lu.assertEquals(sessions.get_session_reasoning_effort(self.sid), 'low')
end

function TestHTTPRoutes:test_set_reasoning_normalizes_case_and_space()
  local _, status = req(
    'PUT',
    '/session/' .. self.sid .. '/reasoning',
    '{"reasoning_effort":"  HIGH  "}'
  )
  lu.assertEquals(status, 204)
  lu.assertEquals(sessions.get_session_reasoning_effort(self.sid), 'high')
end

function TestHTTPRoutes:test_set_reasoning_clears_on_null()
  sessions.set_session_reasoning_effort(self.sid, 'high')
  local _, status = req(
    'PUT',
    '/session/' .. self.sid .. '/reasoning',
    '{"reasoning_effort":null}'
  )
  lu.assertEquals(status, 204)
  lu.assertEquals(sessions.get_session_reasoning_effort(self.sid), '')
end

function TestHTTPRoutes:test_set_reasoning_clears_on_empty_string()
  sessions.set_session_reasoning_effort(self.sid, 'high')
  local _, status = req(
    'PUT',
    '/session/' .. self.sid .. '/reasoning',
    '{"reasoning_effort":""}'
  )
  lu.assertEquals(status, 204)
  lu.assertEquals(sessions.get_session_reasoning_effort(self.sid), '')
end

function TestHTTPRoutes:test_set_reasoning_clears_on_off()
  sessions.set_session_reasoning_effort(self.sid, 'high')
  local _, status = req(
    'PUT',
    '/session/' .. self.sid .. '/reasoning',
    '{"reasoning_effort":"off"}'
  )
  lu.assertEquals(status, 204)
  lu.assertEquals(sessions.get_session_reasoning_effort(self.sid), '')
end

function TestHTTPRoutes:test_set_reasoning_unknown_level_rejected()
  -- A level no provider understands is refused up front: storing it would
  -- leave the session looking configured while every request ignored it.
  local before = sessions.get_session_reasoning_effort(self.sid)
  local _, status, body = req(
    'PUT',
    '/session/' .. self.sid .. '/reasoning',
    '{"reasoning_effort":"xhigh"}'
  )
  lu.assertEquals(status, 400)
  lu.assertStrContains(body, 'Unknown reasoning effort')
  lu.assertEquals(sessions.get_session_reasoning_effort(self.sid), before)
end

function TestHTTPRoutes:test_set_reasoning_invalid_type_rejected()
  local _, status = req(
    'PUT',
    '/session/' .. self.sid .. '/reasoning',
    '{"reasoning_effort":42}'
  )
  lu.assertEquals(status, 400)
end

function TestHTTPRoutes:test_set_reasoning_invalid_json_rejected()
  local _, status = req(
    'PUT',
    '/session/' .. self.sid .. '/reasoning',
    'not-json{'
  )
  lu.assertEquals(status, 400)
end

function TestHTTPRoutes:test_set_reasoning_session_not_found()
  local _, status = req(
    'PUT',
    '/session/routes-missing-session/reasoning',
    '{"reasoning_effort":"high"}'
  )
  lu.assertEquals(status, 404)
end

function TestHTTPRoutes:test_set_reasoning_in_progress_409()
  -- set_session_reasoning_effort refuses while streaming; 204 would report a
  -- write that never happened.
  local progress = require('chat.sessions.progress')
  local before = sessions.get_session_reasoning_effort(self.sid)
  progress.set_session_jobid(self.sid, 99996)
  local _, status, body = req(
    'PUT',
    '/session/' .. self.sid .. '/reasoning',
    '{"reasoning_effort":"low"}'
  )
  lu.assertEquals(status, 409)
  lu.assertStrContains(body, 'in progress')
  lu.assertEquals(sessions.get_session_reasoning_effort(self.sid), before)
  progress.on_progress_exit(99996, 0, 0)
end

function TestHTTPRoutes:test_session_info_exposes_reasoning_effort()
  -- GET /sessions and GET /sessions/:id report the current level so a client
  -- can render the same pill the TUI does.
  sessions.set_session_reasoning_effort(self.sid, 'high')
  local _, status, body = req('GET', '/sessions/' .. self.sid)
  lu.assertEquals(status, 200)
  lu.assertEquals(vim.json.decode(body).reasoning_effort, 'high')
end

-- ─── PUT /session/:id/cwd ───────────────────────────────

function TestHTTPRoutes:test_set_cwd()
  local target = upload_root
  local _, status = req(
    'PUT',
    '/session/' .. self.sid .. '/cwd',
    vim.json.encode({ cwd = target })
  )
  lu.assertEquals(status, 204)
  lu.assertEquals(sessions.getcwd(self.sid), vim.fs.normalize(target))
end

function TestHTTPRoutes:test_set_cwd_missing()
  local _, status = req('PUT', '/session/' .. self.sid .. '/cwd', '{}')
  lu.assertEquals(status, 400)
end

-- ─── upload-dir ─────────────────────────────────────────

function TestHTTPRoutes:test_get_upload_dir_default()
  local _, status, body = req('GET', '/session/' .. self.sid .. '/upload-dir')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  -- documented behavior: null when not set (uploads use cwd)
  lu.assertNil(data.upload_dir)
end

function TestHTTPRoutes:test_set_upload_dir_ok()
  local dir = upload_root .. '/sub'
  vim.fn.mkdir(dir, 'p')
  sessions.change_cwd(self.sid, upload_root)
  local _, status = req(
    'PUT',
    '/session/' .. self.sid .. '/upload-dir',
    vim.json.encode({ upload_dir = dir })
  )
  lu.assertEquals(status, 204)
  lu.assertEquals(sessions.get_upload_dir(self.sid), vim.fs.normalize(dir))
end

function TestHTTPRoutes:test_set_upload_dir_reset_null()
  local _, status = req(
    'PUT',
    '/session/' .. self.sid .. '/upload-dir',
    '{"upload_dir":null}'
  )
  lu.assertEquals(status, 204)
end

function TestHTTPRoutes:test_set_upload_dir_wrong_type()
  local _, status = req(
    'PUT',
    '/session/' .. self.sid .. '/upload-dir',
    '{"upload_dir":42}'
  )
  lu.assertEquals(status, 400)
end

function TestHTTPRoutes:test_set_upload_dir_relative_rejected()
  local _, status, body = req(
    'PUT',
    '/session/' .. self.sid .. '/upload-dir',
    '{"upload_dir":"relative/path"}'
  )
  lu.assertEquals(status, 400)
  lu.assertStrContains(body, 'absolute')
end

function TestHTTPRoutes:test_set_upload_dir_outside_allowed()
  local outside = vim.fn.tempname() .. '_outside'
  vim.fn.mkdir(outside, 'p')
  local _, status, body = req(
    'PUT',
    '/session/' .. self.sid .. '/upload-dir',
    vim.json.encode({ upload_dir = outside })
  )
  lu.assertEquals(status, 400)
  lu.assertStrContains(body, 'allowed_path')
  vim.fn.delete(outside, 'rf')
end

function TestHTTPRoutes:test_set_upload_dir_outside_session_cwd()
  -- Inside the configured tree (the repo cwd) but outside the directory the
  -- session may use. The session's own list is the authority now, so the
  -- refusal comes from the allowed_path check rather than the later cwd check.
  local other = vim.fn.getcwd() .. '/.tmp_other_dir_' .. os.time()
  vim.fn.mkdir(other, 'p')
  sessions.change_cwd(self.sid, upload_root)
  local _, status, body = req(
    'PUT',
    '/session/' .. self.sid .. '/upload-dir',
    vim.json.encode({ upload_dir = other })
  )
  lu.assertEquals(status, 400)
  lu.assertStrContains(body, 'allowed_path')
  vim.fn.delete(other, 'rf')
end

function TestHTTPRoutes:test_set_upload_dir_not_a_directory()
  local fake = upload_root .. '/missing-dir'
  sessions.change_cwd(self.sid, upload_root)
  local _, status, body = req(
    'PUT',
    '/session/' .. self.sid .. '/upload-dir',
    vim.json.encode({ upload_dir = fake })
  )
  lu.assertEquals(status, 400)
  lu.assertStrContains(body, 'does not exist')
end

-- ─── pin / title ────────────────────────────────────────

function TestHTTPRoutes:test_set_pin()
  local _, status = req('PUT', '/session/' .. self.sid .. '/pin', '{"pin":true}')
  lu.assertEquals(status, 204)
  lu.assertTrue(sessions.get_session_pin(self.sid))
end

function TestHTTPRoutes:test_set_pin_invalid()
  local _, status = req('PUT', '/session/' .. self.sid .. '/pin', '{"pin":"yes"}')
  lu.assertEquals(status, 400)
end

function TestHTTPRoutes:test_set_title()
  local _, status = req(
    'PUT',
    '/session/' .. self.sid .. '/title',
    '{"title":"Chat about tests"}'
  )
  lu.assertEquals(status, 204)
  lu.assertEquals(sessions.get_session_title(self.sid), 'Chat about tests')
end

function TestHTTPRoutes:test_set_title_invalid()
  local _, status = req('PUT', '/session/' .. self.sid .. '/title', '{"title":1}')
  lu.assertEquals(status, 400)
end

function TestHTTPRoutes:test_set_title_reports_failure_to_client()
  -- The /title skill is silent over HTTP and appends no receipt, so the status
  -- code is the client's only signal. A write that did not happen must not be
  -- answered with 204.
  local orig = sessions.set_session_title
  sessions.set_session_title = function()
    return false
  end
  local _, status, body = req(
    'PUT',
    '/session/' .. self.sid .. '/title',
    '{"title":"Never applied"}'
  )
  sessions.set_session_title = orig
  lu.assertEquals(status, 409)
  lu.assertStrContains(body, 'not changed')
end

-- ─── POST /session/:id/retry ────────────────────────────

function TestHTTPRoutes:test_retry_success()
  package.loaded['chat.protocol'] = {
    request = function()
      return 77
    end,
  }
  sessions.append_message(self.sid, {
    role = 'user',
    content = 'retry me',
    created = os.time(),
  })
  local _, status = req('POST', '/session/' .. self.sid .. '/retry', '')
  lu.assertEquals(status, 204)
end

function TestHTTPRoutes:test_retry_empty_messages_400()
  local _, status, body = req('POST', '/session/' .. self.sid .. '/retry', '')
  lu.assertEquals(status, 400)
  lu.assertStrContains(body, 'Retry failed')
end

-- ─── DELETE /session/:id/messages/:index ────────────────

function TestHTTPRoutes:test_delete_message()
  sessions.append_message(self.sid, { role = 'user', content = 'a', created = os.time() })
  sessions.append_message(self.sid, { role = 'assistant', content = 'b', created = os.time() })
  local _, status = req('DELETE', '/session/' .. self.sid .. '/messages/1')
  lu.assertEquals(status, 204)
  lu.assertEquals(#sessions.get_messages(self.sid), 1)
end

function TestHTTPRoutes:test_delete_message_out_of_range()
  local _, status, body = req('DELETE', '/session/' .. self.sid .. '/messages/9')
  lu.assertEquals(status, 400)
  lu.assertStrContains(body, 'out of range')
end

function TestHTTPRoutes:test_delete_message_404()
  local _, status = req('DELETE', '/session/ghost/messages/1')
  lu.assertEquals(status, 404)
end

-- ─── GET /messages ──────────────────────────────────────

function TestHTTPRoutes:test_get_messages()
  sessions.append_message(self.sid, { role = 'user', content = 'm1', created = os.time() })
  sessions.append_message(self.sid, { role = 'assistant', content = 'm2', created = os.time() })
  local _, status, body = req('GET', '/messages?session=' .. self.sid)
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(#data, 2)
end

function TestHTTPRoutes:test_get_messages_preserves_notice()
  sessions.append_message(self.sid, { role = 'user', content = 'm1', created = os.time() })
  sessions.append_message(self.sid, { notice = 'switched provider', created = os.time() })
  local _, status, body = req('GET', '/messages?session=' .. self.sid)
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(#data, 2)
  -- UI-only notice: no role key, notice text preserved
  lu.assertNil(data[2].role)
  lu.assertEquals(data[2].notice, 'switched provider')
end

function TestHTTPRoutes:test_get_messages_since()
  sessions.append_message(self.sid, { role = 'user', content = 'm1', created = os.time() })
  sessions.append_message(self.sid, { role = 'assistant', content = 'm2', created = os.time() })
  local _, status, body = req('GET', '/messages?session=' .. self.sid .. '&since=2')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(#data, 1)
  lu.assertEquals(data[1].content, 'm2')
end

function TestHTTPRoutes:test_get_messages_since_beyond_range()
  sessions.append_message(self.sid, { role = 'user', content = 'm1', created = os.time() })
  local _, status, body = req('GET', '/messages?session=' .. self.sid .. '&since=99')
  lu.assertEquals(status, 200)
  lu.assertEquals(vim.json.decode(body), {})
end

function TestHTTPRoutes:test_get_messages_since_invalid_ignored()
  sessions.append_message(self.sid, { role = 'user', content = 'm1', created = os.time() })
  -- since=0 fails %d+ -> no since param -> all messages
  local _, status, body = req('GET', '/messages?session=' .. self.sid .. '&since=0')
  lu.assertEquals(status, 200)
  lu.assertEquals(#vim.json.decode(body), 1)
end

function TestHTTPRoutes:test_get_messages_404()
  local _, status = req('GET', '/messages?session=ghost')
  lu.assertEquals(status, 404)
end

function TestHTTPRoutes:test_search_messages()
  sessions.append_message(self.sid, { role = 'user', content = 'Hello world', created = os.time() })
  sessions.append_message(self.sid, {
    role = 'assistant',
    content = 'Second message',
    reasoning_content = 'thinking about the world',
    created = os.time(),
  })
  sessions.append_message(self.sid, { role = 'user', content = 'Goodbye', created = os.time() })
  local _, status, body = req('GET', '/session/' .. self.sid .. '/search?q=world')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.count, 2)
  lu.assertEquals(#data.indices, 2)
  lu.assertEquals(data.indices[1], 1)
  lu.assertEquals(data.indices[2], 2)
end

function TestHTTPRoutes:test_search_messages_case_insensitive()
  sessions.append_message(self.sid, { role = 'user', content = 'Hello WORLD', created = os.time() })
  local _, status, body = req('GET', '/session/' .. self.sid .. '/search?q=world')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.count, 1)
  lu.assertEquals(data.indices[1], 1)
end

function TestHTTPRoutes:test_search_messages_chinese()
  sessions.append_message(self.sid, { role = 'user', content = '你好世界', created = os.time() })
  local _, status, body = req('GET', '/session/' .. self.sid .. '/search?q=世界')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.count, 1)
  lu.assertEquals(data.indices[1], 1)
end

function TestHTTPRoutes:test_search_messages_no_match()
  sessions.append_message(self.sid, { role = 'user', content = 'hello', created = os.time() })
  local _, status, body = req('GET', '/session/' .. self.sid .. '/search?q=zzz')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.count, 0)
  lu.assertEquals(#data.indices, 0)
end

function TestHTTPRoutes:test_search_messages_missing_query()
  local _, status = req('GET', '/session/' .. self.sid .. '/search')
  lu.assertEquals(status, 400)
end

function TestHTTPRoutes:test_search_messages_404()
  local _, status = req('GET', '/session/ghost/search?q=hi')
  lu.assertEquals(status, 404)
end

-- ─── POST / push message ────────────────────────────────

function TestHTTPRoutes:test_push_message()
  local push_sid = 'push-target-' .. tostring(math.random(100000))
  local _, status = req('POST', '/', '{"session":"' .. push_sid .. '","content":"hi"}')
  lu.assertEquals(status, 204)
  vim.wait(200, function()
    return false
  end, 20)
end

function TestHTTPRoutes:test_push_message_invalid_json()
  local _, status = req('POST', '/', 'garbage')
  lu.assertEquals(status, 400)
end

function TestHTTPRoutes:test_push_message_missing_fields()
  local _, status = req('POST', '/', '{"session":"x"}')
  lu.assertEquals(status, 400)
end

-- ─── GET /session?id= (preview) ─────────────────────────

function TestHTTPRoutes:test_session_preview()
  sessions.append_message(self.sid, { role = 'user', content = 'preview me', created = os.time() })
  local _, status, body = req('GET', '/session?id=' .. self.sid, '', {})
  lu.assertEquals(status, 200)
  lu.assertStrContains(body, '<!DOCTYPE html>')
  lu.assertStrContains(body, 'preview me')
end

function TestHTTPRoutes:test_session_preview_no_id_400()
  local _, status = req('GET', '/session?', '', {})
  lu.assertEquals(status, 400)
end

function TestHTTPRoutes:test_session_preview_unknown_404()
  local _, status = req('GET', '/session?id=ghost-session', '', {})
  lu.assertEquals(status, 404)
end

function TestHTTPRoutes:test_session_preview_pages_the_newest_messages()
  -- The page renders only the newest `limit` messages and offers a control
  -- for the rest instead of formatting the whole history.
  for i = 1, 6 do
    sessions.append_message(self.sid, {
      role = 'user',
      content = 'preview-page-' .. i .. '-end',
      created = os.time(),
    })
  end
  local _, status, body = req('GET', '/session?id=' .. self.sid .. '&limit=2', '', {})
  lu.assertEquals(status, 200)
  lu.assertStrContains(body, 'preview-page-6-end')
  lu.assertStrContains(body, 'preview-page-5-end')
  lu.assertNotStrContains(body, 'preview-page-4-end')
  lu.assertStrContains(body, '4 earlier messages hidden')
end

function TestHTTPRoutes:test_session_preview_limit_zero_renders_everything()
  for i = 1, 6 do
    sessions.append_message(self.sid, {
      role = 'user',
      content = 'preview-all-' .. i .. '-end',
      created = os.time(),
    })
  end
  local _, status, body = req('GET', '/session?id=' .. self.sid .. '&limit=0', '', {})
  lu.assertEquals(status, 200)
  for i = 1, 6 do
    lu.assertStrContains(body, 'preview-all-' .. i .. '-end')
  end
  lu.assertNotStrContains(body, 'earlier messages hidden')
end

function TestHTTPRoutes:test_session_preview_before_returns_a_fragment()
  for i = 1, 6 do
    sessions.append_message(self.sid, {
      role = 'user',
      content = 'preview-frag-' .. i .. '-end',
      created = os.time(),
    })
  end
  -- `before=5` asks for the page that ends just before message 5
  local client, status, body =
    req('GET', '/session?id=' .. self.sid .. '&before=5&limit=2', '', {})
  lu.assertEquals(status, 200)
  lu.assertStrContains(body, 'preview-frag-4-end')
  lu.assertStrContains(body, 'preview-frag-3-end')
  lu.assertNotStrContains(body, 'preview-frag-5-end')
  lu.assertNotStrContains(body, '<!DOCTYPE html>')
  lu.assertNotStrContains(body, 'session-header')

  -- the response says which index the next request has to pass
  local raw = client.written[1]
  lu.assertStrContains(raw, 'X-Preview-Before: 3')
end

function TestHTTPRoutes:test_session_preview_before_past_the_start_is_empty()
  sessions.append_message(self.sid, { role = 'user', content = 'only-one', created = os.time() })
  local _, status, body =
    req('GET', '/session?id=' .. self.sid .. '&before=1&limit=2', '', {})
  lu.assertEquals(status, 200)
  lu.assertEquals(body, '')
end


-- ─── POST /session/:id/upload ───────────────────────────

function TestHTTPRoutes:test_upload_file_query_path()
  sessions.change_cwd(self.sid, upload_root)
  local _, status, body = req(
    'POST',
    '/session/' .. self.sid .. '/upload?path=sub/hello.txt',
    'file-content'
  )
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.size, #'file-content')
  lu.assertTrue(vim.fn.filereadable(upload_root .. '/sub/hello.txt') == 1)
end

function TestHTTPRoutes:test_upload_file_header_path()
  sessions.change_cwd(self.sid, upload_root)
  local _, status = req(
    'POST',
    '/session/' .. self.sid .. '/upload',
    'data',
    { ['x-filename'] = 'hdr.bin' }
  )
  lu.assertEquals(status, 200)
  lu.assertTrue(vim.fn.filereadable(upload_root .. '/hdr.bin') == 1)
end

function TestHTTPRoutes:test_upload_file_404()
  local _, status = req('POST', '/session/ghost/upload?path=a.txt', 'x')
  lu.assertEquals(status, 404)
end

function TestHTTPRoutes:test_upload_missing_path_400()
  sessions.change_cwd(self.sid, upload_root)
  local _, status, body = req('POST', '/session/' .. self.sid .. '/upload', 'x')
  lu.assertEquals(status, 400)
  lu.assertStrContains(body, 'Missing file path')
end

function TestHTTPRoutes:test_upload_traversal_403()
  sessions.change_cwd(self.sid, upload_root)
  local _, status, body = req(
    'POST',
    '/session/' .. self.sid .. '/upload?path=../evil.txt',
    'x'
  )
  lu.assertEquals(status, 403)
  lu.assertStrContains(body, 'traversal')
end

function TestHTTPRoutes:test_upload_absolute_path_403()
  sessions.change_cwd(self.sid, upload_root)
  local _, status, body = req(
    'POST',
    '/session/' .. self.sid .. '/upload?path=' .. vim.fn.tempname() .. '/evil.txt',
    'x'
  )
  lu.assertEquals(status, 403)
  lu.assertStrContains(body, 'Absolute')
end

-- ─── GET /session/:id/file ──────────────────────────────

--- Raw response head of the last request, for header assertions.
local function resp_head(client)
  return client.written[1]:match('^(.*)\r\n\r\n')
end

function TestHTTPRoutes:test_get_file_serves_uploaded_bytes()
  sessions.change_cwd(self.sid, upload_root)
  local png = '\137PNG\r\n\26\nbytes'
  local _, up_status = req(
    'POST',
    '/session/' .. self.sid .. '/upload?path=img/a.png',
    png
  )
  lu.assertEquals(up_status, 200)

  local c, status, body = req(
    'GET',
    '/session/' .. self.sid .. '/file?path=img/a.png'
  )
  lu.assertEquals(status, 200)
  lu.assertEquals(body, png)
  local head = resp_head(c)
  lu.assertStrContains(head, 'Content-Type: image/png')
  lu.assertStrContains(head, 'Content-Length: ' .. #png)
  lu.assertStrContains(head, 'ETag: "')
  lu.assertStrContains(head, 'Last-Modified: ')
  lu.assertNotStrContains(head, 'Cache-Control')
end

function TestHTTPRoutes:test_get_file_missing_path_400()
  sessions.change_cwd(self.sid, upload_root)
  local _, status, body = req('GET', '/session/' .. self.sid .. '/file')
  lu.assertEquals(status, 400)
  lu.assertStrContains(body, 'Missing file path')
end

function TestHTTPRoutes:test_get_file_unknown_session_404()
  local _, status = req('GET', '/session/ghost/file?path=a.png')
  lu.assertEquals(status, 404)
end

function TestHTTPRoutes:test_get_file_missing_file_404()
  sessions.change_cwd(self.sid, upload_root)
  local _, status, body = req(
    'GET',
    '/session/' .. self.sid .. '/file?path=img/nope.png'
  )
  lu.assertEquals(status, 404)
  lu.assertStrContains(body, 'File not found')
end

function TestHTTPRoutes:test_get_file_traversal_403()
  sessions.change_cwd(self.sid, upload_root)
  local _, status, body = req(
    'GET',
    '/session/' .. self.sid .. '/file?path=../evil.png'
  )
  lu.assertEquals(status, 403)
  lu.assertStrContains(body, 'traversal')
end

function TestHTTPRoutes:test_get_file_absolute_path_403()
  sessions.change_cwd(self.sid, upload_root)
  local _, status, body = req(
    'GET',
    '/session/' .. self.sid .. '/file?path=' .. vim.fn.tempname() .. '/evil.png'
  )
  lu.assertEquals(status, 403)
  lu.assertStrContains(body, 'Absolute')
end

function TestHTTPRoutes:test_get_file_git_path_403()
  sessions.change_cwd(self.sid, upload_root)
  vim.fn.mkdir(upload_root .. '/.git', 'p')
  local fd = io.open(upload_root .. '/.git/config', 'wb')
  fd:write('secret')
  fd:close()
  local _, status = req(
    'GET',
    '/session/' .. self.sid .. '/file?path=.git/config'
  )
  lu.assertEquals(status, 403)
end

function TestHTTPRoutes:test_get_file_over_max_bytes_413()
  sessions.change_cwd(self.sid, upload_root)
  local saved = config.config.image.max_bytes
  config.config.image.max_bytes = 4
  local _, up_status = req(
    'POST',
    '/session/' .. self.sid .. '/upload?path=img/big.png',
    '0123456789'
  )
  lu.assertEquals(up_status, 200)
  local _, status, body = req(
    'GET',
    '/session/' .. self.sid .. '/file?path=img/big.png'
  )
  config.config.image.max_bytes = saved
  lu.assertEquals(status, 413)
  lu.assertStrContains(body, 'too large')
end

function TestHTTPRoutes:test_get_file_requires_auth()
  local c = make_client()
  routes.handle_request(c, 'GET', '/session/' .. self.sid .. '/file?path=a.png', {}, '', 0)
  local status = tonumber(c.written[1]:match('^HTTP/1%.1 (%d+)'))
  lu.assertEquals(status, 401)
end

function TestHTTPRoutes:test_get_file_etag_changes_when_replaced()
  sessions.change_cwd(self.sid, upload_root)
  req('POST', '/session/' .. self.sid .. '/upload?path=img/c.png', 'one')
  local c1 = req('GET', '/session/' .. self.sid .. '/file?path=img/c.png')
  local etag1 = resp_head(c1):match('ETag: ([^\r\n]+)')

  req('POST', '/session/' .. self.sid .. '/upload?path=img/c.png', 'two-two')
  local c2 = req('GET', '/session/' .. self.sid .. '/file?path=img/c.png')
  local etag2 = resp_head(c2):match('ETag: ([^\r\n]+)')

  lu.assertNotNil(etag1)
  lu.assertNotNil(etag2)
  lu.assertNotEquals(etag1, etag2)
end

-- ─── bridge routes ──────────────────────────────────────

function TestHTTPRoutes:test_bridge_unknown_platform_400()
  local _, status, body = req('PUT', '/session/' .. self.sid .. '/bridge/nosuch')
  lu.assertEquals(status, 400)
  lu.assertStrContains(body, 'Unknown integration')
end

function TestHTTPRoutes:test_get_bridges_empty()
  local _, status, body = req('GET', '/session/' .. self.sid .. '/bridge')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.bridges, {})
end

function TestHTTPRoutes:test_unbridge_unknown_platform_400()
  local _, status = req('DELETE', '/session/' .. self.sid .. '/bridge/nosuch')
  lu.assertEquals(status, 400)
end

function TestHTTPRoutes:test_unbridge_specific_not_bound_404()
  local _, status = req('DELETE', '/session/' .. self.sid .. '/bridge/nosuch2')
  lu.assertEquals(status, 400)
end

function TestHTTPRoutes:test_unbridge_all_204()
  local _, status = req('DELETE', '/session/' .. self.sid .. '/bridge')
  lu.assertEquals(status, 204)
end

function TestHTTPRoutes:test_get_bridges_404()
  local _, status = req('GET', '/session/ghost/bridge')
  lu.assertEquals(status, 404)
end

-- ─── weixin routes ──────────────────────────────────────

function TestHTTPRoutes:test_weixin_login_status_starts_flow()
  -- No credentials + no state -> starts login flow via job mock, returns init
  local _, status, body = req('GET', '/weixin/login/status')
  lu.assertEquals(status, 200)
  lu.assertStrContains(body, 'status')
end

function TestHTTPRoutes:test_weixin_logout()
  local _, status, body = req('DELETE', '/weixin/credentials')
  lu.assertEquals(status, 200)
  lu.assertStrContains(body, 'logged_out')
end

-- ─── lark routes ────────────────────────────────────────

function TestHTTPRoutes:test_lark_login_status_without_app_credentials()
  -- No integrations.lark in the test config -> the authorize URL cannot be
  -- built. The client learns that instead of polling a URL that never came.
  local _, status, body = req('GET', '/lark/login/status')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.status, 'config_error')
  lu.assertStrContains(data.error, 'app_id')
end

function TestHTTPRoutes:test_lark_login_status_starts_flow()
  config.config.integrations = config.config.integrations or {}
  config.config.integrations.lark = {
    app_id = 'cli_routes_app',
    app_secret = 'secret_routes',
  }

  local _, status, body = req('GET', '/lark/login/status')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.status, 'wait')
  lu.assertStrContains(data.authorize_url, 'client_id=cli_routes_app')
  -- A second poll reuses the issued URL instead of minting a new flow.
  local _, status2, body2 = req('GET', '/lark/login/status')
  lu.assertEquals(status2, 200)
  lu.assertEquals(vim.json.decode(body2).authorize_url, data.authorize_url)

  require('chat.integrations.lark.login').clear()
  config.config.integrations.lark = nil
end

function TestHTTPRoutes:test_lark_login_status_connected()
  local user_auth = require('chat.integrations.lark.user_auth')
  user_auth._set_tokens({ access_token = 'u-1', refresh_token = 'r-1' })

  local _, status, body = req('GET', '/lark/login/status')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.status, 'connected')
  lu.assertTrue(data.has_access_token)

  user_auth.reset()
end

function TestHTTPRoutes:test_lark_login_code_missing_code_400()
  local _, status, body = req('POST', '/lark/login/code', '{}')
  lu.assertEquals(status, 400)
  lu.assertStrContains(body, 'Missing or invalid code')
end

function TestHTTPRoutes:test_lark_login_code_invalid_json_400()
  local _, status, body = req('POST', '/lark/login/code', 'not json')
  lu.assertEquals(status, 400)
  lu.assertStrContains(body, 'Invalid JSON body')
end

function TestHTTPRoutes:test_lark_login_code_starts_exchange()
  local job = require('job')
  local curl = require('chat.curl')
  local Login = require('chat.integrations.lark.login')
  local user_auth = require('chat.integrations.lark.user_auth')

  config.config.integrations = config.config.integrations or {}
  config.config.integrations.lark = {
    app_id = 'cli_routes_app',
    app_secret = 'secret_routes',
  }
  local orig_available = curl.is_available
  curl.is_available = function()
    return true
  end
  job.reset()
  job.intercept()

  -- Start the flow so a redirect_uri is attached, then submit the code.
  req('GET', '/lark/login/status')
  local _, status, body = req('POST', '/lark/login/code', '{"code":"code-1"}')

  -- 202: the token request is in flight, the outcome is read from the status
  -- poll instead of this response.
  lu.assertEquals(status, 202)
  lu.assertEquals(vim.json.decode(body).status, 'exchanging')
  lu.assertEquals(Login.get_state().status, 'exchanging')

  curl.is_available = orig_available
  job.reset()
  Login.clear()
  user_auth.reset()
  config.config.integrations.lark = nil
end

function TestHTTPRoutes:test_lark_logout()
  local user_auth = require('chat.integrations.lark.user_auth')
  user_auth._set_tokens({ access_token = 'u-1', refresh_token = 'r-1' })

  local _, status, body = req('DELETE', '/lark/credentials')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.status, 'logged_out')
  lu.assertTrue(data.had_credentials)
  lu.assertFalse(user_auth.status().authorized)

  -- Nothing left to log out from: reported, not claimed as success.
  local _, status2, body2 = req('DELETE', '/lark/credentials')
  lu.assertEquals(status2, 200)
  lu.assertFalse(vim.json.decode(body2).had_credentials)
end

-- ─── /logs routes ───────────────────────────────────────

--- Stub package.loaded['logger.base'] (mock of logger.nvim) with given lines
--- Returns the lines table (mutated in place by clear, like the real module)
local function stub_logger_base(lines)
  package.loaded['logger.base'] = {
    view_all = function()
      return table.concat(lines, '\n')
    end,
    clear = function()
      for i = #lines, 1, -1 do
        lines[i] = nil
      end
    end,
  }
  return lines
end

function TestHTTPRoutes:test_get_logs_returns_all_lines()
  stub_logger_base({
    '[ 10:00:00:001 ] [ Info  ] [    chat.nvim ] http server started',
    '[ 10:00:01:002 ] [ Warn  ] [    chat.nvim ] retrying request',
    '[ 10:00:02:003 ] [ Error ] [    chat.nvim ] request failed',
    '[ 10:00:03:004 ] [ Debug ] [    chat.nvim ] detail trace',
  })
  local _, status, body = req('GET', '/logs')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.count, 4)
  lu.assertEquals(#data.logs, 4)
  lu.assertStrContains(data.logs[1], 'http server started')
end

function TestHTTPRoutes:test_get_logs_level_error()
  stub_logger_base({
    '[ 10:00:00:001 ] [ Info  ] [    chat.nvim ] info line',
    '[ 10:00:01:002 ] [ Warn  ] [    chat.nvim ] warn line',
    '[ 10:00:02:003 ] [ Error ] [    chat.nvim ] error line',
    '[ 10:00:03:004 ] [ Debug ] [    chat.nvim ] debug line',
  })
  local _, status, body = req('GET', '/logs?level=error')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.count, 1)
  lu.assertStrContains(data.logs[1], 'error line')
end

function TestHTTPRoutes:test_get_logs_level_warn()
  stub_logger_base({
    '[ 10:00:00:001 ] [ Info  ] [    chat.nvim ] info line',
    '[ 10:00:01:002 ] [ Warn  ] [    chat.nvim ] warn line',
    '[ 10:00:02:003 ] [ Error ] [    chat.nvim ] error line',
    '[ 10:00:03:004 ] [ Debug ] [    chat.nvim ] debug line',
  })
  local _, status, body = req('GET', '/logs?level=warn')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.count, 2) -- warn + error
end

function TestHTTPRoutes:test_get_logs_level_info_excludes_debug()
  stub_logger_base({
    '[ 10:00:00:001 ] [ Info  ] [    chat.nvim ] info line',
    '[ 10:00:01:002 ] [ Warn  ] [    chat.nvim ] warn line',
    '[ 10:00:02:003 ] [ Error ] [    chat.nvim ] error line',
    '[ 10:00:03:004 ] [ Debug ] [    chat.nvim ] debug line',
  })
  local _, status, body = req('GET', '/logs?level=info')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.count, 3) -- info + warn + error
end

function TestHTTPRoutes:test_get_logs_level_debug_returns_everything()
  stub_logger_base({
    '[ 10:00:00:001 ] [ Info  ] [    chat.nvim ] info line',
    '[ 10:00:01:002 ] [ Warn  ] [    chat.nvim ] warn line',
    '[ 10:00:02:003 ] [ Error ] [    chat.nvim ] error line',
    '[ 10:00:03:004 ] [ Debug ] [    chat.nvim ] debug line',
  })
  local _, status, body = req('GET', '/logs?level=debug')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.count, 4)
end

function TestHTTPRoutes:test_get_logs_invalid_level_400()
  stub_logger_base({})
  local _, status, body = req('GET', '/logs?level=bogus')
  lu.assertEquals(status, 400)
  lu.assertStrContains(body, 'Invalid level')
end

function TestHTTPRoutes:test_get_logs_name_filter()
  stub_logger_base({
    '[ 10:00:00:001 ] [ Info  ] [    chat.nvim ] chat line',
    '[ 10:00:01:002 ] [ Info  ] [ other.plugin ] foreign line',
  })
  local _, status, body = req('GET', '/logs?name=chat.nvim')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.count, 1)
  lu.assertStrContains(data.logs[1], 'chat line')
end

function TestHTTPRoutes:test_get_logs_tail()
  stub_logger_base({
    '[ 10:00:00:001 ] [ Info  ] [    chat.nvim ] line 1',
    '[ 10:00:01:002 ] [ Info  ] [    chat.nvim ] line 2',
    '[ 10:00:02:003 ] [ Info  ] [    chat.nvim ] line 3',
  })
  local _, status, body = req('GET', '/logs?tail=2')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.count, 2)
  lu.assertStrContains(data.logs[1], 'line 2')
  lu.assertStrContains(data.logs[2], 'line 3')
end

function TestHTTPRoutes:test_get_logs_combined_filters()
  stub_logger_base({
    '[ 10:00:00:001 ] [ Info  ] [    chat.nvim ] info 1',
    '[ 10:00:01:002 ] [ Warn  ] [    chat.nvim ] warn 1',
    '[ 10:00:02:003 ] [ Error ] [    chat.nvim ] error 1',
    '[ 10:00:03:004 ] [ Warn  ] [ other.plugin ] foreign warn',
  })
  -- level=warn + name=chat.nvim -> warn 1 + error 1
  local _, status, body = req('GET', '/logs?level=warn&name=chat.nvim')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.count, 2)
end

function TestHTTPRoutes:test_get_logs_empty_without_logger()
  package.loaded['logger.base'] = nil
  local _, status, body = req('GET', '/logs')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.count, 0)
  lu.assertEquals(data.logs, {})
end

function TestHTTPRoutes:test_delete_logs_clears_runtime_log()
  local lines = stub_logger_base({
    '[ 10:00:00:001 ] [ Info  ] [    chat.nvim ] line 1',
  })
  local _, status = req('DELETE', '/logs')
  lu.assertEquals(status, 204)
  lu.assertEquals(#lines, 0)

  local _, status2, body2 = req('GET', '/logs')
  lu.assertEquals(status2, 200)
  local data = vim.json.decode(body2)
  lu.assertEquals(data.count, 0)
end

function TestHTTPRoutes:test_get_logs_reports_total_and_next()
  stub_logger_base({
    '[ 10:00:00:001 ] [ Info  ] [    chat.nvim ] line 1',
    '[ 10:00:01:002 ] [ Info  ] [    chat.nvim ] line 2',
    '[ 10:00:02:003 ] [ Info  ] [    chat.nvim ] line 3',
  })
  local _, status, body = req('GET', '/logs')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.total, 3)
  -- Cursor always sits at the raw buffer end, filtered or not.
  lu.assertEquals(data.next, 3)
  lu.assertNil(data.reset)
end

function TestHTTPRoutes:test_get_logs_total_ignores_filters()
  stub_logger_base({
    '[ 10:00:00:001 ] [ Info  ] [    chat.nvim ] info 1',
    '[ 10:00:01:002 ] [ Error ] [    chat.nvim ] error 1',
    '[ 10:00:02:003 ] [ Debug ] [ other.plugin ] foreign debug',
  })
  local _, status, body = req('GET', '/logs?level=error&tail=1')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.count, 1)
  lu.assertEquals(data.total, 3)
  lu.assertEquals(data.next, 3)
end

function TestHTTPRoutes:test_get_logs_after_returns_only_newer_lines()
  stub_logger_base({
    '[ 10:00:00:001 ] [ Info  ] [    chat.nvim ] line 1',
    '[ 10:00:01:002 ] [ Info  ] [    chat.nvim ] line 2',
    '[ 10:00:02:003 ] [ Info  ] [    chat.nvim ] line 3',
  })
  local _, status, body = req('GET', '/logs?after=2')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.count, 1)
  lu.assertStrContains(data.logs[1], 'line 3')
  lu.assertEquals(data.total, 3)
  lu.assertEquals(data.next, 3)
  lu.assertNil(data.reset)
end

function TestHTTPRoutes:test_get_logs_after_zero_returns_every_line()
  stub_logger_base({
    '[ 10:00:00:001 ] [ Info  ] [    chat.nvim ] line 1',
    '[ 10:00:01:002 ] [ Info  ] [    chat.nvim ] line 2',
  })
  local _, status, body = req('GET', '/logs?after=0')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.count, 2)
  lu.assertEquals(data.next, 2)
  lu.assertNil(data.reset)
end

function TestHTTPRoutes:test_get_logs_after_at_end_returns_nothing()
  stub_logger_base({
    '[ 10:00:00:001 ] [ Info  ] [    chat.nvim ] line 1',
    '[ 10:00:01:002 ] [ Info  ] [    chat.nvim ] line 2',
    '[ 10:00:02:003 ] [ Info  ] [    chat.nvim ] line 3',
  })
  local _, status, body = req('GET', '/logs?after=3')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.count, 0)
  lu.assertEquals(data.logs, {})
  lu.assertEquals(data.total, 3)
  lu.assertEquals(data.next, 3)
  -- Cursor is still valid: the buffer was not cleared.
  lu.assertNil(data.reset)
end

function TestHTTPRoutes:test_get_logs_after_past_end_starts_over_with_reset()
  stub_logger_base({
    '[ 10:00:00:001 ] [ Info  ] [    chat.nvim ] line 1',
    '[ 10:00:01:002 ] [ Info  ] [    chat.nvim ] line 2',
    '[ 10:00:02:003 ] [ Info  ] [    chat.nvim ] line 3',
  })
  -- Buffer holds fewer lines than the cursor: cleared or truncated under it.
  local _, status, body = req('GET', '/logs?after=99')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.count, 3)
  lu.assertTrue(data.reset)
  lu.assertEquals(data.total, 3)
  lu.assertEquals(data.next, 3)
end

function TestHTTPRoutes:test_get_logs_after_reset_after_clear()
  local lines = stub_logger_base({
    '[ 10:00:00:001 ] [ Info  ] [    chat.nvim ] line 1',
    '[ 10:00:01:002 ] [ Info  ] [    chat.nvim ] line 2',
  })
  local _, _, body = req('GET', '/logs')
  local cursor = vim.json.decode(body).next
  lu.assertEquals(cursor, 2)

  req('DELETE', '/logs')
  lines[1] = '[ 10:00:05:005 ] [ Warn  ] [    chat.nvim ] fresh line'

  local _, status, body2 = req('GET', '/logs?after=' .. cursor)
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body2)
  lu.assertTrue(data.reset)
  lu.assertEquals(data.count, 1)
  lu.assertStrContains(data.logs[1], 'fresh line')
  lu.assertEquals(data.next, 1)
end

function TestHTTPRoutes:test_get_logs_after_with_level_filter()
  stub_logger_base({
    '[ 10:00:00:001 ] [ Info  ] [    chat.nvim ] info 1',
    '[ 10:00:01:002 ] [ Error ] [    chat.nvim ] error 1',
    '[ 10:00:02:003 ] [ Info  ] [    chat.nvim ] info 2',
    '[ 10:00:03:004 ] [ Error ] [    chat.nvim ] error 2',
  })
  -- Window is lines 3..4; the severity filter drops info 2 inside it.
  local _, status, body = req('GET', '/logs?after=2&level=error')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.count, 1)
  lu.assertStrContains(data.logs[1], 'error 2')
  -- Cursor still advances past the raw lines the filter dropped.
  lu.assertEquals(data.total, 4)
  lu.assertEquals(data.next, 4)
end

function TestHTTPRoutes:test_get_logs_after_with_name_filter()
  stub_logger_base({
    '[ 10:00:00:001 ] [ Info  ] [    chat.nvim ] line 1',
    '[ 10:00:01:002 ] [ Info  ] [ other.plugin ] foreign line',
    '[ 10:00:02:003 ] [ Info  ] [    chat.nvim ] line 3',
  })
  local _, status, body = req('GET', '/logs?after=1&name=chat.nvim')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.count, 1)
  lu.assertStrContains(data.logs[1], 'line 3')
  lu.assertEquals(data.next, 3)
end

function TestHTTPRoutes:test_get_logs_after_with_tail()
  stub_logger_base({
    '[ 10:00:00:001 ] [ Info  ] [    chat.nvim ] line 1',
    '[ 10:00:01:002 ] [ Info  ] [    chat.nvim ] line 2',
    '[ 10:00:02:003 ] [ Info  ] [    chat.nvim ] line 3',
    '[ 10:00:03:004 ] [ Info  ] [    chat.nvim ] line 4',
  })
  -- Window is lines 3..4, tail=1 keeps only line 4.
  local _, status, body = req('GET', '/logs?after=2&tail=1')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.count, 1)
  lu.assertStrContains(data.logs[1], 'line 4')
  lu.assertEquals(data.next, 4)
end

--- Fill the runtime log with N synthetic Info lines, message carries the
--- 1-based raw line number so paging assertions can name the line they expect.
local function stub_numbered_log(n)
  local lines = {}
  for i = 1, n do
    lines[i] = string.format('[ 10:00:00:001 ] [ Info  ] [    chat.nvim ] line %d', i)
  end
  return stub_logger_base(lines)
end

function TestHTTPRoutes:test_get_logs_tail_reports_total_and_prev()
  stub_numbered_log(250)
  local _, status, body = req('GET', '/logs?tail=100')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  -- The whole server buffer is counted, the answer is only the last page.
  lu.assertEquals(data.total, 250)
  lu.assertEquals(data.count, 100)
  lu.assertStrContains(data.logs[1], 'line 151')
  lu.assertStrContains(data.logs[100], 'line 250')
  -- Anchor for the next older page: raw line 151.
  lu.assertEquals(data.prev, 151)
end

function TestHTTPRoutes:test_get_logs_backward_paging_walks_to_the_top()
  stub_numbered_log(250)

  -- Page 1: the newest 100 lines.
  local _, _, body1 = req('GET', '/logs?tail=100')
  local page1 = vim.json.decode(body1)
  lu.assertEquals(page1.prev, 151)

  -- Page 2: the 100 lines before that anchor.
  local _, status2, body2 = req('GET', '/logs?before=' .. page1.prev .. '&tail=100')
  lu.assertEquals(status2, 200)
  local page2 = vim.json.decode(body2)
  lu.assertEquals(page2.count, 100)
  lu.assertStrContains(page2.logs[1], 'line 51')
  lu.assertStrContains(page2.logs[100], 'line 150')
  lu.assertEquals(page2.prev, 51)
  -- total keeps answering for the whole buffer, not for the window.
  lu.assertEquals(page2.total, 250)

  -- Page 3: only 50 lines are left, and prev = 0 announces the top.
  local _, status3, body3 = req('GET', '/logs?before=' .. page2.prev .. '&tail=100')
  lu.assertEquals(status3, 200)
  local page3 = vim.json.decode(body3)
  lu.assertEquals(page3.count, 50)
  lu.assertStrContains(page3.logs[1], 'line 1')
  lu.assertStrContains(page3.logs[50], 'line 50')
  lu.assertEquals(page3.prev, 0)
end

function TestHTTPRoutes:test_get_logs_prev_zero_when_page_reaches_line_one()
  stub_numbered_log(4)
  local _, status, body = req('GET', '/logs?tail=100')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.count, 4)
  lu.assertEquals(data.total, 4)
  lu.assertEquals(data.prev, 0)
end

function TestHTTPRoutes:test_get_logs_before_without_tail_returns_all_older_lines()
  stub_numbered_log(4)
  local _, status, body = req('GET', '/logs?before=3')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.count, 2)
  lu.assertStrContains(data.logs[1], 'line 1')
  lu.assertStrContains(data.logs[2], 'line 2')
  lu.assertEquals(data.prev, 0)
end

function TestHTTPRoutes:test_get_logs_after_and_before_bound_a_window()
  stub_numbered_log(6)
  local _, status, body = req('GET', '/logs?after=2&before=5')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.count, 2)
  lu.assertStrContains(data.logs[1], 'line 3')
  lu.assertStrContains(data.logs[2], 'line 4')
  lu.assertEquals(data.prev, 3)
  lu.assertEquals(data.total, 6)
end

function TestHTTPRoutes:test_get_logs_before_past_end_starts_over_with_reset()
  stub_numbered_log(3)
  -- Anchor above the buffer top: the log was cleared or truncated under it.
  local _, status, body = req('GET', '/logs?before=99&tail=2')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertTrue(data.reset)
  lu.assertEquals(data.count, 2)
  lu.assertStrContains(data.logs[1], 'line 2')
  lu.assertStrContains(data.logs[2], 'line 3')
  lu.assertEquals(data.prev, 2)
end

function TestHTTPRoutes:test_get_logs_before_with_level_filter()
  stub_logger_base({
    '[ 10:00:00:001 ] [ Info  ] [    chat.nvim ] info 1',
    '[ 10:00:01:002 ] [ Error ] [    chat.nvim ] error 1',
    '[ 10:00:02:003 ] [ Info  ] [    chat.nvim ] info 2',
    '[ 10:00:03:004 ] [ Error ] [    chat.nvim ] error 2',
  })
  -- Window is lines 1..3; the severity filter keeps the Error on line 2, and
  -- the cursor stays a raw line number so paging never skips a kept line.
  local _, status, body = req('GET', '/logs?before=4&level=error')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.count, 1)
  lu.assertStrContains(data.logs[1], 'error 1')
  lu.assertEquals(data.total, 4)
  lu.assertEquals(data.prev, 2)

  -- Nothing kept above line 2: empty answer, but the top is announced.
  local _, status2, body2 = req('GET', '/logs?before=' .. data.prev .. '&level=error')
  lu.assertEquals(status2, 200)
  local data2 = vim.json.decode(body2)
  lu.assertEquals(data2.count, 0)
  lu.assertEquals(data2.logs, {})
  lu.assertEquals(data2.prev, 0)
end

function TestHTTPRoutes:test_get_logs_empty_buffer_prev_zero()
  stub_logger_base({})
  local _, status, body = req('GET', '/logs?tail=100')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.count, 0)
  lu.assertEquals(data.total, 0)
  lu.assertEquals(data.prev, 0)
end

function TestHTTPRoutes:test_get_logs_polling_loop_is_incremental()
  local lines = stub_logger_base({
    '[ 10:00:00:001 ] [ Info  ] [    chat.nvim ] line 1',
  })
  local _, _, body = req('GET', '/logs')
  local cursor = vim.json.decode(body).next
  lu.assertEquals(cursor, 1)

  -- Nothing new yet: empty answer, cursor unchanged.
  local _, _, body2 = req('GET', '/logs?after=' .. cursor)
  local data2 = vim.json.decode(body2)
  lu.assertEquals(data2.count, 0)
  lu.assertEquals(data2.next, 1)

  -- Two new lines arrive: only those two come back.
  lines[2] = '[ 10:00:01:002 ] [ Info  ] [    chat.nvim ] line 2'
  lines[3] = '[ 10:00:02:003 ] [ Info  ] [    chat.nvim ] line 3'
  local _, _, body3 = req('GET', '/logs?after=' .. data2.next)
  local data3 = vim.json.decode(body3)
  lu.assertEquals(data3.count, 2)
  lu.assertStrContains(data3.logs[1], 'line 2')
  lu.assertStrContains(data3.logs[2], 'line 3')
  lu.assertEquals(data3.next, 3)
end

-- ─── /usage-stats routes ────────────────────────────────

--- Seed usage_stats.json directly with a record for one provider/model.
--- Mirrors the record shape written by usage_stats.record().
local function seed_usage_stats(provider, model, record)
  local usage_stats = require('chat.usage_stats')
  local stats = usage_stats.load()
  stats.total[provider] = stats.total[provider] or {}
  stats.total[provider][model] = record
  local now = os.time()
  local hour_key = os.date('%Y-%m-%dT%H', now)
  stats.hourly[hour_key] = stats.hourly[hour_key] or {}
  stats.hourly[hour_key][provider] = stats.hourly[hour_key][provider] or {}
  stats.hourly[hour_key][provider][model] = record
  local day_key = os.date('%Y-%m-%d', now)
  stats.daily[day_key] = stats.daily[day_key] or {}
  stats.daily[day_key][provider] = stats.daily[day_key][provider] or {}
  stats.daily[day_key][provider][model] = record
  usage_stats.save(stats)
end

function TestHTTPRoutes:test_get_usage_stats_total()
  seed_usage_stats('openai', 'gpt-4o', {
    requests = 3,
    total_tokens = 300,
    prompt_tokens = 200,
    completion_tokens = 100,
    cached_tokens = 50,
  })
  local _, status, body = req('GET', '/usage-stats')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.window, 'total')
  lu.assertEquals(data.stats.openai['gpt-4o'].requests, 3)
  lu.assertEquals(data.stats.openai['gpt-4o'].total_tokens, 300)
  lu.assertEquals(data.stats.openai['gpt-4o'].prompt_tokens, 200)
  lu.assertEquals(data.stats.openai['gpt-4o'].completion_tokens, 100)
  lu.assertEquals(data.stats.openai['gpt-4o'].cached_tokens, 50)
end

function TestHTTPRoutes:test_get_usage_stats_empty()
  local _, status, body = req('GET', '/usage-stats')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.window, 'total')
  lu.assertEquals(data.stats, {})
end

function TestHTTPRoutes:test_get_usage_stats_hours_window()
  seed_usage_stats('anthropic', 'claude-sonnet-4', {
    requests = 1,
    total_tokens = 42,
    prompt_tokens = 30,
    completion_tokens = 12,
    cached_tokens = 0,
  })
  -- last 5 hours includes the current hour bucket
  local _, status, body = req('GET', '/usage-stats?hours=5')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.window, 'hours=5')
  lu.assertEquals(data.stats.anthropic['claude-sonnet-4'].requests, 1)
  lu.assertEquals(data.stats.anthropic['claude-sonnet-4'].total_tokens, 42)
end

function TestHTTPRoutes:test_get_usage_stats_days_window()
  seed_usage_stats('deepseek', 'deepseek-chat', {
    requests = 2,
    total_tokens = 20,
    prompt_tokens = 15,
    completion_tokens = 5,
    cached_tokens = 5,
  })
  local _, status, body = req('GET', '/usage-stats?days=7')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.window, 'days=7')
  lu.assertEquals(data.stats.deepseek['deepseek-chat'].requests, 2)
end

function TestHTTPRoutes:test_get_usage_stats_since_window()
  seed_usage_stats('openai', 'gpt-4o', {
    requests = 1,
    total_tokens = 10,
    prompt_tokens = 6,
    completion_tokens = 4,
    cached_tokens = 0,
  })
  -- since = now - 1h, includes the current hour bucket
  local _, status, body = req('GET', '/usage-stats?since=' .. (os.time() - 3600))
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertStrContains(data.window, 'since=')
  lu.assertEquals(data.stats.openai['gpt-4o'].total_tokens, 10)
end

function TestHTTPRoutes:test_get_usage_stats_since_excludes_old_buckets()
  -- Bucket in the far past (year 2020) must not appear in a recent window
  local usage_stats = require('chat.usage_stats')
  local stats = usage_stats.load()
  stats.hourly['2020-01-01T00'] = {
    openai = {
      ['gpt-4o'] = {
        requests = 99,
        total_tokens = 999,
        prompt_tokens = 900,
        completion_tokens = 99,
        cached_tokens = 0,
      },
    },
  }
  usage_stats.save(stats)
  local _, status, body = req('GET', '/usage-stats?hours=1')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertNil(data.stats.openai)
end

function TestHTTPRoutes:test_get_usage_stats_invalid_query_400()
  local _, status, body = req('GET', '/usage-stats?bogus=1')
  lu.assertEquals(status, 400)
  lu.assertStrContains(body, 'Invalid query')
end

function TestHTTPRoutes:test_get_usage_stats_zero_hours()
  -- hours=0 -> since = now -> current bucket still included whole
  seed_usage_stats('openai', 'gpt-4o', {
    requests = 1,
    total_tokens = 10,
    prompt_tokens = 5,
    completion_tokens = 5,
    cached_tokens = 0,
  })
  local _, status, body = req('GET', '/usage-stats?hours=0')
  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals(data.window, 'hours=0')
  lu.assertEquals(data.stats.openai['gpt-4o'].requests, 1)
end

function TestHTTPRoutes:test_delete_usage_stats_resets()
  seed_usage_stats('openai', 'gpt-4o', {
    requests = 5,
    total_tokens = 500,
    prompt_tokens = 400,
    completion_tokens = 100,
    cached_tokens = 0,
  })
  local _, status = req('DELETE', '/usage-stats')
  lu.assertEquals(status, 204)
  local stats = require('chat.usage_stats').load()
  lu.assertEquals(stats.total, {})
  lu.assertEquals(stats.hourly, {})
  lu.assertEquals(stats.daily, {})
end

function TestHTTPRoutes:test_usage_stats_requires_auth()
  local c = make_client()
  routes.handle_request(c, 'GET', '/usage-stats', {}, '', 0)
  lu.assertTrue(#c.written > 0)
  lu.assertStrContains(c.written[1], '401')
end

-- ─── Trash ──────────────────────────────────────────────

--- Create a session, persist it, then soft-delete it into the trash.
--- @param id string Session id
--- @return string id
local function make_trashed_session(id)
  sessions.new_with_id(id)
  sessions.append_message(id, {
    role = 'user',
    content = 'hello from ' .. id,
    created = os.time(),
  })
  sessions.write_cache(id)
  sessions.delete(id)
  return id
end

function TestHTTPRoutes:test_list_trash_empty()
  local _, status, body = req('GET', '/trash')
  lu.assertEquals(status, 200)
  lu.assertEquals({}, vim.json.decode(body))
end

function TestHTTPRoutes:test_list_trash_after_delete()
  local id = make_trashed_session('2020-01-01-00-00-21')

  local _, status, body = req('GET', '/trash')
  lu.assertEquals(status, 200)
  local entries = vim.json.decode(body)
  lu.assertEquals(1, #entries)
  lu.assertEquals(id, entries[1].id)
  lu.assertEquals(id .. '.json', entries[1].file)
  lu.assertEquals(1, entries[1].message_count)
  lu.assertStrContains(entries[1].preview, 'hello from ' .. id)
  lu.assertNotNil(entries[1].deleted_at)
end

function TestHTTPRoutes:test_list_trash_never_exposes_absolute_path()
  -- The trash entry's `path` is an absolute path on the server host. The API
  -- view must not ship it: callers address entries by id or file name.
  local id = make_trashed_session('2020-01-01-00-00-22')

  local _, status, body = req('GET', '/trash')
  lu.assertEquals(status, 200)

  local storage = require('chat.sessions.storage')
  lu.assertNil(body:find(storage.trash_dir, 1, true))

  local entries = vim.json.decode(body)
  lu.assertNil(entries[1].path)
  lu.assertEquals(id .. '.json', entries[1].file)
end

function TestHTTPRoutes:test_restore_trash_by_id()
  local id = make_trashed_session('2020-01-01-00-00-23')

  local _, status, body = req('POST', '/trash/' .. id .. '/restore')
  lu.assertEquals(status, 200)
  lu.assertEquals(id, vim.json.decode(body).id)

  -- Back in the active list, and no longer listed as deleted.
  lu.assertTrue(sessions.exists(id))
  local _, status_sessions = req('GET', '/sessions/' .. id)
  lu.assertEquals(status_sessions, 200)
  local _, status_trash, body_trash = req('GET', '/trash')
  lu.assertEquals(status_trash, 200)
  lu.assertEquals({}, vim.json.decode(body_trash))
end

function TestHTTPRoutes:test_restore_trash_by_file_name()
  -- A session deleted twice leaves `<id>~1.json` behind. Both snapshots share
  -- the same id, so only the file name addresses the newer one.
  local id = make_trashed_session('2020-01-01-00-00-24')
  make_trashed_session(id)

  local _, status, body = req('GET', '/trash')
  lu.assertEquals(status, 200)
  local entries = vim.json.decode(body)
  lu.assertEquals(2, #entries)

  local files = {}
  for _, entry in ipairs(entries) do
    files[entry.file] = true
    lu.assertEquals(id, entry.id)
  end
  lu.assertTrue(files[id .. '.json'])
  lu.assertTrue(files[id .. '~1.json'])

  local _, restore_status = req('POST', '/trash/' .. id .. '~1.json/restore')
  lu.assertEquals(restore_status, 200)
  lu.assertTrue(sessions.exists(id))
end

function TestHTTPRoutes:test_restore_trash_percent_encoded_target()
  -- `~` is legal in a path, but a client may still percent-encode it; the
  -- handler decodes the segment before handing it to storage.
  local id = make_trashed_session('2020-01-01-00-00-25')
  make_trashed_session(id)

  local _, status = req('POST', '/trash/' .. id .. '%7E1.json/restore')
  lu.assertEquals(status, 200)
end

function TestHTTPRoutes:test_restore_trash_missing_404()
  local _, status, body = req('POST', '/trash/no-such-session/restore')
  lu.assertEquals(status, 404)
  lu.assertStrContains(body, 'not found in trash')
end

function TestHTTPRoutes:test_restore_trash_conflict_409()
  local id = make_trashed_session('2020-01-01-00-00-26')
  -- A live session with the same id exists again: restoring must not overwrite
  -- it, and the caller has to be told to delete that session first.
  sessions.new_with_id(id)

  local _, status, body = req('POST', '/trash/' .. id .. '/restore')
  lu.assertEquals(status, 409)
  lu.assertStrContains(body, 'already exists')
end

function TestHTTPRoutes:test_purge_trash()
  local id = make_trashed_session('2020-01-01-00-00-27')
  local entry = sessions.list_trash()[1]

  local _, status = req('DELETE', '/trash/' .. id .. '.json')
  lu.assertEquals(status, 204)

  lu.assertEquals(0, vim.fn.filereadable(entry.path))
  lu.assertEquals({}, sessions.list_trash())
end

function TestHTTPRoutes:test_purge_trash_missing_404()
  local _, status, body = req('DELETE', '/trash/no-such-session')
  lu.assertEquals(status, 404)
  lu.assertStrContains(body, 'not found in trash')
end

function TestHTTPRoutes:test_trash_endpoints_require_auth()
  for _, case in ipairs({
    { 'GET', '/trash' },
    { 'POST', '/trash/x/restore' },
    { 'DELETE', '/trash/x' },
  }) do
    local c = make_client()
    routes.handle_request(c, case[1], case[2], {}, '', 0)
    lu.assertTrue(#c.written > 0)
    lu.assertStrContains(c.written[1], '401')
  end
end

-- ─── POST /asr ──────────────────────────────────────────

--- Minimal 16 kHz / mono / 16-bit PCM WAV (44-byte header + payload).
--- @param samples integer Sample count (default 1600 = 100 ms)
--- @return string
local function make_wav(samples)
  samples = samples or 1600
  local function u16(n)
    return string.char(n % 256, math.floor(n / 256) % 256)
  end
  local function u32(n)
    return string.char(
      n % 256,
      math.floor(n / 256) % 256,
      math.floor(n / 65536) % 256,
      math.floor(n / 16777216) % 256
    )
  end
  local data = string.rep('\0', samples * 2)
  return table.concat({
    'RIFF',
    u32(36 + #data),
    'WAVE',
    'fmt ',
    u32(16),
    u16(1), -- PCM
    u16(1), -- mono
    u32(16000),
    u32(32000), -- byte rate
    u16(2),
    u16(16),
    'data',
    u32(#data),
    data,
  })
end

--- Dispatch one POST /asr request and wait for the (possibly deferred) reply.
--- @param body_str string Raw audio bytes
--- @param headers table|nil Extra headers (`content-type` defaults to audio/wav)
--- @param query string|nil Query string including the leading `?`
--- @return table client
--- @return integer|nil status
--- @return string|nil body_text
local function req_asr(body_str, headers, query)
  local c = make_client()
  local h = vim.tbl_extend('force', {
    ['x-api-key'] = 'routes-test-key',
    ['content-type'] = 'audio/wav',
  }, headers or {})
  routes.handle_request(
    c,
    'POST',
    '/asr' .. (query or ''),
    h,
    body_str,
    #body_str
  )
  -- A real engine answers later: wait for the scheduled reply.
  vim.wait(2000, function()
    return #c.written > 0
  end, 20)
  if #c.written == 0 then
    return c, nil, nil
  end
  local head, body_text = c.written[1]:match('^(.-)\r\n\r\n(.*)$')
  return c, tonumber(head:match('^HTTP/1%.1 (%d+)')), body_text
end

--- Install a fake engine as `asr.engine` for the duration of `fn`.
--- @param mod table Engine module
--- @param fn function Body to run with the fake engine configured
local function with_asr_engine(mod, fn)
  local asr = require('chat.asr')
  local saved_engine = config.config.asr.engine
  asr._engines = { fake = mod }
  config.config.asr.engine = 'fake'
  local ok, err = pcall(fn)
  config.config.asr.engine = saved_engine
  asr._engines = nil
  if not ok then
    error(err)
  end
end

function TestHTTPRoutes:test_asr_requires_api_key()
  local c, status = req_asr(make_wav(), { ['x-api-key'] = 'wrong' })
  lu.assertEquals(status, 401)
  lu.assertStrContains(c.written[1], 'Unauthorized')
end

function TestHTTPRoutes:test_asr_empty_body_400()
  local _, status, body = req_asr('')
  lu.assertEquals(status, 400)
  lu.assertStrContains(body, 'Empty request body')
end

function TestHTTPRoutes:test_asr_empty_body_400_beats_content_type_415()
  -- An empty request is reported as an empty body whatever Content-Type it
  -- declares: the useful answer is "you sent nothing", not a media-type lecture.
  local _, status, body = req_asr('', { ['content-type'] = 'application/json' })
  lu.assertEquals(status, 400)
  lu.assertStrContains(body, 'Empty request body')
end

function TestHTTPRoutes:test_asr_unparseable_audio_400()
  local _, status, body = req_asr('this is not a wav file at all')
  lu.assertEquals(status, 400)
  lu.assertStrContains(body, 'not a parseable WAV')
end

function TestHTTPRoutes:test_asr_unsupported_content_type_415()
  local _, status, body = req_asr(make_wav(), {
    ['content-type'] = 'application/json',
  })
  lu.assertEquals(status, 415)
  lu.assertStrContains(body, 'Unsupported Content-Type')
end

function TestHTTPRoutes:test_asr_missing_content_type_415()
  local _, status = req_asr(make_wav(), { ['content-type'] = '' })
  lu.assertEquals(status, 415)
end

function TestHTTPRoutes:test_asr_content_type_parameters_accepted()
  -- `audio/wav; charset=binary` and the x-wav spelling are the same container.
  with_asr_engine({
    transcribe = function(opt)
      opt.on_result({ text = 'ok' })
      return true
    end,
  }, function()
    local _, status = req_asr(make_wav(), {
      ['content-type'] = 'audio/x-wav; charset=binary',
    })
    lu.assertEquals(status, 200)
  end)
end

function TestHTTPRoutes:test_asr_no_engine_configured_503()
  -- `asr.engine` set to empty: nothing can transcribe, and the 503 names it.
  config.config.asr.engine = ''
  local _, status, body = req_asr(make_wav())
  lu.assertEquals(status, 503)
  local data = vim.json.decode(body)
  lu.assertStrContains(data.error, 'no ASR engine is configured')
  lu.assertStrContains(data.error, 'asr.engine')
end

function TestHTTPRoutes:test_asr_engine_not_ready_503()
  -- The engine module exists but reports itself unavailable, and its reason
  -- reaches the client verbatim.
  with_asr_engine({
    available = function()
      return false, '`whisper-cli` was not found in PATH'
    end,
    transcribe = function()
      return true
    end,
  }, function()
    local _, status, body = req_asr(make_wav())
    lu.assertEquals(status, 503)
    local data = vim.json.decode(body)
    lu.assertStrContains(data.error, 'not ready')
    lu.assertStrContains(data.error, 'was not found in PATH')
  end)
end

function TestHTTPRoutes:test_asr_unknown_engine_503()
  local asr = require('chat.asr')
  local saved = config.config.asr.engine
  config.config.asr.engine = 'no_such_engine'
  local _, status, body = req_asr(make_wav())
  config.config.asr.engine = saved
  lu.assertEquals(status, 503)
  local data = vim.json.decode(body)
  lu.assertStrContains(data.error, "unknown ASR engine 'no_such_engine'")
  -- The message lists what could be configured instead.
  lu.assertStrContains(data.error, 'available:')
  lu.assertNotNil(asr)
end

function TestHTTPRoutes:test_asr_200_returns_text_language_duration_ms()
  with_asr_engine({
    transcribe = function(opt)
      -- The file handed to the engine must exist and hold the uploaded bytes.
      lu.assertEquals('table', type(vim.uv.fs_stat(opt.path)), 'audio was written')
      opt.on_result({ text = ' 你好世界 ' })
      return true
    end,
  }, function()
    -- 16000 samples at 16 kHz mono 16-bit = 1000 ms
    local _, status, body = req_asr(make_wav(16000), nil, '?language=zh')
    lu.assertEquals(status, 200)
    local data = vim.json.decode(body)
    lu.assertEquals('你好世界', data.text, 'text is trimmed')
    lu.assertEquals('zh', data.language)
    lu.assertEquals(1000, data.duration_ms)
  end)
end

function TestHTTPRoutes:test_asr_200_silence_answers_empty_text()
  -- No speech: 200 with text "" (never 204, never an error).
  with_asr_engine({
    transcribe = function(opt)
      opt.on_result({ text = '' })
      return true
    end,
  }, function()
    local _, status, body = req_asr(make_wav())
    lu.assertEquals(status, 200)
    local data = vim.json.decode(body)
    lu.assertEquals('', data.text)
    lu.assertEquals(1600 * 1000 / 16000, data.duration_ms)
  end)
end

function TestHTTPRoutes:test_asr_200_language_defaults_to_config()
  local saved = config.config.asr.language
  config.config.asr.language = 'en'
  with_asr_engine({
    transcribe = function(opt)
      lu.assertEquals('en', opt.language, 'request without ?language= uses config')
      opt.on_result({ text = 'hello' })
      return true
    end,
  }, function()
    local _, status, body = req_asr(make_wav())
    lu.assertEquals(status, 200)
    lu.assertEquals('en', vim.json.decode(body).language)
  end)
  config.config.asr.language = saved
end

function TestHTTPRoutes:test_asr_engine_failure_503()
  -- The engine started but failed: the reason is reported, and the temp file
  -- is cleaned up on the failure path too.
  local captured
  with_asr_engine({
    transcribe = function(opt)
      captured = opt.path
      opt.on_error('whisper-cli exited with code 1: model not found')
      return true
    end,
  }, function()
    local _, status, body = req_asr(make_wav())
    lu.assertEquals(status, 503)
    lu.assertStrContains(vim.json.decode(body).error, 'model not found')
  end)
  lu.assertNotNil(captured)
  lu.assertEquals(nil, vim.uv.fs_stat(captured), 'temp audio was removed')
end

function TestHTTPRoutes:test_asr_over_max_bytes_413()
  local saved = config.config.asr.max_bytes
  config.config.asr.max_bytes = 100
  local _, status, body = req_asr(make_wav())
  config.config.asr.max_bytes = saved
  lu.assertEquals(status, 413)
  lu.assertStrContains(body, 'Audio too large')
end

function TestHTTPRoutes:test_asr_invalid_language_400()
  with_asr_engine({
    transcribe = function(opt)
      opt.on_result({ text = 'x' })
      return true
    end,
  }, function()
    -- A language tag that could read as a CLI flag must never reach an engine.
    local _, status, body = req_asr(make_wav(), nil, '?language=--model')
    lu.assertEquals(status, 400)
    lu.assertStrContains(body, 'Invalid language')
  end)
end

function TestHTTPRoutes:test_asr_path_parameter_is_only_a_file_name_hint()
  local seen
  with_asr_engine({
    transcribe = function(opt)
      seen = opt.path
      opt.on_result({ text = 'ok' })
      return true
    end,
  }, function()
    local _, status = req_asr(
      make_wav(),
      nil,
      '?path=' .. '%2E%2E%2F%2E%2E%2Fetc%2Fpasswd'
    )
    lu.assertEquals(status, 200)
  end)
  lu.assertNotNil(seen)
  -- The traversal attempt collapses into a plain file name inside the temp
  -- directory: the hint addresses something, it never names a path.
  lu.assertStrContains(seen, '_')
  lu.assertStrContains(seen, '.wav')
  lu.assertNil(seen:match('%%.%.[/\\]'), 'no directory traversal in temp path')
end



-- ─── GET /asr ───────────────────────────────────────────

function TestHTTPRoutes:test_get_asr_requires_api_key()
  local c = make_client()
  routes.handle_request(c, 'GET', '/asr', {}, '', 0)
  lu.assertEquals(tonumber(c.written[1]:match('^HTTP/1%.1 (%d+)')), 401)
end

function TestHTTPRoutes:test_get_asr_lists_engines_and_capabilities()
  local asr = require('chat.asr')
  local saved = config.config.asr.engine
  asr._engines = {
    fake_ready = {
      display_name = 'Fake Ready',
      available = function()
        return true
      end,
      transcribe = function()
        return true
      end,
    },
    fake_blocked = {
      display_name = 'Fake Blocked',
      available = function()
        return false, 'missing api_key.fake_blocked'
      end,
      transcribe = function()
        return true
      end,
    },
  }
  config.config.asr.engine = 'fake_ready'
  local _, status, body = req('GET', '/asr')
  config.config.asr.engine = saved
  asr._engines = nil

  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals('fake_ready', data.default)
  lu.assertEquals(true, data.engine_override, 'capability flag for ?engine=')
  lu.assertEquals(26214400, data.max_bytes)
  lu.assertEquals(config.config.asr.language, data.default_language)
  -- asr.model stays server-side: for whisper_cpp it is a file path.
  lu.assertNil(data.model)

  local by_name = {}
  for _, entry in ipairs(data.engines) do
    by_name[entry.name] = entry
  end
  lu.assertEquals('Fake Ready', by_name.fake_ready.display_name)
  lu.assertEquals(true, by_name.fake_ready.available)
  lu.assertEquals(vim.NIL, by_name.fake_ready.reason, 'reason is null when available')
  lu.assertEquals(true, by_name.fake_ready.is_default)
  lu.assertEquals(false, by_name.fake_blocked.available)
  lu.assertEquals('missing api_key.fake_blocked', by_name.fake_blocked.reason)
  lu.assertEquals(false, by_name.fake_blocked.is_default)
end

-- ─── POST /asr?engine= ──────────────────────────────────

function TestHTTPRoutes:test_asr_engine_query_selects_the_engine()
  local asr = require('chat.asr')
  local saved = config.config.asr.engine
  local called
  asr._engines = {
    fake = {
      transcribe = function(opt)
        called = 'fake'
        opt.on_result({ text = 'from fake' })
        return true
      end,
    },
    other = {
      transcribe = function(opt)
        called = 'other'
        opt.on_result({ text = 'from other' })
        return true
      end,
    },
  }
  config.config.asr.engine = 'fake'
  local _, status, body = req_asr(make_wav(), nil, '?engine=other')
  config.config.asr.engine = saved
  asr._engines = nil

  lu.assertEquals(status, 200)
  local data = vim.json.decode(body)
  lu.assertEquals('from other', data.text)
  lu.assertEquals('other', data.engine)
  lu.assertEquals('other', called)
end

function TestHTTPRoutes:test_asr_200_echoes_the_default_engine()
  with_asr_engine({
    transcribe = function(opt)
      opt.on_result({ text = 'ok' })
      return true
    end,
  }, function()
    local _, status, body = req_asr(make_wav())
    lu.assertEquals(status, 200)
    lu.assertEquals('fake', vim.json.decode(body).engine)
  end)
end

function TestHTTPRoutes:test_asr_unknown_engine_query_400()
  with_asr_engine({
    transcribe = function()
      return true
    end,
  }, function()
    local _, status, body = req_asr(make_wav(), nil, '?engine=no_such_engine')
    lu.assertEquals(status, 400)
    local data = vim.json.decode(body)
    lu.assertStrContains(data.error, "Unknown ASR engine 'no_such_engine'")
    lu.assertStrContains(data.error, 'available:')
  end)
end

function TestHTTPRoutes:test_asr_bad_shape_engine_query_400()
  -- A name outside `^[a-z0-9_]+$` is refused before any lookup: it can never
  -- become a module path or part of an argv.
  with_asr_engine({
    transcribe = function()
      return true
    end,
  }, function()
    local _, status, body = req_asr(make_wav(), nil, '?engine=..%2Fetc')
    lu.assertEquals(status, 400)
    lu.assertStrContains(body, "Unknown ASR engine")
  end)
end

function TestHTTPRoutes:test_asr_empty_engine_query_follows_default()
  with_asr_engine({
    transcribe = function(opt)
      opt.on_result({ text = 'ok' })
      return true
    end,
  }, function()
    local _, status, body = req_asr(make_wav(), nil, '?engine=')
    lu.assertEquals(status, 200)
    lu.assertEquals('fake', vim.json.decode(body).engine)
  end)
end

function TestHTTPRoutes:test_asr_engine_query_not_ready_503_names_that_engine()
  local asr = require('chat.asr')
  local saved = config.config.asr.engine
  asr._engines = {
    fake = {
      transcribe = function()
        return true
      end,
    },
    blocked = {
      available = function()
        return false, 'missing api_key.blocked'
      end,
      transcribe = function()
        return true
      end,
    },
  }
  config.config.asr.engine = 'fake'
  local _, status, body = req_asr(make_wav(), nil, '?engine=blocked')
  config.config.asr.engine = saved
  asr._engines = nil

  lu.assertEquals(status, 503)
  local data = vim.json.decode(body)
  lu.assertStrContains(data.error, "engine 'blocked' is not ready")
  lu.assertStrContains(data.error, 'missing api_key.blocked')
end

function TestHTTPRoutes:test_asr_client_mistakes_beat_unknown_engine()
  -- 413 / 415 / a non-WAV body are the caller's own mistakes and must be
  -- reported before the engine name is even looked at.
  with_asr_engine({
    transcribe = function()
      return true
    end,
  }, function()
    local saved = config.config.asr.max_bytes
    config.config.asr.max_bytes = 10
    local _, s1 = req_asr(make_wav(), nil, '?engine=no_such_engine')
    config.config.asr.max_bytes = saved
    lu.assertEquals(s1, 413)

    local _, s2 = req_asr(
      make_wav(),
      { ['content-type'] = 'application/json' },
      '?engine=no_such_engine'
    )
    lu.assertEquals(s2, 415)

    local _, s3, body3 = req_asr('not a wav', nil, '?engine=no_such_engine')
    lu.assertEquals(s3, 400)
    lu.assertStrContains(body3, 'not a parseable WAV')
  end)
end

function TestHTTPRoutes:test_asr_unknown_engine_400_beats_unavailable_503()
  -- `asr.engine` unset (503 on its own) still answers 400 for a request that
  -- names a name that does not exist.
  local saved = config.config.asr.engine
  config.config.asr.engine = ''
  local _, status, body = req_asr(make_wav(), nil, '?engine=no_such_engine')
  config.config.asr.engine = saved
  lu.assertEquals(status, 400)
  lu.assertStrContains(body, 'Unknown ASR engine')
end

-- ─── /session/:id/asr ───────────────────────────────────

function TestHTTPRoutes:test_session_asr_default_is_empty()
  local _, status, body = req('GET', '/session/' .. self.sid .. '/asr')
  lu.assertEquals(status, 200)
  lu.assertEquals('', vim.json.decode(body).asr_engine)
end

function TestHTTPRoutes:test_session_asr_404()
  local _, status = req('GET', '/session/routes-missing-session/asr')
  lu.assertEquals(status, 404)
end

function TestHTTPRoutes:test_set_session_asr()
  local _, status = req(
    'PUT',
    '/session/' .. self.sid .. '/asr',
    '{"asr_engine":"baidu"}'
  )
  lu.assertEquals(status, 204)
  lu.assertEquals('baidu', sessions.get_session_asr_engine(self.sid))

  local _, get_status, body = req('GET', '/session/' .. self.sid .. '/asr')
  lu.assertEquals(get_status, 200)
  lu.assertEquals('baidu', vim.json.decode(body).asr_engine)
end

function TestHTTPRoutes:test_set_session_asr_clears_on_null_empty_and_missing()
  for _, payload in ipairs({
    '{"asr_engine":null}',
    '{"asr_engine":""}',
    '{}',
  }) do
    sessions.set_session_asr_engine(self.sid, 'baidu')
    local _, status = req('PUT', '/session/' .. self.sid .. '/asr', payload)
    lu.assertEquals(status, 204)
    lu.assertEquals('', sessions.get_session_asr_engine(self.sid))
  end
end

function TestHTTPRoutes:test_set_session_asr_unknown_engine_400()
  local before = sessions.get_session_asr_engine(self.sid)
  local _, status, body = req(
    'PUT',
    '/session/' .. self.sid .. '/asr',
    '{"asr_engine":"nope"}'
  )
  lu.assertEquals(status, 400)
  lu.assertStrContains(body, "Unknown ASR engine 'nope'")
  lu.assertStrContains(body, 'available:')
  lu.assertEquals(sessions.get_session_asr_engine(self.sid), before)
end

function TestHTTPRoutes:test_set_session_asr_invalid_json_400()
  local _, status = req('PUT', '/session/' .. self.sid .. '/asr', 'not-json{')
  lu.assertEquals(status, 400)
end

function TestHTTPRoutes:test_set_session_asr_404()
  local _, status = req(
    'PUT',
    '/session/routes-missing-session/asr',
    '{"asr_engine":"baidu"}'
  )
  lu.assertEquals(status, 404)
end

function TestHTTPRoutes:test_set_session_asr_allowed_while_in_progress()
  -- No 409: the ASR engine is only read when audio is uploaded, so a session
  -- that is generating can change it without touching the in-flight request.
  local progress = require('chat.sessions.progress')
  progress.set_session_jobid(self.sid, 99991)
  local _, status = req(
    'PUT',
    '/session/' .. self.sid .. '/asr',
    '{"asr_engine":"baidu"}'
  )
  lu.assertEquals(status, 204)
  lu.assertEquals('baidu', sessions.get_session_asr_engine(self.sid))
  progress.on_progress_exit(99991, 0, 0)
end

function TestHTTPRoutes:test_session_info_exposes_asr_engine()
  sessions.set_session_asr_engine(self.sid, 'baidu')

  local _, status, body = req('GET', '/sessions/' .. self.sid)
  lu.assertEquals(status, 200)
  lu.assertEquals('baidu', vim.json.decode(body).asr_engine)

  local _, list_status, list_body = req('GET', '/sessions')
  lu.assertEquals(list_status, 200)
  local found
  for _, entry in ipairs(vim.json.decode(list_body)) do
    if entry.id == self.sid then
      found = entry
    end
  end
  lu.assertNotNil(found)
  lu.assertEquals('baidu', found.asr_engine)
end

