local M = {}

-- Display name only: see `chat.providers.display_name`.
M.display_name = 'DeepSeek'

local job = require('job')
local curl = require('chat.curl')
local sessions = require('chat.sessions')
local tokens = require('chat.tokens')
local util = require('chat.util')

local model_max_tokens = {
  ['deepseek-v4-flash'] = 384 * 1024,
  ['deepseek-v4-pro'] = 384 * 1024,
  ['minimax-m3'] = 128 * 1024,
  ['glm-5.1'] = 128 * 1024,
}

local function get_max_tokens(model)
  return model_max_tokens[model] or 4096
end

function M.available_models()
  return {
    'deepseek-v4-pro',
    'deepseek-v4-flash',
  }
end

-- Account balance, read by `chat.quota` and served by `GET /quota`. DeepSeek
-- bills pay-as-you-go keys against a prepaid balance, so there are no rolling
-- allowance windows to report - only what is left to spend.
M.balance = {
  url = 'https://api.deepseek.com/user/balance',
  --- Normalise the `/user/balance` answer to one balance object.
  ---
  --- The endpoint answers `balance_infos` as a list, one entry per currency.
  --- Only the first is forwarded: the plugin sends no currency preference, so
  --- picking one here keeps the decision on the server side instead of asking
  --- every client to choose, and DeepSeek bills a key in a single currency.
  ---
  --- `is_available` is passed through untouched rather than being derived from
  --- the amount: DeepSeek uses it to say "calls are refused with 402", which is
  --- a state worth showing even while a topped-up amount is still printed.
  --- The three amounts stay the strings the endpoint wrote - parsing them to
  --- floats here would drop the trailing zeros the client renders verbatim.
  --- @param payload table decoded JSON
  --- @return table|nil balance { available, currency, total, granted, topped_up }
  parse = function(payload)
    local infos = payload.balance_infos
    if type(infos) ~= 'table' then
      return nil
    end
    local first = infos[1]
    if type(first) ~= 'table' then
      return nil
    end
    return {
      available = payload.is_available ~= false,
      currency = first.currency,
      total = first.total_balance,
      granted = first.granted_balance,
      topped_up = first.topped_up_balance,
    }
  end,
}

function M.request(opt)
  local api_key, key_index = tokens.next('deepseek')
  if not api_key then
    return nil
  end

  local model = sessions.get_session_model(opt.session)
  local body = {
    model = model,
    messages = opt.messages,
    thinking = {
      type = 'enabled',
    },
    stream = true,
    max_tokens = get_max_tokens(model),
    stream_options = { include_usage = true },
    tools = require('chat.tools').request_tools(opt.session),
  }

  -- `reasoning_effort` controls the thinking depth: `none` turns thinking off,
  -- `low`/`high`/`max` turn it on, and the API maps `minimal` to `low` and
  -- `medium`/`xhigh` to `high`. `thinking.type` still wins for on/off, so the
  -- two fields do not conflict. `''` (no level set) omits the field and leaves
  -- the model on its own default depth (`high`), instead of sending an empty
  -- string that would be rejected.
  util.set_reasoning_effort(body, sessions.get_session_reasoning_effort(opt.session))

  local encoded_body = vim.json.encode(body)

  local cmd = curl.build_request({
    url = 'https://api.deepseek.com/v1/chat/completions',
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
  tokens.bind(jobid, 'deepseek', key_index)
  job.send(jobid, encoded_body)
  job.send(jobid, nil)
  sessions.set_session_jobid(opt.session, jobid)

  return jobid
end

return M

