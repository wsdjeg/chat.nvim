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

--- Prepare the request messages for a provider.
---
--- Every image reference is validated first, whatever the dialect: a missing
--- file, an oversized picture or a path outside allowed_path must stop the
--- turn with a readable reason instead of letting the model answer a question
--- it cannot see (or letting a provider throw while encoding).
---
--- Only the OpenAI-shaped dialect is expanded here. The ~28 flat providers
--- just copy `opt.messages` into their body, so doing it once in this funnel
--- covers all of them and a provider added later gets image support without
--- knowing about images. Anthropic and Gemini expand inside their own
--- converters, which need a different block shape.
--- @param name string Provider module name
--- @param provider table The loaded provider module
--- @param messages table[] Request messages
--- @param session string Session id
--- @return table[]|nil messages Messages ready for the provider body
--- @return string|nil err Why the preparation failed
local function prepare_images(name, provider, messages, session)
  local ok, images = pcall(require, 'chat.protocol.images')
  if not ok then
    return messages, nil
  end

  local cwd = sessions.getcwd(session)
  local validated, err = images.validate_messages(messages, cwd, session)
  if not validated then
    return nil, err
  end

  if (provider.protocol or 'openai') ~= 'openai' then
    return messages, nil
  end

  local expanded, expand_err = images.apply(messages, 'openai', cwd, session)
  if not expanded then
    return nil, expand_err or 'Failed to load image'
  end
  return expanded, nil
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
    local messages, expand_err =
      prepare_images(name, provider, opt.messages, opt.session)
    if not messages then
      -- An unreadable / oversized / disallowed image must stop the turn
      -- with a readable reason: sending the request without the picture
      -- would make the model answer a question it cannot see.
      return nil, expand_err
    end

    local ok2, std =
      pcall(require, 'chat.protocol.' .. (provider.protocol or 'openai'))
    if ok2 then
      local jobid = provider.request({
        on_stdout = std.on_stdout,
        on_stderr = std.on_stderr,
        on_exit = std.on_exit,
        session = opt.session,
        messages = messages,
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

