local M = {}

-- Display name only: see `chat.providers.display_name`.
M.display_name = 'Volcengine'

local job = require('job')
local curl = require('chat.curl')
local sessions = require('chat.sessions')
local tokens = require('chat.tokens')
local util = require('chat.util')

function M.available_models()
  return {
    'doubao-seed-2-0-code-preview-260215',
    'doubao-seed-2-0-mini-260215',
    'doubao-seed-2-0-lite-260215',
    'doubao-seed-2-0-pro-260215',
    'deepseek-v3-2-251201',
    'glm-4-7-251222',
  }
end

function M.request(opt)
  local api_key, key_index = tokens.next('volcengine')
  if not api_key then
    return nil
  end

  local body = {
    model = sessions.get_session_model(opt.session),
    messages = opt.messages,
    enable_thinking = true,
    stream = true,
    stream_options = { include_usage = true },
    tools = require('chat.tools').request_tools(opt.session),
  }

  -- Same Ark Chat API as `volcengine_coding_plan`, where `reasoning_effort` is
  -- the thinking-depth knob. `''` (no level set) omits the field so the model
  -- keeps its own default depth instead of receiving an empty value.
  util.set_reasoning_effort(body, sessions.get_session_reasoning_effort(opt.session))

  local encoded_body = vim.json.encode(body)

  local cmd = curl.build_request({
    url = 'https://ark.cn-beijing.volces.com/api/v3/chat/completions',
    method = 'POST',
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
  tokens.bind(jobid, 'volcengine', key_index)
  job.send(jobid, encoded_body)
  job.send(jobid, nil)
  sessions.set_session_jobid(opt.session, jobid)

  return jobid
end

return M

