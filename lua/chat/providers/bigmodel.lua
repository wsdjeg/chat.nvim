local M = {}

-- Display name only: see `chat.providers.display_name`.
M.display_name = 'BigModel'

local job = require('job')
local curl = require('chat.curl')
local sessions = require('chat.sessions')
local tokens = require('chat.tokens')

-- Output ceiling per model, taken from the `max_tokens` table in the BigModel
-- parameter reference (docs.bigmodel.cn/cn/guide/start/concept-param): GLM-5 /
-- GLM-4.7 / GLM-4.6 cap at 131072 and GLM-4.5 at 98304. `glm-4.7-flash` has no
-- entry in that table, so it and anything unknown fall back to a conservative
-- default instead of guessing.
local model_max_tokens = {
  ['glm-5'] = 131072,
  ['glm-4.7'] = 131072,
  ['glm-4.6'] = 131072,
  ['glm-4.5'] = 98304,
}

local function get_max_tokens(model)
  return model_max_tokens[model] or 4096
end

function M.available_models()
  return {
    'glm-4.7-flash',
    'glm-5',
    'glm-4.7',
    'glm-4.6',
    'glm-4.5',
  }
end

function M.request(opt)
  local api_key, key_index = tokens.next('bigmodel')
  if not api_key then
    return nil
  end

  local model = sessions.get_session_model(opt.session)

  local body = vim.json.encode({
    model = model,
    messages = opt.messages,
    enable_thinking = true,
    stream = true,
    stream_options = { include_usage = true },
    max_tokens = get_max_tokens(model),
    tools = require('chat.tools').request_tools(opt.session),
  })

  local cmd = curl.build_request({
    url = 'https://open.bigmodel.cn/api/paas/v4/chat/completions',
    method = 'POST',
    -- Unbuffered + nodelay so the SSE fragments land as they arrive instead of
    -- being coalesced into one chunk, which makes long answers visibly stall.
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
  tokens.bind(jobid, 'bigmodel', key_index)
  job.send(jobid, body)
  job.send(jobid, nil)
  sessions.set_session_jobid(opt.session, jobid)

  return jobid
end

return M

