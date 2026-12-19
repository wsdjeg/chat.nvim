local M = {}

-- Display name only: see `chat.providers.display_name`.
M.display_name = 'MiniMax'

local job = require('job')
local curl = require('chat.curl')
local sessions = require('chat.sessions')
local tokens = require('chat.tokens')
local util = require('chat.util')

-- Output ceiling per model, taken from the MiniMax model matrix
-- (https://platform.minimaxi.com/docs/guides/text-models-matrix): every
-- MiniMax model defaults to a 128K output window, `DeepSeek-Flash` to 64K with
-- thinking on. Anything unknown keeps a conservative fallback instead of a
-- guessed number.
local model_max_tokens = {
  ['MiniMax-M4'] = 128000,
  ['MiniMax-M4-Highspeed'] = 128000,
  ['MiniMax-M3.1-Flash'] = 128000,
  ['MiniMax-M3'] = 128000,
  ['DeepSeek-Flash'] = 64000,
}

local function get_max_tokens(model)
  return model_max_tokens[model] or 4096
end

function M.available_models()
  return {
    'MiniMax-M4',
    'MiniMax-M4-Highspeed',
    'MiniMax-M3.1-Flash',
    'MiniMax-M3',
    'DeepSeek-Flash',
  }
end

function M.request(opt)
  -- Pay-as-you-go keys bill the account balance. M Plan subscription keys are a
  -- separate key class drawing on the subscription quota, so they live in
  -- `minimax_m_plan` instead of sharing this field: pooling the two into one
  -- rotation would spend whichever quota the round-robin happened to pick, and
  -- `MiniMax-M4-Highspeed` (pay-as-you-go only) would fail on every M Plan key.
  local api_key, key_index = tokens.next('minimax')
  if not api_key then
    return nil
  end

  local model = sessions.get_session_model(opt.session)
  local effort = sessions.get_session_reasoning_effort(opt.session)

  local body = {
    model = model,
    messages = opt.messages,
    -- M4 / M4-Highspeed / M3.1-Flash only accept `adaptive` and reject
    -- `disabled` outright; M3 takes `adaptive` too, so this is the one value
    -- that works for every model in the list.
    thinking = {
      type = 'adaptive',
    },
    stream = true,
    -- Newer field: `max_tokens` is the legacy name and MiniMax recommends
    -- `max_completion_tokens` for new integrations. Thinking tokens count
    -- against this ceiling, so it has to stay generous.
    max_completion_tokens = get_max_tokens(model),
    stream_options = { include_usage = true },
    tools = require('chat.tools').request_tools(opt.session),
  }

  -- `reasoning_effort` is the thinking-depth knob (low|medium|high|xhigh|max,
  -- default max). `''` (no level set) omits the field so the model keeps its
  -- own default depth. MiniMax-M3 ignores the field.
  util.set_reasoning_effort(body, effort)

  local encoded_body = util.encode_json_body(body, 'minimax')

  local cmd = curl.build_request({
    url = 'https://api.minimax.cn/v1/chat/completions',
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
  tokens.bind(jobid, 'minimax', key_index)
  job.send(jobid, encoded_body)
  job.send(jobid, nil)
  sessions.set_session_jobid(opt.session, jobid)

  return jobid
end

return M

