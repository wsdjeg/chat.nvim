local M = {}

local job = require('job')
local curl = require('chat.curl')
local sessions = require('chat.sessions')
local tokens = require('chat.tokens')
local util = require('chat.util')

-- Output ceiling per model. GLM-5.4 / GLM-5.3 / GLM-5.3-Flash all cap at 128K
-- output; anything unknown falls back to a conservative default.
local model_max_tokens = {
  ['glm-5.4'] = 128000,
  ['glm-5.3'] = 128000,
  ['glm-5.3-flash'] = 128000,
}

local function get_max_tokens(model)
  return model_max_tokens[model] or 4096
end

function M.available_models()
  return {
    'glm-5.4',
    'glm-5.3',
    'glm-5.3-flash',
  }
end

function M.request(opt)
  -- Coding-plan keys are a separate class from standard API keys on the
  -- BigModel console, so they get their own `api_key` field.
  local api_key, key_index = tokens.next('bigmodel_coding_plan')
  if not api_key then
    return nil
  end

  local model = sessions.get_session_model(opt.session)
  local effort = sessions.get_session_reasoning_effort(opt.session)

  local body = {
    model = model,
    messages = opt.messages,
    -- GLM-5.3 / GLM-5.4 reject `thinking.type = 'disabled'`, so the switch
    -- stays on and the depth is chosen through `reasoning_effort` instead.
    thinking = {
      type = 'enabled',
    },
    stream = true,
    tool_stream = true,
    max_tokens = get_max_tokens(model),
    stream_options = { include_usage = true },
    tools = require('chat.tools').request_tools(opt.session),
  }

  -- `reasoning_effort` is the thinking-depth knob (low|high|max, default max).
  -- `''` (no level set) omits the field so the model keeps its own default.
  util.set_reasoning_effort(body, effort)

  local encoded_body = util.encode_json_body(body, 'bigmodel_coding_plan')

  local cmd = curl.build_request({
    -- Coding-plan endpoint: using the standard `/api/paas/v4` path would
    -- bill the account balance instead of the subscription quota.
    url = 'https://open.bigmodel.cn/api/coding/paas/v4/chat/completions',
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
  tokens.bind(jobid, 'bigmodel_coding_plan', key_index)
  job.send(jobid, encoded_body)
  job.send(jobid, nil)
  sessions.set_session_jobid(opt.session, jobid)

  return jobid
end

return M

