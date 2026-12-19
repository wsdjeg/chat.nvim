local M = {}

-- Display name only: see `chat.providers.display_name`.
M.display_name = 'Moonshot'

local available_models = {}

local systemObj

local job = require('job')
local curl = require('chat.curl')
local sessions = require('chat.sessions')
local tokens = require('chat.tokens')

function M.available_models()
  if #available_models == 0 and not systemObj then
    local api_key = tokens.next('moonshot')
    if api_key then
      local cmd = curl.build_request({
        url = 'https://api.moonshot.cn/v1/models',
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
  local api_key, key_index = tokens.next('moonshot')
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
    url = 'https://api.moonshot.cn/v1/chat/completions',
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
  tokens.bind(jobid, 'moonshot', key_index)
  job.send(jobid, body)
  job.send(jobid, nil)
  sessions.set_session_jobid(opt.session, jobid)

  return jobid
end

return M

