local M = {}

-- Display name only: see `chat.providers.display_name`.
M.display_name = 'Qwen'

local available_models = {}

local page_size = 200

local systemObj

local job = require('job')
local curl = require('chat.curl')
local sessions = require('chat.sessions')
local tokens = require('chat.tokens')
local util = require('chat.util')

function M.available_models()
  if #available_models == 0 and not systemObj then
    local api_key = tokens.next('qwen')
    if api_key then
      local cmd = curl.build_request({
        url = 'https://dashscope.aliyuncs.com/api/v1/models?page_size='
          .. page_size,
        headers = {
          'Content-Type: application/json',
          'Authorization: Bearer ' .. api_key,
        },
      })
      systemObj = vim.system(cmd, { text = true }, function(out)
        if out.code == 0 then
          local ok, result = pcall(vim.json.decode, out.stdout)
          if
            ok
            and type(result) == 'table'
            and type(result.output) == 'table'
            and type(result.output.models) == 'table'
          then
            for _, model in ipairs(result.output.models) do
              if model.model then
                table.insert(available_models, model.model)
              end
            end
            -- {"code":null,"message":null,"success":true,"output":{"total":417,"page_no":1,"page_size":200,"models":[]}}
            if type(result.output.total) == 'number' and result.output.total > page_size then
              for page = 2, math.ceil(result.output.total / page_size) do
                cmd = curl.build_request({
                  url = 'https://dashscope.aliyuncs.com/api/v1/models?page_no='
                    .. page
                    .. '&page_size='
                    .. page_size,
                  headers = {
                    'Content-Type: application/json',
                    'Authorization: Bearer ' .. api_key,
                  },
                })
                vim.system(cmd, { text = true }, function(out2)
                  if out2.code == 0 then
                    local ok2, result2 = pcall(vim.json.decode, out2.stdout)
                    if
                      ok2
                      and type(result2) == 'table'
                      and type(result2.output) == 'table'
                      and type(result2.output.models) == 'table'
                    then
                      for _, model in ipairs(result2.output.models) do
                        if model.model then
                          table.insert(available_models, model.model)
                        end
                      end
                    end
                  end
                end)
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
  local api_key, key_index = tokens.next('qwen')
  if not api_key then
    return nil
  end

  local body = util.encode_json_body({
    model = sessions.get_session_model(opt.session),
    messages = opt.messages,
    enable_thinking = true,
    stream = true,
    stream_options = { include_usage = true },
    tools = require('chat.tools').request_tools(opt.session),
  }, 'qwen')

  local cmd = curl.build_request({
    url = 'https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions',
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
  tokens.bind(jobid, 'qwen', key_index)
  job.send(jobid, body)
  job.send(jobid, nil)
  sessions.set_session_jobid(opt.session, jobid)

  return jobid
end

return M

