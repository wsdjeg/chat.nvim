local M = {}

-- Display name only: see `chat.providers.display_name`.
M.display_name = 'OpenAI'

local available_models = {}

local systemObj

local job = require('job')
local curl = require('chat.curl')
local sessions = require('chat.sessions')
local tokens = require('chat.tokens')
local util = require('chat.util')

--- Models that accept `reasoning_effort`.
---
--- OpenAI introduced the field with the reasoning line (o-series and gpt-5).
--- Every other model answers an unrecognised argument with a 400 instead of
--- ignoring it, so gpt-4o / gpt-4-turbo / gpt-3.5-turbo would break the whole
--- request as soon as a level is set.
---@param model string|nil Session model name
---@return boolean
local function supports_reasoning_effort(model)
  if type(model) ~= 'string' then
    return false
  end
  return model:match('^o[1-9]') ~= nil
    or model:match('^gpt%-5') ~= nil
    or model:match('^gpt%-o[1-9]') ~= nil
end

function M.available_models()
  if #available_models == 0 and not systemObj then
    local api_key = tokens.next('openai')
    if api_key then
      local cmd = curl.build_request({
        url = 'https://api.openai.com/v1/models',
        headers = {
          'Content-Type: application/json',
          'Authorization: Bearer ' .. api_key,
        },
      })
      systemObj = vim.system(cmd, { text = true }, function(out)
        if out.code == 0 then
          local ok, result = pcall(vim.json.decode, out.stdout)
          if ok and type(result) == 'table' and type(result.data) == 'table' then
            for _, model in ipairs(result.data) do
              if model.id then
                table.insert(available_models, model.id)
              end
            end
          end
        end
      end)
    end
  end
  return available_models
end

function M.request(opt)
  local api_key, key_index = tokens.next('openai')
  if not api_key then
    return nil
  end

  local model = sessions.get_session_model(opt.session)

  local body = {
    model = model,
    messages = opt.messages,
    enable_thinking = true,
    stream = true,
    stream_options = { include_usage = true },
    tools = require('chat.tools').request_tools(opt.session),
  }

  -- Forwarded only for the models that document it: `''` (no level set) omits
  -- the field and leaves the model on its own default depth.
  if supports_reasoning_effort(model) then
    util.set_reasoning_effort(body, sessions.get_session_reasoning_effort(opt.session))
  end

  local encoded_body = vim.json.encode(body)

  local cmd = curl.build_request({
    url = 'https://api.openai.com/v1/chat/completions',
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
  tokens.bind(jobid, 'openai', key_index)
  job.send(jobid, encoded_body)
  job.send(jobid, nil)
  sessions.set_session_jobid(opt.session, jobid)

  return jobid
end

return M

