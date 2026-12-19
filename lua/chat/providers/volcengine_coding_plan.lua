local M = {}

-- Display name only: see `chat.providers.display_name`.
M.display_name = 'Volcengine Coding Plan'

local job = require('job')
local curl = require('chat.curl')
local sessions = require('chat.sessions')
local tokens = require('chat.tokens')
local util = require('chat.util')

-- Output ceiling per model, taken from the plan's model listing (each entry
-- publishes its own max output). Every selectable id is listed here, so the
-- fallback below only covers ids the plan adds later.
local model_max_tokens = {
  -- Doubao
  ['doubao-seed-evolving'] = 256 * 1024,
  ['doubao-seed-2.1-pro'] = 256 * 1024,
  ['doubao-seed-2.1-lite'] = 256 * 1024,
  ['doubao-seed-2.0-mini'] = 128 * 1024,
  -- GLM
  ['glm-5.4'] = 128000,
  ['glm-5.3'] = 128000,
  ['glm-5.3-flash'] = 128000,
  -- DeepSeek
  ['deepseek-v4-flash'] = 384 * 1024,
  ['deepseek-v4-pro'] = 384 * 1024,
  ['deepseek-v4.1-flash'] = 384 * 1024,
  ['deepseek-v4.1-flash-1214'] = 384 * 1024,
  -- The economy tier runs the same weights as the standard V4.1 Flash and is
  -- only slower to generate, so it keeps the same output ceiling.
  ['deepseek-v4.1-flash-economy'] = 384 * 1024,
  -- Kimi
  ['kimi-k3.1-pro'] = 1024 * 1024,
}

local function get_max_tokens(model)
  return model_max_tokens[model] or 4096
end

function M.available_models()
  return {
    -- Doubao
    'doubao-seed-evolving',
    'doubao-seed-2.1-pro',
    'doubao-seed-2.1-lite',
    'doubao-seed-2.0-mini',
    -- GLM
    'glm-5.4',
    'glm-5.3',
    'glm-5.3-flash',
    -- DeepSeek
    'deepseek-v4.1-flash',
    'deepseek-v4.1-flash-economy',
    'deepseek-v4.1-flash-1214',
    'deepseek-v4-flash',
    'deepseek-v4-pro',
    -- Kimi
    'kimi-k3.1-pro',
  }
end

function M.request(opt)
  local api_key, key_index = tokens.next('volcengine_coding_plan')
  if not api_key then
    return nil
  end

  local model = sessions.get_session_model(opt.session)
  local effort = sessions.get_session_reasoning_effort(opt.session)

  local body = {
    model = model,
    messages = opt.messages,
    -- Some coding-plan models (glm-5.3-flash) no longer accept
    -- `thinking.type = 'disabled'`, so the switch stays on and the depth is
    -- controlled through `reasoning_effort` instead.
    thinking = {
      type = 'enabled',
    },
    stream = true,
    tool_stream = true,
    max_tokens = get_max_tokens(model),
    stream_options = { include_usage = true },
    tools = require('chat.tools').request_tools(opt.session),
  }

  -- `reasoning_effort` is the Chat API knob for thinking depth. `''` (no level
  -- set) omits the field and leaves the model on its own default, which is
  -- `high` for Doubao, `medium` for the older 2.0 models and `max` for GLM.
  if type(effort) == 'string' and effort ~= '' then
    body.reasoning_effort = effort
  end

  local encoded_body = util.encode_json_body(body, 'volcengine_coding_plan')

  local cmd = curl.build_request({
    url = 'https://ark.cn-beijing.volces.com/api/coding/v3/chat/completions',
    method = 'POST',
    no_buffer = true,
    tcp_nodelay = true,
    connect_timeout = 10,
    max_time = 300,
    headers = {
      'Content-Type: application/json',
      'Authorization: Bearer ' .. api_key,
    },
    stdin_body = true,
  })

  local jobid = job.start(cmd, {
    on_stdout = opt.on_stdout,
    on_stderr = opt.on_stderr,
    on_exit = opt.on_exit,
  })
  tokens.bind(jobid, 'volcengine_coding_plan', key_index)
  job.send(jobid, encoded_body)
  job.send(jobid, nil)
  sessions.set_session_jobid(opt.session, jobid)

  return jobid
end

return M

