local M = {}

-- Display name only: see `chat.providers.display_name`.
M.display_name = 'Claude'

local job = require('job')
local curl = require('chat.curl')
local sessions = require('chat.sessions')
local tokens = require('chat.tokens')

-- Use Anthropic protocol
M.protocol = 'anthropic'

function M.available_models()
  return {
    'claude-3-5-sonnet-20241022',
    'claude-3-5-haiku-20241022',
    'claude-3-opus-20240229',
    'claude-3-sonnet-20240229',
    'claude-3-haiku-20240307',
  }
end

function M.request(opt)
  local api_key, key_index = tokens.next('anthropic')
  if not api_key then
    return nil
  end

  local system_prompt, anthropic_messages = require('chat.protocol.anthropic').convert_message(opt.messages, opt.session)

  -- Build request body
  local body = {
    model = sessions.get_session_model(opt.session),
    messages = anthropic_messages,
    max_tokens = 4096,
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

  local body_json = vim.json.encode(body)

  local cmd = curl.build_request({
    url = 'https://api.anthropic.com/v1/messages',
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
  tokens.bind(jobid, 'anthropic', key_index)
  job.send(jobid, body_json)
  -- Close stdin so curl sees EOF and sends the request; without it curl
  -- keeps waiting for more body data and the request never completes.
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

