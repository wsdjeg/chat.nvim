-- Coverage for lua/chat/providers/*.lua
-- Uses the test/job.lua mock to capture request construction without network.
local lu = require('luaunit')
local job = require('job')
local config = require('chat.config')
local sessions = require('chat.sessions')
local tokens = require('chat.tokens')

-- [modname] = api_key field name
local ALL_PROVIDERS = {
  'deepseek',
  'aliyuncs',
  'aliyuncs_coding_plan',
  'aliyuncs_coding_plan_anthropic',
  'anthropic',
  'baidu',
  'bigmodel',
  'bigmodel_coding_plan',
  'cherryin',
  'gemini',
  'github',
  'longcat',
  'minimax',
  'minimax_m_plan',
  'moonshot',
  'ollama',
  'openai',
  'opencode',
  'opencode_go',
  'openrouter',
  'qwen',
  'siliconflow',
  'tencent',
  'volcengine',
  'volcengine_coding_plan',
  'xiaomi',
  'xiaomi_token_plan',
  'yuanjing',
}

-- Provider request endpoint per module (used to verify curl cmd)
local URLS = {
  deepseek = 'https://api.deepseek.com/v1/chat/completions',
  aliyuncs = 'https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions',
  aliyuncs_coding_plan = 'https://coding.dashscope.aliyuncs.com/v1/chat/completions',
  aliyuncs_coding_plan_anthropic = 'https://coding.dashscope.aliyuncs.com/apps/anthropic/v1/messages',
  anthropic = 'https://api.anthropic.com/v1/messages',
  baidu = 'https://qianfan.baidubce.com/v2/chat/completions',
  bigmodel = 'https://open.bigmodel.cn/api/paas/v4/chat/completions',
  bigmodel_coding_plan = 'https://open.bigmodel.cn/api/coding/paas/v4/chat/completions',
  cherryin = 'https://open.cherryin.ai/v1/chat/completions',
  gemini = ':streamGenerateContent?',
  github = 'https://models.github.ai/inference/v1/chat/completions',
  longcat = 'https://api.longcat.chat/openai/v1/chat/completions',
  minimax = 'https://api.minimax.cn/v1/chat/completions',
  minimax_m_plan = 'https://api.minimax.cn/v1/chat/completions',
  moonshot = 'https://api.moonshot.cn/v1/chat/completions',
  ollama = '/v1/chat/completions',
  openai = 'https://api.openai.com/v1/chat/completions',
  opencode = 'https://opencode.ai/inference/openai/v1/chat/completions',
  opencode_go = 'https://opencode.ai/inference/go/openai/v1/chat/completions',
  openrouter = 'https://openrouter.ai/api/v1/chat/completions',
  qwen = 'https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions',
  siliconflow = 'https://api.siliconflow.cn/v1/chat/completions',
  tencent = 'https://api.hunyuan.cloud.tencent.com/v1/chat/completions',
  volcengine = 'https://ark.cn-beijing.volces.com/api/v3/chat/completions',
  volcengine_coding_plan = 'https://ark.cn-beijing.volces.com/api/coding/v3/chat/completions',
  xiaomi = 'https://api.xiaomimimo.com/v1/chat/completions',
  xiaomi_token_plan = 'https://token-plan-sgp.xiaomimimo.com/v1/chat/completions',
  yuanjing = 'https://maas-api.ai-yuanjing.com/openapi/compatible-mode/v1/chat/completions',
}

-- Providers with static model lists
local STATIC_LIST_PROVIDERS = {
  'anthropic',
  'bigmodel',
  'bigmodel_coding_plan',
  'deepseek',
  'longcat',
  'minimax',
  'minimax_m_plan',
  'tencent',
  'volcengine',
  'volcengine_coding_plan',
  'xiaomi',
  'xiaomi_token_plan',
  'yuanjing',
  'aliyuncs_coding_plan',
  'aliyuncs_coding_plan_anthropic',
}

-- Providers that fetch models dynamically via vim.system callback
-- [modname] = JSON payload shape for the fake response
local DYNAMIC_PAYLOADS = {
  openai = '{"data":[{"id":"gpt-test-1"},{"id":"gpt-test-2"}]}',
  opencode = '{"data":[{"id":"glm-5.3"},{"id":"kimi-k3"}]}',
  opencode_go = '{"data":[{"id":"glm-5.3"},{"id":"deepseek-v4-pro"}]}',
  aliyuncs = '{"data":[{"id":"qwen-max"}]}',
  baidu = '{"data":[{"id":"ernnie-4"}]}',
  siliconflow = '{"data":[{"id":"Qwen/Qwen3"}]}',
  moonshot = '{"data":[{"id":"kimi-latest"}]}',
  openrouter = '{"data":[{"id":"openai/gpt-4o"}]}',
  cherryin = '{"models":[{"name":"gemini-2.5-pro"}]}',
  github = '[{"id":"openai/gpt-5"},{"id":"meta/llama-4"}]',
  gemini = '{"models":['
    .. '{"name":"models/gemini-2.5-pro","supportedGenerationMethods":["generateContent"]},'
    .. '{"name":"models/embedding-001","supportedGenerationMethods":["embedContent"]}'
    .. ']}',
}

TestProviders = {}

local real_vim_system = vim.system

function TestProviders:setUp()
  job.reset()
  job.intercept()
  -- Ensure every provider has a key so header concatenation works
  for _, name in ipairs(ALL_PROVIDERS) do
    config.config.api_key[name] = name .. '-test-key'
  end
  -- Rotation state must not leak between tests
  tokens.reset()
  self.session_id = sessions.new()
  sessions.set_session_model(self.session_id, 'unit-test-model')
end

function TestProviders:tearDown()
  job.intercept(false)
  vim.system = real_vim_system
  config.config.api_key.ollama_fake = nil
  tokens.reset()
end

local function load_fresh(modname)
  package.loaded['chat.providers.' .. modname] = nil
  return require('chat.providers.' .. modname)
end

--- Install a fake vim.system that responds synchronously
--- responder(cmd) -> { code = 0, stdout = "..." }
local function fake_system(responder)
  vim.system = function(cmd, opts, cb)
    local out = responder(cmd)
    local handle = {}
    if cb then
      cb(out)
      return handle
    end
    function handle:wait()
      return out
    end
    return handle
  end
end

--- Install a fake vim.system that records the callback instead of running it.
---
--- Async providers must return before the server answers, so tests need to
--- observe the "still loading" state first and deliver the response later via
--- `state:respond(...)`.
local function pending_system()
  local state = { calls = 0 }
  vim.system = function(cmd, opts, cb)
    state.calls = state.calls + 1
    state.cb = cb
    return {}
  end
  function state:respond(out)
    self.cb(out)
  end
  return state
end

--- Build a request through a provider and return (jobid, j, body)
--- Creates a fresh session per call (request marks session in_progress)
local function do_request(mod, messages, model)
  -- 同一秒内多次 new 会冲突（#7），先清空上一轮（同秒）的会话
  require('chat.sessions.storage').sessions = {}
  local sid = sessions.new()
  sessions.set_session_model(sid, model or 'unit-test-model')
  local provider = require('chat.providers.' .. mod)
  local jobid = provider.request({
    session = sid,
    messages = messages
      or {
        { role = 'user', content = 'hello provider' },
      },
    on_stdout = function() end,
    on_stderr = function() end,
    on_exit = function() end,
  })
  lu.assertTrue(jobid > 0, mod .. ' should return positive jobid')
  local j = job.jobs[jobid]
  lu.assertNotNil(j, mod .. ' should record a job')
  lu.assertNotNil(j.stdin[1], mod .. ' should send body via stdin')
  local ok, body = pcall(vim.json.decode, j.stdin[1])
  lu.assertTrue(ok, mod .. ' stdin body should be valid JSON')
  -- Simulate job completion so the (second-precision) session id is not
  -- stuck in-progress for the next do_request call
  require('chat.sessions.progress').on_progress_exit(jobid, 0)
  return jobid, j, body
end

--- Same as do_request, but with a reasoning effort chosen for the session.
---
--- `effort` overrides whatever config copied into the new session; '' clears
--- it, which is the "no level set" state a provider must render as an omitted
--- field rather than as an empty string.
local function do_request_with_effort(mod, effort, model)
  require('chat.sessions.storage').sessions = {}
  local sid = sessions.new()
  sessions.set_session_model(sid, model or 'unit-test-model')
  sessions.set_session_reasoning_effort(sid, effort)
  local provider = require('chat.providers.' .. mod)
  local jobid = provider.request({
    session = sid,
    messages = { { role = 'user', content = 'hello provider' } },
    on_stdout = function() end,
    on_stderr = function() end,
    on_exit = function() end,
  })
  lu.assertTrue(jobid > 0, mod .. ' should return positive jobid')
  local j = job.jobs[jobid]
  lu.assertNotNil(j and j.stdin[1], mod .. ' should send body via stdin')
  local ok, body = pcall(vim.json.decode, j.stdin[1])
  lu.assertTrue(ok, mod .. ' stdin body should be valid JSON')
  require('chat.sessions.progress').on_progress_exit(jobid, 0)
  return jobid, j, body
end

function TestProviders:test_all_providers_build_request()
  for _, mod in ipairs(ALL_PROVIDERS) do
    local _, j, body = do_request(mod)
    -- URL present in cmd
    local cmd_str = table.concat(j.cmd, ' ')
    lu.assertStrContains(cmd_str, URLS[mod], false, mod .. ' should target its endpoint')
    -- model + messages
    -- model: in request body (most) or URL path (gemini)
    if mod == 'gemini' then
      lu.assertStrContains(cmd_str, 'unit-test-model', false, mod .. ' model in URL')
    else
      lu.assertEquals(body.model, 'unit-test-model', mod .. ' body model')
    end
    if body.messages then
      lu.assertEquals(#body.messages, 1, mod .. ' body messages count')
      -- anthropic-protocol providers wrap content in blocks
      local c = body.messages[1].content
      if type(c) == 'table' then
        c = c[1].text
      end
      lu.assertEquals(c, 'hello provider', mod .. ' body content')
    end
    -- streaming enabled (gemini streams via URL suffix, not body.stream)
    if mod ~= 'gemini' then
      lu.assertEquals(body.stream, true, mod .. ' body stream')
    end
  end
end

function TestProviders:test_all_providers_close_stdin()
  -- curl in stdin_body mode waits for EOF before sending the request; a
  -- provider that never closes stdin leaves the request hanging forever.
  for _, mod in ipairs(ALL_PROVIDERS) do
    local _, j = do_request(mod)
    lu.assertTrue(
      j.stdin_closed,
      mod .. ' should close stdin (job.send(jobid, nil)) after sending body'
    )
  end
end

function TestProviders:test_openai_compat_auth_headers()
  for _, mod in ipairs({
    'deepseek',
    'aliyuncs',
    'baidu',
    'bigmodel',
    'bigmodel_coding_plan',
    'cherryin',
    'github',
    'longcat',
    'minimax',
    'minimax_m_plan',
    'moonshot',
    'openai',
    'opencode',
    'opencode_go',
    'openrouter',
    'qwen',
    'siliconflow',
    'tencent',
    'volcengine',
    'volcengine_coding_plan',
    'xiaomi',
    'xiaomi_token_plan',
    'yuanjing',
    'aliyuncs_coding_plan',
  }) do
    local _, j = do_request(mod)
    local cmd_str = table.concat(j.cmd, ' ')
    lu.assertStrContains(cmd_str, 'Bearer ' .. mod .. '-test-key', false, mod .. ' bearer auth')
    lu.assertStrContains(cmd_str, 'POST', false, mod .. ' uses POST')
  end
end

function TestProviders:test_anthropic_protocol_headers()
  for _, mod in ipairs({ 'anthropic', 'aliyuncs_coding_plan_anthropic' }) do
    local _, j, body = do_request(mod)
    local cmd_str = table.concat(j.cmd, ' ')
    lu.assertStrContains(cmd_str, 'x-api-key: ' .. (mod == 'anthropic' and 'anthropic' or 'aliyuncs_coding_plan') .. '-test-key')
    lu.assertStrContains(cmd_str, 'anthropic-version: 2023-06-01')
    lu.assertEquals(body.max_tokens, 4096, mod .. ' max_tokens')
    -- messages converted to anthropic format
    lu.assertEquals(body.messages[1].role, 'user')
    lu.assertEquals(body.messages[1].content[1].type, 'text')
    -- protocol marker
    local provider = require('chat.providers.' .. mod)
    lu.assertEquals(provider.protocol, 'anthropic', mod .. ' protocol field')
  end
end

function TestProviders:test_gemini_request_conversion()
  local provider = require('chat.providers.gemini')
  lu.assertEquals(provider.protocol, 'gemini')

  local _, j, body = do_request('gemini', {
    { role = 'system', content = 'be nice' },
    { role = 'user', content = 'question' },
    { role = 'assistant', content = 'answer' },
    { role = 'tool', content = 'tool output' },
  })
  local cmd_str = table.concat(j.cmd, ' ')
  lu.assertStrContains(cmd_str, 'key=gemini-test-key')
  lu.assertStrContains(cmd_str, 'unit-test-model:streamGenerateContent')

  lu.assertEquals(#body.contents, 3, 'system not in contents')
  lu.assertEquals(body.contents[1].role, 'user')
  lu.assertEquals(body.contents[2].role, 'model', 'assistant -> model role')
  lu.assertEquals(body.contents[3].role, 'user', 'tool -> user role')
  lu.assertEquals(body.systemInstruction.parts[1].text, 'be nice')
  lu.assertEquals(body.generationConfig.maxOutputTokens, 8192)
  lu.assertTrue(vim.tbl_contains(j.cmd, '-X'), 'gemini POST method')

  -- gemini sends body without the closing-stdin nil on anthropic path; ensure stdin[2]==nil
  lu.assertNil(j.stdin[2])
end

function TestProviders:test_gemini_convert_tools()
  local provider = require('chat.providers.gemini')
  local converted = provider._convert_tools({
    { type = 'other' },
    {
      type = 'function',
      ['function'] = {
        name = 'read_file',
        description = 'Read a file',
        parameters = { type = 'object' },
      },
    },
  })
  lu.assertEquals(#converted, 1, 'non-function tools skipped')
  lu.assertEquals(converted[1].functionDeclarations[1].name, 'read_file')
  lu.assertEquals(converted[1].functionDeclarations[1].description, 'Read a file')
end

function TestProviders:test_gemini_merges_multiple_system_messages()
  -- Session prompt + user profile both arrive as system messages and must
  -- be merged, otherwise only the last one survives in systemInstruction.
  local _, _, body = do_request('gemini', {
    { role = 'system', content = 'session prompt' },
    { role = 'system', content = 'user profile' },
    { role = 'user', content = 'hi' },
  })

  local text = body.systemInstruction.parts[1].text
  lu.assertStrContains(text, 'session prompt')
  lu.assertStrContains(text, 'user profile')
end

function TestProviders:test_gemini_skips_empty_assistant_content()
  -- A reasoning-only truncated turn has nil content; encoding it as
  -- parts = { { text = nil } } makes the whole request 400.
  local _, _, body = do_request('gemini', {
    { role = 'user', content = 'think' },
    { role = 'assistant', reasoning_content = 'thinking...', content = nil },
    { role = 'assistant', content = 'real answer' },
  })

  lu.assertEquals(#body.contents, 2, 'nil-content assistant turn skipped')
  lu.assertEquals(body.contents[2].role, 'model')
  lu.assertEquals(body.contents[2].parts[1].text, 'real answer')
end

function TestProviders:test_anthropic_convert_tools()
  local provider = require('chat.providers.anthropic')
  local converted = provider._convert_tools({
    { type = 'other' },
    {
      type = 'function',
      ['function'] = { name = 'git_add', description = 'Stage', parameters = { type = 'object' } },
    },
  })
  lu.assertEquals(#converted, 1)
  lu.assertEquals(converted[1].name, 'git_add')
  lu.assertEquals(converted[1].input_schema.type, 'object')
end

function TestProviders:test_static_available_models()
  for _, mod in ipairs(STATIC_LIST_PROVIDERS) do
    local provider = require('chat.providers.' .. mod)
    local models = provider.available_models()
    lu.assertTrue(#models > 0, mod .. ' has static models')
    lu.assertEquals(type(models[1]), 'string')
  end
end

function TestProviders:test_dynamic_available_models_success()
  for mod, payload in pairs(DYNAMIC_PAYLOADS) do
    local provider = load_fresh(mod)
    local calls = {}
    fake_system(function(cmd)
      table.insert(calls, table.concat(cmd, ' '))
      return { code = 0, stdout = payload }
    end)
    local models = provider.available_models()
    lu.assertTrue(#calls >= 1, mod .. ' should fetch models')
    if mod == 'gemini' then
      lu.assertEquals(models, { 'gemini-2.5-pro' }, 'gemini filters non-generateContent')
    elseif mod == 'github' then
      lu.assertEquals(models, { 'openai/gpt-5', 'meta/llama-4' })
    elseif mod == 'cherryin' then
      lu.assertEquals(models, { 'gemini-2.5-pro' })
    else
      lu.assertTrue(#models >= 1, mod .. ' parsed models')
    end
    -- Second call is served from cache (no new fetch)
    local calls_before = #calls
    provider.available_models()
    lu.assertEquals(#calls, calls_before, mod .. ' caches models fetch')
  end
end

function TestProviders:test_dynamic_available_models_error_code()
  local provider = load_fresh('openai')
  fake_system(function()
    return { code = 22, stdout = '' }
  end)
  local models = provider.available_models()
  lu.assertEquals(models, {}, 'failed fetch returns empty list')
end

function TestProviders:test_dynamic_available_models_invalid_json()
  local provider = load_fresh('aliyuncs')
  fake_system(function()
    return { code = 0, stdout = 'not json{{{' }
  end)
  lu.assertEquals(provider.available_models(), {}, 'invalid JSON tolerated')
end

function TestProviders:test_dynamic_available_models_no_api_key()
  config.config.api_key.openai = nil
  local provider = load_fresh('openai')
  local called = false
  fake_system(function()
    called = true
    return { code = 0, stdout = '{"data":[]}' }
  end)
  lu.assertEquals(provider.available_models(), {}, 'no key -> no fetch')
  lu.assertFalse(called)
  config.config.api_key.openai = 'openai-test-key'
end

function TestProviders:test_qwen_available_models_pagination()
  local provider = load_fresh('qwen')
  local fetched_pages = {}
  fake_system(function(cmd)
    local url = table.concat(cmd, ' ')
    table.insert(fetched_pages, url)
    if url:find('page_no=2') then
      return { code = 0, stdout = '{"output":{"total":401,"models":[{"model":"q-page2"}]}}' }
    elseif url:find('page_no=3') then
      return { code = 0, stdout = '{"output":{"total":401,"models":[{"model":"q-page3"}]}}' }
    end
    return { code = 0, stdout = '{"output":{"total":401,"models":[{"model":"q-page1"}]}}' }
  end)
  local models = provider.available_models()
  -- page_size = 200, total = 401 -> pages 1,2,3
  lu.assertEquals(#fetched_pages, 3, 'should fetch 3 pages')
  lu.assertEquals(models, { 'q-page1', 'q-page2', 'q-page3' })
end

function TestProviders:test_qwen_no_pagination_when_small_total()
  local provider = load_fresh('qwen')
  local fetch_count = 0
  fake_system(function()
    fetch_count = fetch_count + 1
    return { code = 0, stdout = '{"output":{"total":10,"models":[{"model":"q-only"}]}}' }
  end)
  local models = provider.available_models()
  lu.assertEquals(fetch_count, 1, 'single page when total <= page_size')
  lu.assertEquals(models, { 'q-only' })
end

function TestProviders:test_ollama_available_models_async()
  local provider = load_fresh('ollama')
  local state = pending_system()
  -- First call returns immediately with the (still empty) cache instead of
  -- blocking the main loop on the local server.
  lu.assertEquals(provider.available_models(), {}, 'empty while loading')
  lu.assertEquals(state.calls, 1, 'one background fetch')

  state:respond({ code = 0, stdout = '{"models":[{"name":"llama3"},{"name":"qwen2"}]}' })
  lu.assertEquals(provider.available_models(), { 'llama3', 'qwen2' }, 'filled after response')
  lu.assertEquals(state.calls, 1, 'second call replays the cache')
end

function TestProviders:test_ollama_available_models_failure()
  local provider = load_fresh('ollama')
  local state = pending_system()
  lu.assertEquals(provider.available_models(), {}, 'empty while loading')

  state:respond({ code = 7, stdout = '' })
  lu.assertEquals(provider.available_models(), {}, 'connection refused -> empty')
  -- A failure must clear the in-flight guard so a server started later is
  -- still discovered instead of being wedged forever.
  lu.assertEquals(state.calls, 2, 'retries after a failed fetch')
end

function TestProviders:test_ollama_available_models_invalid_json()
  local provider = load_fresh('ollama')
  local state = pending_system()
  provider.available_models()
  state:respond({ code = 0, stdout = 'not json{{{' })
  lu.assertEquals(provider.available_models(), {}, 'invalid JSON tolerated')
end

function TestProviders:test_ollama_custom_host()
  config.config.ollama_host = 'http://127.0.0.1:1'
  local _, j = do_request('ollama')
  local cmd_str = table.concat(j.cmd, ' ')
  lu.assertStrContains(cmd_str, 'http://127.0.0.1:1/v1/chat/completions')
  config.config.ollama_host = nil
end

function TestProviders:test_deepseek_max_tokens_per_model()
  local _, _, body = do_request('deepseek', nil, 'deepseek-v4-pro')
  lu.assertEquals(body.max_tokens, 384 * 1024)

  _, _, body = do_request('deepseek', nil, 'unknown-model')
  lu.assertEquals(body.max_tokens, 4096, 'default max_tokens for unknown model')
end

function TestProviders:test_deepseek_forwards_reasoning_effort()
  -- DeepSeek takes the thinking depth in `reasoning_effort` (none|low|high|max,
  -- with minimal/medium/xhigh mapped by the API), so the level is forwarded
  -- verbatim and `thinking.type` keeps handling the on/off switch.
  local _, _, body = do_request_with_effort('deepseek', 'max')
  lu.assertEquals(body.reasoning_effort, 'max')
  lu.assertEquals(body.thinking.type, 'enabled', 'thinking switch stays on')
end

function TestProviders:test_deepseek_omits_unset_reasoning_effort()
  -- '' means "no level chosen": the field must be omitted, not sent as an
  -- empty string, and the model keeps its own default depth (high).
  local _, _, body = do_request_with_effort('deepseek', '')
  lu.assertNil(body.reasoning_effort, 'no level -> field omitted')
  lu.assertEquals(body.thinking.type, 'enabled')
end

function TestProviders:test_deepseek_default_effort_from_config()
  -- The shipped config default (high) reaches the request body.
  local _, _, body = do_request('deepseek')
  lu.assertEquals(body.reasoning_effort, 'high')
end

function TestProviders:test_volcengine_coding_plan_flags()
  local _, j, body = do_request('volcengine_coding_plan', nil, 'glm-5.3')
  lu.assertEquals(body.max_tokens, 128000)
  lu.assertEquals(body.tool_stream, true)
  lu.assertStrContains(table.concat(j.cmd, ' '), '-N')
  lu.assertStrContains(table.concat(j.cmd, ' '), '--tcp-nodelay')

  _, _, body = do_request('volcengine_coding_plan', nil, 'mystery')
  lu.assertEquals(body.max_tokens, 4096)
end

function TestProviders:test_volcengine_coding_plan_model_catalog()
  -- The console listing covers Doubao, GLM, DeepSeek and Kimi only: MiniMax
  -- dropped out of the plan, so it must not stay selectable.
  local provider = require('chat.providers.volcengine_coding_plan')
  local models = provider.available_models()
  lu.assertFalse(vim.tbl_contains(models, 'minimax-m3'), 'MiniMax left the plan')
  for _, name in ipairs({
    'kimi-k3.1-pro',
    'deepseek-v4.1-flash',
    'deepseek-v4.1-flash-economy',
    'glm-5.4',
  }) do
    lu.assertTrue(vim.tbl_contains(models, name), name .. ' is selectable')
  end

  local _, _, body = do_request('volcengine_coding_plan', nil, 'glm-5.4')
  lu.assertEquals(body.max_tokens, 128000)

  _, _, body = do_request('volcengine_coding_plan', nil, 'deepseek-v4.1-flash')
  lu.assertEquals(body.max_tokens, 384 * 1024, 'V4.1 Flash output ceiling')

  _, _, body = do_request('volcengine_coding_plan', nil, 'deepseek-v4.1-flash-economy')
  lu.assertEquals(body.max_tokens, 384 * 1024)

  _, _, body = do_request('volcengine_coding_plan', nil, 'kimi-k3.1-pro')
  lu.assertEquals(body.max_tokens, 1024 * 1024, 'Kimi k3.1 pro allows 1024K output')

  -- Every Doubao id publishes its own output ceiling: the Seed 2.1 entries and
  -- the evolving model allow 256K, the 2.0 mini 128K.
  for _, name in ipairs({
    'doubao-seed-evolving',
    'doubao-seed-2.1-pro',
    'doubao-seed-2.1-lite',
  }) do
    _, _, body = do_request('volcengine_coding_plan', nil, name)
    lu.assertEquals(body.max_tokens, 256 * 1024, name .. ' output ceiling')
  end

  _, _, body = do_request('volcengine_coding_plan', nil, 'doubao-seed-2.0-mini')
  lu.assertEquals(body.max_tokens, 128 * 1024, 'doubao-seed-2.0-mini output ceiling')
end

function TestProviders:test_volcengine_coding_plan_deepseek_v41_flash_1214()
  -- The 1214 snapshot of DeepSeek V4.1 Flash is a separate model id on the
  -- plan: 1049K context, 384K output, listed next to the unsuffixed id.
  local provider = require('chat.providers.volcengine_coding_plan')
  local models = provider.available_models()
  local found = false
  for _, name in ipairs(models) do
    if name == 'deepseek-v4.1-flash-1214' then
      found = true
      break
    end
  end
  lu.assertTrue(found, 'deepseek-v4.1-flash-1214 is selectable')

  local _, _, body = do_request('volcengine_coding_plan', nil, 'deepseek-v4.1-flash-1214')
  lu.assertEquals(body.model, 'deepseek-v4.1-flash-1214')
  lu.assertEquals(body.max_tokens, 384 * 1024)
  lu.assertEquals(body.thinking.type, 'enabled')
end

function TestProviders:test_volcengine_coding_plan_forwards_reasoning_effort()
  -- Ark's Chat API takes the thinking depth in `reasoning_effort`. The level
  -- is stored verbatim (Ark maps the levels a model does not implement), so a
  -- value outside the portable low|medium|high scale must arrive untouched.
  local _, _, body = do_request_with_effort('volcengine_coding_plan', 'xhigh')
  lu.assertEquals(body.reasoning_effort, 'xhigh')
  lu.assertEquals(body.thinking.type, 'enabled', 'thinking switch stays on')
end

function TestProviders:test_volcengine_coding_plan_omits_unset_reasoning_effort()
  -- '' means "no level chosen": the field must be omitted, not sent as an
  -- empty string (Ark rejects it), and the model keeps its own default depth.
  local _, _, body = do_request_with_effort('volcengine_coding_plan', '')
  lu.assertNil(body.reasoning_effort, 'no level -> field omitted')
  lu.assertEquals(body.thinking.type, 'enabled')
end

function TestProviders:test_volcengine_coding_plan_default_effort_from_config()
  -- The shipped config default (high) is copied into a new session and
  -- reaches the request body.
  local _, _, body = do_request('volcengine_coding_plan')
  lu.assertEquals(body.reasoning_effort, 'high')
end

function TestProviders:test_bigmodel_flags()
  -- The ceiling comes from the `max_tokens` table in the BigModel parameter
  -- reference: GLM-5 / GLM-4.7 / GLM-4.6 allow 131072, GLM-4.5 allows 98304.
  -- `glm-4.7-flash` has no entry there, so it keeps the conservative fallback
  -- instead of a guessed number.
  local _, j, body = do_request('bigmodel', nil, 'glm-5')
  lu.assertEquals(body.max_tokens, 131072)
  lu.assertEquals(body.stream_options.include_usage, true)
  lu.assertEquals(body.enable_thinking, true, 'legacy thinking flag stays')
  local cmd_str = table.concat(j.cmd, ' ')
  lu.assertStrContains(cmd_str, '-N', false, 'unbuffered streaming')
  lu.assertStrContains(cmd_str, '--tcp-nodelay', false, 'tcp nodelay')
  lu.assertStrContains(cmd_str, '--connect-timeout 10', false, 'connect timeout')
  lu.assertStrContains(cmd_str, '--max-time 300', false, 'max time')

  _, _, body = do_request('bigmodel', nil, 'glm-4.5')
  lu.assertEquals(body.max_tokens, 98304, 'glm-4.5 caps at 96K')

  _, _, body = do_request('bigmodel', nil, 'glm-4.7-flash')
  lu.assertEquals(body.max_tokens, 4096, 'undocumented model keeps the fallback')
end

function TestProviders:test_bigmodel_coding_plan_flags()
  local _, j, body = do_request('bigmodel_coding_plan', nil, 'glm-5.4')
  lu.assertEquals(body.max_tokens, 128000)
  lu.assertEquals(body.tool_stream, true)
  lu.assertEquals(body.stream_options.include_usage, true)
  lu.assertEquals(body.thinking.type, 'enabled')
  local cmd_str = table.concat(j.cmd, ' ')
  lu.assertStrContains(cmd_str, '-N', false, 'unbuffered streaming')
  lu.assertStrContains(cmd_str, '--tcp-nodelay', false, 'tcp nodelay')

  _, _, body = do_request('bigmodel_coding_plan', nil, 'mystery')
  lu.assertEquals(body.max_tokens, 4096)
end

function TestProviders:test_bigmodel_coding_plan_forwards_reasoning_effort()
  -- GLM-5.3 / GLM-5.4 take the thinking depth in `reasoning_effort`
  -- (low|high|max, default max) and reject `thinking.type = 'disabled'`, so
  -- the level is forwarded verbatim while the switch stays on.
  local _, _, body = do_request_with_effort('bigmodel_coding_plan', 'max')
  lu.assertEquals(body.reasoning_effort, 'max')
  lu.assertEquals(body.thinking.type, 'enabled', 'thinking switch stays on')
end

function TestProviders:test_bigmodel_coding_plan_omits_unset_reasoning_effort()
  -- '' means "no level chosen": the field must be omitted, not sent as an
  -- empty string, and the model keeps its own default depth (max).
  local _, _, body = do_request_with_effort('bigmodel_coding_plan', '')
  lu.assertNil(body.reasoning_effort, 'no level -> field omitted')
  lu.assertEquals(body.thinking.type, 'enabled')
end

function TestProviders:test_bigmodel_coding_plan_default_effort_from_config()
  -- The shipped config default (high) is copied into a new session and
  -- reaches the request body.
  local _, _, body = do_request('bigmodel_coding_plan')
  lu.assertEquals(body.reasoning_effort, 'high')
end

function TestProviders:test_bigmodel_coding_plan_separate_api_key()
  -- Coding-plan keys are a separate class from standard BigModel API keys,
  -- so one must never be used for the other.
  local saved_plan = config.config.api_key.bigmodel_coding_plan
  config.config.api_key.bigmodel_coding_plan = nil
  tokens.reset()
  local provider = require('chat.providers.bigmodel_coding_plan')
  local jobid = provider.request({
    session = self.session_id,
    messages = { { role = 'user', content = 'x' } },
    on_stdout = function() end,
    on_stderr = function() end,
    on_exit = function() end,
  })
  lu.assertNil(jobid, 'no coding-plan key -> no request started')
  config.config.api_key.bigmodel_coding_plan = saved_plan
  tokens.reset()
end

function TestProviders:test_volcengine_forwards_reasoning_effort()
  -- Same Ark Chat API as the coding plan, so the level is forwarded verbatim.
  local _, _, body = do_request_with_effort('volcengine', 'xhigh')
  lu.assertEquals(body.reasoning_effort, 'xhigh')
  lu.assertEquals(body.enable_thinking, true, 'enable_thinking stays')
end

function TestProviders:test_volcengine_omits_unset_reasoning_effort()
  -- '' means "no level chosen": the field must be omitted, not sent empty.
  local _, _, body = do_request_with_effort('volcengine', '')
  lu.assertNil(body.reasoning_effort, 'no level -> field omitted')
  lu.assertEquals(body.enable_thinking, true)
end

function TestProviders:test_volcengine_default_effort_from_config()
  local _, _, body = do_request('volcengine')
  lu.assertEquals(body.reasoning_effort, 'high')
end

function TestProviders:test_minimax_flags()
  -- MiniMax M4 / M4-Highspeed / M3.1-Flash only accept `thinking.type =
  -- 'adaptive'` and reject `disabled`; M3 accepts `adaptive` as well, so the
  -- single value works for every model in the list. Output ceiling comes from
  -- the model matrix, with `max_completion_tokens` (the field MiniMax
  -- recommends for new integrations) rather than the legacy `max_tokens`.
  local _, j, body = do_request('minimax', nil, 'MiniMax-M4')
  lu.assertEquals(body.thinking.type, 'adaptive')
  lu.assertEquals(body.max_completion_tokens, 128000)
  lu.assertNil(body.max_tokens, 'legacy field not sent alongside the new one')
  lu.assertEquals(body.stream_options.include_usage, true)
  local cmd_str = table.concat(j.cmd, ' ')
  lu.assertStrContains(cmd_str, '-N', false, 'unbuffered streaming')
  lu.assertStrContains(cmd_str, '--tcp-nodelay', false, 'tcp nodelay')
  lu.assertStrContains(cmd_str, '--connect-timeout 10', false, 'connect timeout')
  lu.assertStrContains(cmd_str, '--max-time 300', false, 'max time')

  _, _, body = do_request('minimax', nil, 'DeepSeek-Flash')
  lu.assertEquals(body.max_completion_tokens, 64000, 'DeepSeek-Flash caps at 64K with thinking on')

  _, _, body = do_request('minimax', nil, 'mystery')
  lu.assertEquals(body.max_completion_tokens, 4096, 'undocumented model keeps the fallback')
end

function TestProviders:test_minimax_forwards_reasoning_effort()
  -- MiniMax takes the thinking depth in `reasoning_effort`
  -- (low|medium|high|xhigh|max, default max), so the level is forwarded
  -- verbatim while `thinking.type` keeps its adaptive value.
  local _, _, body = do_request_with_effort('minimax', 'xhigh')
  lu.assertEquals(body.reasoning_effort, 'xhigh')
  lu.assertEquals(body.thinking.type, 'adaptive', 'thinking switch stays adaptive')
end

function TestProviders:test_minimax_omits_unset_reasoning_effort()
  -- '' means "no level chosen": the field must be omitted, not sent as an
  -- empty string, and the model keeps its own default depth (max).
  local _, _, body = do_request_with_effort('minimax', '')
  lu.assertNil(body.reasoning_effort, 'no level -> field omitted')
  lu.assertEquals(body.thinking.type, 'adaptive')
end

function TestProviders:test_minimax_default_effort_from_config()
  -- The shipped config default (high) is copied into a new session and
  -- reaches the request body.
  local _, _, body = do_request('minimax')
  lu.assertEquals(body.reasoning_effort, 'high')
end

function TestProviders:test_minimax_no_api_key()
  local saved = config.config.api_key.minimax
  config.config.api_key.minimax = nil
  tokens.reset()
  local provider = require('chat.providers.minimax')
  local jobid = provider.request({
    session = self.session_id,
    messages = { { role = 'user', content = 'x' } },
    on_stdout = function() end,
    on_stderr = function() end,
    on_exit = function() end,
  })
  lu.assertNil(jobid, 'no key -> no request started')
  config.config.api_key.minimax = saved
  tokens.reset()
end

function TestProviders:test_minimax_m_plan_uses_its_own_key()
  -- M Plan subscription keys are a separate key class: they draw on the
  -- subscription quota while `minimax` bills the account balance, so pooling
  -- the two into one rotation would spend whichever quota the round-robin
  -- happened to pick. Each provider must resolve its own api_key field.
  local _, j = do_request('minimax_m_plan')
  local cmd_str = table.concat(j.cmd, ' ')
  lu.assertStrContains(cmd_str, 'Bearer minimax_m_plan-test-key', false, 'M Plan key used')
  lu.assertNotStrContains(
    cmd_str,
    'Bearer minimax-test-key',
    'must never fall back to the pay-as-you-go minimax key'
  )
end

function TestProviders:test_minimax_m_plan_excludes_pay_as_you_go_only_model()
  -- `MiniMax-M4-Highspeed` is pay-as-you-go only: an M Plan subscription key
  -- fails on it, so it must not be offered as a choice for this provider.
  local provider = require('chat.providers.minimax_m_plan')
  local models = provider.available_models()
  lu.assertFalse(
    vim.tbl_contains(models, 'MiniMax-M4-Highspeed'),
    'Highspeed is pay-as-you-go only and cannot be listed under the M Plan provider'
  )
  lu.assertTrue(vim.tbl_contains(models, 'MiniMax-M4'), 'the flagship model is available')
end

function TestProviders:test_minimax_m_plan_no_api_key()
  local saved = config.config.api_key.minimax_m_plan
  config.config.api_key.minimax_m_plan = nil
  tokens.reset()
  local provider = require('chat.providers.minimax_m_plan')
  local jobid = provider.request({
    session = self.session_id,
    messages = { { role = 'user', content = 'x' } },
    on_stdout = function() end,
    on_stderr = function() end,
    on_exit = function() end,
  })
  lu.assertNil(jobid, 'no M Plan key -> no request started')
  config.config.api_key.minimax_m_plan = saved
  tokens.reset()
end

function TestProviders:test_minimax_m_plan_declares_a_display_name()
  -- The module name is a configuration key, not a label: the pill, picker row
  -- and API listing read "MiniMax M Plan" while everything that looks the
  -- provider up (`api_key`, quota, `/provider`) still uses `minimax_m_plan`.
  local provider = require('chat.providers.minimax_m_plan')
  local provider_list = require('chat.providers')
  lu.assertEquals('MiniMax M Plan', provider.display_name)
  lu.assertEquals('MiniMax M Plan', provider_list.display_name('minimax_m_plan'))
  lu.assertEquals(
    'MiniMax M Plan (minimax_m_plan)',
    provider_list.display_label('minimax_m_plan')
  )
end

function TestProviders:test_openai_forwards_effort_to_reasoning_models()
  -- `reasoning_effort` came with the reasoning line (o-series / gpt-5).
  local _, _, body = do_request_with_effort('openai', 'high', 'o3-mini')
  lu.assertEquals(body.reasoning_effort, 'high')
  lu.assertEquals(body.enable_thinking, true)
end

function TestProviders:test_openai_omits_effort_for_non_reasoning_models()
  -- gpt-4o / gpt-4-turbo / gpt-3.5-turbo answer an unknown argument with a 400,
  -- so the shipped default level must not be forwarded to them.
  local _, _, body = do_request_with_effort('openai', 'high', 'gpt-4o')
  lu.assertNil(body.reasoning_effort, 'non-reasoning model -> field omitted')
end

function TestProviders:test_openai_omits_unset_effort_for_reasoning_models()
  local _, _, body = do_request_with_effort('openai', '', 'o3-mini')
  lu.assertNil(body.reasoning_effort, 'no level -> field omitted')
end

----------------------------------------------------------------------- opencode

local OPENCODE_CATALOG = {
  opencode = 'https://opencode.ai/inference/v1/models',
  opencode_go = 'https://opencode.ai/inference/go/v1/models',
}

function TestProviders:test_opencode_catalog_url_and_auth()
  -- The catalog is public, but the key is still sent when one is configured,
  -- because a keyed response narrows the list to what that workspace can use.
  for mod, url in pairs(OPENCODE_CATALOG) do
    local provider = load_fresh(mod)
    local calls = {}
    fake_system(function(cmd)
      table.insert(calls, table.concat(cmd, ' '))
      return { code = 0, stdout = '{"data":[{"id":"m1"}]}' }
    end)
    provider.available_models()
    lu.assertEquals(#calls, 1, mod .. ' fetches the catalog once')
    lu.assertStrContains(calls[1], url, false, mod .. ' catalog endpoint')
    lu.assertStrContains(calls[1], 'Bearer ' .. mod .. '-test-key', false, mod .. ' catalog auth')
  end
end

function TestProviders:test_opencode_session_header()
  -- Console routes on (and caches prompts by) x-opencode-session, so every
  -- request and the catalog fetch must carry the session id.
  for _, mod in ipairs({ 'opencode', 'opencode_go' }) do
    local _, j = do_request(mod)
    local cmd_str = table.concat(j.cmd, '\n')
    lu.assertStrContains(cmd_str, 'x-opencode-session: ', false, mod .. ' session header')
    lu.assertStrContains(cmd_str, '-A', false, mod .. ' sends a user agent')
    lu.assertStrContains(cmd_str, 'chat.nvim', false, mod .. ' identifies as chat.nvim')
  end
end

function TestProviders:test_opencode_reasoning_effort_gated_on_catalog()
  -- The gateway rejects an unrecognised argument with a 400 for the whole
  -- request, and one endpoint serves both reasoning and plain models, so the
  -- level must follow the catalog's capabilities.reasoning.supported flag.
  for _, mod in ipairs({ 'opencode', 'opencode_go' }) do
    local provider = load_fresh(mod)
    fake_system(function()
      return {
        code = 0,
        stdout = '{"data":['
          .. '{"id":"reasoner","capabilities":{"reasoning":{"supported":true}}},'
          .. '{"id":"plain"}'
          .. ']}',
      }
    end)
    lu.assertEquals(provider.available_models(), { 'reasoner', 'plain' })

    local _, _, body = do_request_with_effort(mod, 'high', 'reasoner')
    lu.assertEquals(body.reasoning_effort, 'high', mod .. ' reasoning model -> forwarded')

    _, _, body = do_request_with_effort(mod, 'high', 'plain')
    lu.assertNil(body.reasoning_effort, mod .. ' plain model -> field omitted')
  end
end

function TestProviders:test_opencode_omits_effort_before_catalog_loads()
  -- With no catalog yet nothing matches, so the field is omitted and the model
  -- keeps its own default depth - the safe direction on an unknown model.
  for _, mod in ipairs({ 'opencode', 'opencode_go' }) do
    load_fresh(mod)
    local _, _, body = do_request_with_effort(mod, 'high', 'any-model')
    lu.assertNil(body.reasoning_effort, mod .. ' no catalog -> field omitted')
  end
end

function TestProviders:test_opencode_omits_unset_effort()
  for _, mod in ipairs({ 'opencode', 'opencode_go' }) do
    local provider = load_fresh(mod)
    fake_system(function()
      return {
        code = 0,
        stdout = '{"data":[{"id":"reasoner","capabilities":{"reasoning":{"supported":true}}}]}',
      }
    end)
    provider.available_models()
    local _, _, body = do_request_with_effort(mod, '', 'reasoner')
    lu.assertNil(body.reasoning_effort, mod .. ' no level -> field omitted')
  end
end

function TestProviders:test_opencode_available_models_async()
  -- available_models() is called from the main loop (prompt window, HTTP
  -- route), so it must return while the fetch is still in flight.
  for _, mod in ipairs({ 'opencode', 'opencode_go' }) do
    local provider = load_fresh(mod)
    local state = pending_system()
    lu.assertEquals(provider.available_models(), {}, mod .. ' empty while loading')
    lu.assertEquals(state.calls, 1, mod .. ' one background fetch')

    state:respond({ code = 0, stdout = '{"data":[{"id":"a"},{"id":"b"}]}' })
    lu.assertEquals(provider.available_models(), { 'a', 'b' }, mod .. ' filled after response')
    lu.assertEquals(state.calls, 1, mod .. ' replays the cache')
  end
end

function TestProviders:test_opencode_available_models_failure_retries()
  -- A failed catalog fetch must clear the in-flight guard, otherwise a gateway
  -- that becomes reachable later would never be discovered.
  for _, mod in ipairs({ 'opencode', 'opencode_go' }) do
    local provider = load_fresh(mod)
    local state = pending_system()
    lu.assertEquals(provider.available_models(), {}, mod .. ' empty while loading')

    state:respond({ code = 7, stdout = '' })
    lu.assertEquals(provider.available_models(), {}, mod .. ' failure -> empty')
    lu.assertEquals(state.calls, 2, mod .. ' retries after a failure')
  end
end

function TestProviders:test_opencode_available_models_invalid_json()
  for _, mod in ipairs({ 'opencode', 'opencode_go' }) do
    local provider = load_fresh(mod)
    local state = pending_system()
    provider.available_models()
    state:respond({ code = 0, stdout = 'not json{{{' })
    lu.assertEquals(provider.available_models(), {}, mod .. ' invalid JSON tolerated')
  end
end

function TestProviders:test_opencode_streams_usage()
  -- Chat Completions only reports cost and usage on the final chunk, which the
  -- gateway only sends when stream_options.include_usage is set.
  for _, mod in ipairs({ 'opencode', 'opencode_go' }) do
    local _, j, body = do_request(mod)
    lu.assertEquals(body.stream_options.include_usage, true, mod .. ' include_usage')
    lu.assertStrContains(table.concat(j.cmd, ' '), '-N', false, mod .. ' unbuffered streaming')
  end
end

function TestProviders:test_opencode_no_api_key()
  -- Go and Console are separate fields: a Console key must not be reused for
  -- Go (it would spend the wrong quota), so each needs its own entry.
  for _, mod in ipairs({ 'opencode', 'opencode_go' }) do
    local saved = config.config.api_key[mod]
    config.config.api_key[mod] = nil
    tokens.reset()
    local provider = require('chat.providers.' .. mod)
    local jobid = provider.request({
      session = self.session_id,
      messages = { { role = 'user', content = 'x' } },
      on_stdout = function() end,
      on_stderr = function() end,
      on_exit = function() end,
    })
    lu.assertNil(jobid, mod .. ' no key -> no request started')
    config.config.api_key[mod] = saved
    tokens.reset()
  end
end

function TestProviders:test_yuanjing_chat_template_kwargs()
  local _, _, body = do_request('yuanjing')
  lu.assertEquals(body.chat_template_kwargs.enable_thinking, true)
end

function TestProviders:test_enable_thinking_providers()
  for _, mod in ipairs({
    'aliyuncs',
    'baidu',
    'bigmodel',
    'longcat',
    'openai',
    'qwen',
    'siliconflow',
    'tencent',
    'volcengine',
    'aliyuncs_coding_plan',
  }) do
    local _, _, body = do_request(mod)
    lu.assertEquals(body.enable_thinking, true, mod .. ' enable_thinking')
  end
end

function TestProviders:test_thinking_type_providers()
  for _, mod in ipairs({
    'bigmodel_coding_plan',
    'cherryin',
    'deepseek',
    'moonshot',
    'volcengine_coding_plan',
    'xiaomi',
    'xiaomi_token_plan',
  }) do
    local _, _, body = do_request(mod)
    lu.assertEquals(body.thinking.type, 'enabled', mod .. ' thinking.type')
  end
end

function TestProviders:test_request_callbacks_wired()
  local stdout_hit, stderr_hit, exit_hit = false, false, false
  local provider = require('chat.providers.deepseek')
  local jobid = provider.request({
    session = self.session_id,
    messages = { { role = 'user', content = 'x' } },
    on_stdout = function()
      stdout_hit = true
    end,
    on_stderr = function()
      stderr_hit = true
    end,
    on_exit = function()
      exit_hit = true
    end,
  })
  job.emit_stdout(jobid, 'line')
  job.emit_stderr(jobid, 'err')
  job.emit_exit(jobid, 0)
  lu.assertTrue(stdout_hit and stderr_hit and exit_hit, 'callbacks wired to job opts')
end

function TestProviders:test_gemini_tools_in_body()
  local _, _, body = do_request('gemini')
  lu.assertNotNil(body.tools, 'gemini converts available tools')
end

------------------------------------------------------------------ multi-token

function TestProviders:test_multi_key_rotation()
  -- api_key as a list: consecutive requests rotate through the keys
  local saved = config.config.api_key.deepseek
  config.config.api_key.deepseek = { 'deepseek-key-1', 'deepseek-key-2' }
  tokens.reset()

  local _, j1 = do_request('deepseek')
  lu.assertStrContains(table.concat(j1.cmd, ' '), 'Bearer deepseek-key-1', false, 'first key used first')
  local _, j2 = do_request('deepseek')
  lu.assertStrContains(table.concat(j2.cmd, ' '), 'Bearer deepseek-key-2', false, 'second key used next')
  local _, j3 = do_request('deepseek')
  lu.assertStrContains(table.concat(j3.cmd, ' '), 'Bearer deepseek-key-1', false, 'rotation wraps around')

  config.config.api_key.deepseek = saved
  tokens.reset()
end

function TestProviders:test_multi_key_failover_on_rate_limit()
  -- A rate-limited key is skipped on the next request
  local saved = config.config.api_key.deepseek
  config.config.api_key.deepseek = { 'deepseek-key-1', 'deepseek-key-2' }
  tokens.reset()

  local jobid, j1 = do_request('deepseek')
  lu.assertStrContains(table.concat(j1.cmd, ' '), 'Bearer deepseek-key-1')

  -- Simulate a 429 error for the job (as protocol error handlers do)
  tokens.report_error(jobid, 429, 'rate limit reached')

  local _, j2 = do_request('deepseek')
  lu.assertStrContains(
    table.concat(j2.cmd, ' '),
    'Bearer deepseek-key-2',
    false,
    'rotate away from the limited key'
  )

  config.config.api_key.deepseek = saved
  tokens.reset()
end

function TestProviders:test_request_returns_nil_without_api_key()
  local saved = config.config.api_key.deepseek
  config.config.api_key.deepseek = nil
  tokens.reset()
  local provider = require('chat.providers.deepseek')
  local jobid = provider.request({
    session = self.session_id,
    messages = { { role = 'user', content = 'x' } },
    on_stdout = function() end,
    on_stderr = function() end,
    on_exit = function() end,
  })
  lu.assertNil(jobid, 'no api key -> no request started')
  config.config.api_key.deepseek = saved
  tokens.reset()
end

-- display name ----------------------------------------------------------------
-- `display_name` is a rendering-only field: it decorates the pill, the picker
-- row, the HTTP listing and the text receipts, while the module name stays the
-- key in sessions, `api_key`, key rotation, quota snapshots and `/provider`.

local function preload_provider(name, module)
  package.preload['chat.providers.' .. name] = function()
    return module
  end
  package.loaded['chat.providers.' .. name] = nil
end

local function unload_provider(name)
  package.preload['chat.providers.' .. name] = nil
  package.loaded['chat.providers.' .. name] = nil
end

function TestProviders:test_display_name_prefers_the_declared_field()
  local provider_list = require('chat.providers')
  preload_provider('named_fake', { display_name = 'Named Fake' })
  lu.assertEquals('Named Fake', provider_list.display_name('named_fake'))
  unload_provider('named_fake')
end

function TestProviders:test_display_name_trims_the_declared_field()
  local provider_list = require('chat.providers')
  preload_provider('padded_fake', { display_name = '  Padded Fake  ' })
  lu.assertEquals('Padded Fake', provider_list.display_name('padded_fake'))
  unload_provider('padded_fake')
end

function TestProviders:test_display_name_falls_back_to_the_module_name()
  local provider_list = require('chat.providers')
  preload_provider('nameless_fake', { available_models = function() return {} end })
  lu.assertEquals('nameless_fake', provider_list.display_name('nameless_fake'))
  unload_provider('nameless_fake')
end

function TestProviders:test_display_name_falls_back_on_a_blank_or_broken_field()
  local provider_list = require('chat.providers')
  preload_provider('blank_fake', { display_name = '   ' })
  lu.assertEquals('blank_fake', provider_list.display_name('blank_fake'))
  unload_provider('blank_fake')

  preload_provider('numeric_fake', { display_name = 42 })
  lu.assertEquals('numeric_fake', provider_list.display_name('numeric_fake'))
  unload_provider('numeric_fake')

  -- A provider module that raises on load must not take a rendering path down.
  package.preload['chat.providers.broken_fake'] = function()
    error('boom')
  end
  package.loaded['chat.providers.broken_fake'] = nil
  lu.assertEquals('broken_fake', provider_list.display_name('broken_fake'))
  unload_provider('broken_fake')
end

function TestProviders:test_display_name_of_a_missing_or_blank_name()
  local provider_list = require('chat.providers')
  -- A module that does not exist still has a readable name: the module name
  -- itself. A rendering path must never lose a pill to an unresolvable
  -- provider, so only a blank or non-string input yields nil.
  lu.assertEquals(
    'no-such-provider-module',
    provider_list.display_name('no-such-provider-module')
  )
  lu.assertNil(provider_list.display_name(''))
  lu.assertNil(provider_list.display_name(nil))
  lu.assertNil(provider_list.display_name(123))
end

function TestProviders:test_display_label_adds_the_module_name_in_parentheses()
  -- The value has to survive the decoration: a receipt reading
  -- "Named Fake (named_fake)" can be pasted straight back into `/provider`.
  local provider_list = require('chat.providers')
  preload_provider('named_fake', { display_name = 'Named Fake' })
  lu.assertEquals('Named Fake (named_fake)', provider_list.display_label('named_fake'))
  unload_provider('named_fake')

  preload_provider('nameless_fake', {})
  lu.assertEquals('nameless_fake', provider_list.display_label('nameless_fake'))
  unload_provider('nameless_fake')

  lu.assertNil(provider_list.display_label(''))
  lu.assertNil(provider_list.display_label(nil))
end

function TestProviders:test_display_name_never_changes_the_provider_listing()
  -- The listing stays module names: they are the values a session stores and
  -- the arguments `/provider` validates against.
  local provider_list = require('chat.providers')
  for _, name in ipairs(provider_list.list()) do
    lu.assertEquals('string', type(name))
    lu.assertNotStrContains(name, ' ')
  end
end

function TestProviders:test_multi_key_gemini_url_rotation()
  -- gemini puts the key in the URL; arrays must rotate there too
  local saved = config.config.api_key.gemini
  config.config.api_key.gemini = { 'gemini-key-1', 'gemini-key-2' }
  tokens.reset()

  local _, j1 = do_request('gemini')
  lu.assertStrContains(table.concat(j1.cmd, ' '), 'key=gemini-key-1')
  local _, j2 = do_request('gemini')
  lu.assertStrContains(table.concat(j2.cmd, ' '), 'key=gemini-key-2')

  config.config.api_key.gemini = saved
  tokens.reset()
end

function TestProviders:test_multi_key_anthropic_header_rotation()
  -- anthropic providers put the key in the x-api-key header
  local saved = config.config.api_key.anthropic
  config.config.api_key.anthropic = { 'anthropic-key-1', 'anthropic-key-2' }
  tokens.reset()

  local _, j1 = do_request('anthropic')
  lu.assertStrContains(table.concat(j1.cmd, ' '), 'x-api-key: anthropic-key-1')
  local _, j2 = do_request('anthropic')
  lu.assertStrContains(table.concat(j2.cmd, ' '), 'x-api-key: anthropic-key-2')

  config.config.api_key.anthropic = saved
  tokens.reset()
end

return TestProviders

