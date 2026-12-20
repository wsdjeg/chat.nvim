-- lua/chat/providers/opencode.lua
-- OpenCode Console (pay-as-you-go) - https://opencode.ai/docs/console/models/
--
-- Console is an AI gateway: the same models are served over OpenAI Chat
-- Completions, OpenAI Responses, Anthropic Messages and Gemini, and the
-- gateway translates whatever a model does not speak natively. Providers stay
-- one-per-endpoint in chat.nvim, so only Chat Completions is used here -
-- chat.protocol.openai already parses the `reasoning_content` the gateway
-- streams back, so a Responses- or Messages-native model still shows its
-- thinking.
--
-- Go is the same gateway on a different base URL; see opencode_go.lua.
local M = {}

-- Display name only: see `chat.providers.display_name`.
M.display_name = 'OpenCode'

local PROVIDER = 'opencode'
local BASE = 'https://opencode.ai/inference'

local job = require('job')
local curl = require('chat.curl')
local sessions = require('chat.sessions')
local tokens = require('chat.tokens')
local util = require('chat.util')

-- Model ids, filled in by the background fetch below. Module level so later
-- calls replay the cache instead of spawning a second curl for the same data.
local available_models = {}

-- Ids whose catalog entry declares `capabilities.reasoning.supported`.
-- `reasoning_effort` is forwarded only for those: the gateway answers an
-- unrecognised argument with a 400 for the whole request instead of ignoring
-- it, and the catalog mixes reasoning and plain models under one endpoint.
local reasoning_models = {}

-- True while a fetch is in flight. Guards against spawning one curl per
-- caller: the /model picker and the HTTP GET /providers route can both ask
-- during the same tick, before the first response has arrived.
local fetching = false

--- Request headers.
---
--- `x-opencode-session` is what the gateway routes with and what it keys its
--- prompt cache on, so it goes with the catalog fetch and with every request.
--- @param api_key string|nil Bearer token, omitted for the public catalog
--- @param session string|nil Chat session used as the routing key
--- @return string[]
local function headers(api_key, session)
  local h = { 'Content-Type: application/json' }
  if api_key then
    table.insert(h, 'Authorization: Bearer ' .. api_key)
  end
  if session then
    table.insert(h, 'x-opencode-session: ' .. tostring(session))
  end
  return h
end

--- Fetch the model catalog, once, in the background.
---
--- The public list answers without a key, so the first call - typically from
--- the picker, before a key is known to be usable - still populates the cache.
--- `get_token` only peeks at the first key: pulling the catalog must not
--- consume a rotation slot that a real request needs.
---
--- Deliberately asynchronous. `available_models()` is reached from the prompt
--- window and from the HTTP GET /providers handler, both on the main loop,
--- where `:wait()` would freeze the editor for as long as the gateway took to
--- answer. Callers treat an empty list as "still loading" (see
--- chat.providers.available_models) and redraw once the models arrive.
local function fetch_models()
  if #available_models > 0 or fetching then
    return
  end
  fetching = true

  local cmd = curl.build_request({
    url = BASE .. '/v1/models',
    headers = headers(tokens.get_token(PROVIDER, 1)),
  })

  vim.system(cmd, { text = true }, function(out)
    -- Clear the flag first: a failure must not wedge the guard, otherwise a
    -- catalog that becomes reachable later would never be discovered.
    fetching = false

    if out.code ~= 0 then
      return
    end

    local ok, data = pcall(vim.json.decode, out.stdout)
    if not ok or type(data) ~= 'table' or type(data.data) ~= 'table' then
      return
    end

    for _, model in ipairs(data.data) do
      if model.id then
        table.insert(available_models, model.id)
        local caps = model.capabilities and model.capabilities.reasoning
        if type(caps) == 'table' and caps.supported then
          reasoning_models[model.id] = true
        end
      end
    end
  end)
end

--- Models of the gateway, or an empty table while loading.
--- @return string[] Model names, empty while loading
function M.available_models()
  fetch_models()
  return available_models
end

function M.request(opt)
  local api_key, key_index = tokens.next(PROVIDER)
  if not api_key then
    return nil
  end

  local model = sessions.get_session_model(opt.session)

  local body = {
    model = model,
    messages = opt.messages,
    stream = true,
    stream_options = { include_usage = true },
    tools = require('chat.tools').request_tools(opt.session),
  }

  -- Gated on the catalog: forwarding the level to a model without reasoning
  -- support is a 400 from the gateway, not a no-op. Before the fetch has
  -- finished nothing matches, so the field is omitted and the model keeps its
  -- own default depth - the safe direction.
  if reasoning_models[model] then
    util.set_reasoning_effort(body, sessions.get_session_reasoning_effort(opt.session))
  end

  local encoded_body = util.encode_json_body(body, PROVIDER)

  local cmd = curl.build_request({
    url = BASE .. '/openai/v1/chat/completions',
    method = 'POST',
    -- Console asks clients to identify themselves instead of sending a
    -- generic HTTP-library agent.
    user_agent = 'chat.nvim',
    no_buffer = true,
    tcp_nodelay = true,
    connect_timeout = 10,
    max_time = 300,
    -- Pin HTTP/1.1: the gateway sits behind a proxy that resets long-lived
    -- h2 streams mid-response (curl exit code 92), losing a whole turn.
    -- The SSE response gains nothing from multiplexing, so 1.1 is safe.
    http_version = '1.1',
    headers = headers(api_key, opt.session),
    stdin_body = true,
  })

  local jobid = job.start(cmd, {
    on_stdout = opt.on_stdout,
    on_stderr = opt.on_stderr,
    on_exit = opt.on_exit,
  })
  tokens.bind(jobid, PROVIDER, key_index)
  job.send(jobid, encoded_body)
  job.send(jobid, nil)
  sessions.set_session_jobid(opt.session, jobid)

  return jobid
end

return M

