local M = {}

-- Display name only: see `chat.providers.display_name`.
M.display_name = 'CherryIN'

local available_models = {}

local systemObj

local job = require('job')
local curl = require('chat.curl')
local sessions = require('chat.sessions')
local tokens = require('chat.tokens')

function M.available_models()
  if #available_models == 0 and not systemObj then
    local api_key = tokens.next('cherryin')
    if api_key then
      local cmd = curl.build_request({
        url = 'https://open.cherryin.ai/v1beta/models',
        headers = {
          'Content-Type: application/json',
          'Authorization: Bearer ' .. api_key,
        },
      })
      systemObj = vim.system(cmd, { text = true }, function(out)
        if out.code == 0 then
          local ok, result = pcall(vim.json.decode, out.stdout)
          if ok and type(result) == 'table' and type(result.models) == 'table' then
            for _, model in ipairs(result.models) do
              if model.name then
                table.insert(available_models, model.name)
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
  local api_key, key_index = tokens.next('cherryin')
  if not api_key then
    return nil
  end

  local body = vim.json.encode({
    model = sessions.get_session_model(opt.session),
    messages = opt.messages,
    thinking = {
      type = 'enabled',
    },
    stream = true,
    stream_options = { include_usage = true },
    tools = require('chat.tools').request_tools(opt.session),
  })

  local cmd = curl.build_request({
    url = 'https://open.cherryin.ai/v1/chat/completions',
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
  tokens.bind(jobid, 'cherryin', key_index)
  job.send(jobid, body)
  job.send(jobid, nil)
  sessions.set_session_jobid(opt.session, jobid)

  return jobid
end

return M

