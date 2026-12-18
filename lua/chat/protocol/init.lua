local M = {}

local sessions = require('chat.sessions')
local tokens = require('chat.tokens')

--- Explain why a request could not be started, in user-facing words.
---
--- `M.request` returning no job id used to be explained by a log line only,
--- so a session whose provider has no api key looked like a silent hang: the
--- chat window stayed empty and a remote client kept showing "in progress".
--- The reason is derived from the provider module: a key-based provider bails
--- out immediately when `tokens.next()` is empty, while a provider that needs
--- no key at all (ollama) always starts a job.
--- @param name string|nil Provider module name of the session
--- @param provider_ok boolean Result of loading the provider module
--- @param provider table|nil The provider module, when it loaded
--- @return string User-facing failure reason
local function failure_reason(name, provider_ok, provider)
  if type(name) ~= 'string' or name == '' then
    return 'No provider is set for this session. Use /provider to choose one.'
  end
  if not provider_ok or type(provider) ~= 'table' then
    return string.format(
      "Unknown provider '%s'. Use /provider to choose one.",
      name
    )
  end
  if type(provider.request) ~= 'function' then
    return string.format("Provider '%s' cannot send requests.", name)
  end
  local keys = tokens.normalize(name)
  if not keys or #keys == 0 then
    return string.format(
      "No API key configured for provider '%s'. Set api_key.%s in your chat.nvim setup, then press r to retry.",
      name,
      name
    )
  end
  return 'Failed to start the request. Press r to retry.'
end

--- Start an LLM request for a session.
--- @param opt table { session = string, messages = table }
--- @return integer|nil jobid Job id of the started request
--- @return string|nil err Why the request could not be started (nil on success)
function M.request(opt)
  -- Fingerprint the request prefix before the provider builds the body.
  -- This is the single funnel every request passes through, so the cache
  -- probe sees all of them; a probe failure must never break the request.
  pcall(function()
    require('chat.sessions.cache_probe').begin_request(opt.session, opt.messages)
  end)

  local name = sessions.get_session_provider(opt.session)
  local ok, provider = pcall(require, 'chat.providers.' .. tostring(name))

  if ok and type(provider) == 'table' and type(provider.request) == 'function' then
    local ok2, std =
      pcall(require, 'chat.protocol.' .. (provider.protocol or 'openai'))
    if ok2 then
      local jobid = provider.request({
        on_stdout = std.on_stdout,
        on_stderr = std.on_stderr,
        on_exit = std.on_exit,
        session = opt.session,
        messages = opt.messages,
      })
      if jobid and jobid > 0 then
        return jobid
      end
    end
  end

  -- Nothing was started: hand the caller a reason it can show the user
  -- instead of a bare nil.
  return nil, failure_reason(name, ok, provider)
end

return M

