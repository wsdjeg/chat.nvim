local M = {}

-- Display name only: see `chat.providers.display_name`.
M.display_name = 'BigModel Coding Plan'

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

--- Read the Coding Plan quota answer into pill meters.
---
--- `GET api/monitor/usage/quota/limit` answers one entry per allowance pool
--- under `data.limits`, each carrying a `type`, a `unit`, a `number` and the
--- share already used as `percentage`. The windows are told apart by
--- `type` + `unit` + `number`, never by array index: a pool that is missing
--- from the list has to disappear from the pill rather than be filled in from
--- the wrong entry.
---
--- `unit` 3 is hours and `unit` 6 is weeks, so a `TOKENS_LIMIT` with
--- `unit = 3, number = 5` is the rolling five-hour prompt pool and
--- `unit = 6, number = 1` the weekly one. The `TIME_LIMIT` entry is the
--- monthly MCP/tool allowance, which is not a token window and stays out.
---
--- A business error answers HTTP 200 with `success = false` and a non-200
--- `code`, so the body has to be checked as well; it counts as a failed fetch
--- and keeps the previous pill.
--- @param payload table decoded JSON
--- @return table[]|nil meters { label, percent } entries
local function read_coding_plan(payload)
  if payload.success == false then
    return nil
  end
  local data = payload.data
  if type(data) ~= 'table' or type(data.limits) ~= 'table' then
    return nil
  end

  local meters = {}
  for _, limit in ipairs(data.limits) do
    if type(limit) == 'table' and limit.type == 'TOKENS_LIMIT' then
      local label
      if limit.unit == 3 and limit.number == 5 then
        label = '5h'
      elseif limit.unit == 6 and limit.number == 1 then
        label = '7d'
      end
      if label then
        table.insert(meters, { label = label, percent = limit.percentage })
      end
    end
  end
  if #meters == 0 then
    return nil
  end
  return meters
end

-- Subscription quota meters (see chat.quota). Coding-plan keys are the only
-- class this route knows: a standard pay-as-you-go `bigmodel` key answers
-- "no coding plan" for the account, so `bigmodel` declares no `usage` at all.
--
-- The monitor route is not the chat endpoint: it authenticates with the raw
-- api key in `Authorization`, and a `Bearer` prefix makes it answer 401, so
-- the header is declared here instead of using the bearer default.
M.usage = {
  url = 'https://open.bigmodel.cn/api/monitor/usage/quota/limit',
  headers = function(api_key)
    return { 'Authorization: ' .. api_key }
  end,
  parse = read_coding_plan,
}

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

