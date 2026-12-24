local M = {}

-- Display name only: see `chat.providers.display_name`.
M.display_name = 'Bailian Coding Plan (Anthropic)'

local job = require('job')
local curl = require('chat.curl')
local sessions = require('chat.sessions')
local tokens = require('chat.tokens')
local util = require('chat.util')

-- Use Anthropic protocol
M.protocol = 'anthropic'

function M.available_models()
  return {
    'qwen3.5-plus',
    'kimi-k2.5',
    'glm-5',
    'MiniMax-M2.5',
    'qwen3-max-2026-01-23',
    'qwen3-coder-next',
    'qwen3-coder-plus',
    'glm-4.7',
  }
end

function M.request(opt)
  local api_key, key_index = tokens.next('aliyuncs_coding_plan')
  if not api_key then
    return nil
  end

  local system_prompt, anthropic_messages = require('chat.protocol.anthropic').convert_message(opt.messages, opt.session)

  -- Build request body
  local body = {
    model = sessions.get_session_model(opt.session),
    messages = anthropic_messages,
    max_tokens = 4096,
    thinking = { type = 'enabled' },
    stream = true,
  }

  if system_prompt then
    body.system = system_prompt
  end

  -- Add tools if available
  local tools = require('chat.tools').request_tools(opt.session)
  if tools and #tools > 0 then
    body.tools = M._convert_tools(tools)
  end

  local body_json = util.encode_json_body(body, 'aliyuncs_coding_plan_anthropic')

  local cmd = curl.build_request({
    url = 'https://coding.dashscope.aliyuncs.com/apps/anthropic/v1/messages',
    method = 'POST',
    headers = {
      'Content-Type: application/json',
      'x-api-key: ' .. api_key,
      'anthropic-version: 2023-06-01',
    },
    stdin_body = true,
  })

  local jobid = job.start(cmd, {
    on_stdout = opt.on_stdout,
    on_stderr = opt.on_stderr,
    on_exit = opt.on_exit,
  })
  tokens.bind(jobid, 'aliyuncs_coding_plan', key_index)
  job.send(jobid, body_json)
  job.send(jobid, nil)
  sessions.set_session_jobid(opt.session, jobid)

  return jobid
end

-- Convert OpenAI tools format to Anthropic format
function M._convert_tools(tools)
  local anthropic_tools = {}
  for _, tool in ipairs(tools) do
    if tool.type == 'function' then
      table.insert(anthropic_tools, {
        name = tool['function'].name,
        description = tool['function'].description,
        input_schema = tool['function'].parameters,
      })
    end
  end
  return anthropic_tools
end

return M

