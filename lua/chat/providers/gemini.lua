local M = {}

-- Display name only: see `chat.providers.display_name`.
M.display_name = 'Gemini'

local available_models = {}

local systemObj

local job = require('job')
local curl = require('chat.curl')
local sessions = require('chat.sessions')
local tokens = require('chat.tokens')

-- Use Gemini protocol
M.protocol = 'gemini'

function M.available_models()
  if #available_models == 0 and not systemObj then
    local api_key = tokens.next('gemini')
    if api_key then
      local cmd = curl.build_request({
        url = string.format(
          'https://generativelanguage.googleapis.com/v1beta/models?key=%s',
          api_key
        ),
      })
      systemObj = vim.system(cmd, { text = true }, function(out)
        if out.code == 0 then
          local ok, result = pcall(vim.json.decode, out.stdout)
          if ok and result and result.models then
            available_models = {}
            for _, model in ipairs(result.models) do
              -- Only include models that support generateContent
              if model.supportedGenerationMethods then
                for _, method in ipairs(model.supportedGenerationMethods) do
                  if method == 'generateContent' then
                    local model_name = model.name:gsub('^models/', '')
                    table.insert(available_models, model_name)
                    break
                  end
                end
              end
            end
            table.sort(available_models)
          end
        end
      end)
    end
  end
  return available_models
end

function M.request(opt)
  local api_key, key_index = tokens.next('gemini')
  if not api_key then
    return nil
  end

  local messages = opt.messages
  local gemini_contents = {}
  local system_instruction = nil
  local images = require('chat.protocol.images')
  local cwd = sessions.getcwd(opt.session)

  -- Convert OpenAI message format to Gemini format
  for _, msg in ipairs(messages) do
    if msg.role == 'system' then
      -- Multiple system messages (session prompt + user profile) must be
      -- merged into one system instruction; overwriting here would
      -- silently drop all but the last.
      if system_instruction then
        system_instruction.parts[1].text =
          system_instruction.parts[1].text .. '\n\n' .. msg.content
      else
        system_instruction = {
          parts = {
            { text = msg.content },
          },
        }
      end
    elseif msg.role == 'user' then
      -- Image references are expanded here (Gemini wants `inline_data`
      -- parts next to the text part); the history only carries references.
      local parts = {}
      local text = images.text(msg)
      if text ~= '' then
        table.insert(parts, { text = text })
      end
      local refs = type(msg.images) == 'table' and msg.images or nil
      if refs and #refs > 0 then
        local image_parts, err = images.parts(refs, 'gemini', cwd, opt.session)
        if image_parts then
          for _, part in ipairs(image_parts) do
            table.insert(parts, part)
          end
        else
          -- Validation runs in the protocol funnel before the provider is
          -- called, so this only fires when the file vanished in between.
          -- Keep the turn alive with the text part and say why the picture
          -- is missing instead of throwing out of the request builder.
          log.error('Failed to load image: ' .. tostring(err))
          table.insert(parts, {
            text = '[image unavailable: ' .. tostring(err) .. ']',
          })
        end
      end
      if #parts == 0 then
        -- A part without a usable field makes the whole request fail with a
        -- 400 from the Gemini API.
        table.insert(parts, { text = '' })
      end
      table.insert(gemini_contents, {
        role = 'user',
        parts = parts,
      })
    elseif msg.role == 'assistant' then
      -- Skip empty assistant turns (reasoning-only truncated responses have
      -- nil content): a part without a usable field makes the whole request
      -- fail with a 400 from the Gemini API.
      local text = images.text(msg)
      if #text > 0 then
        table.insert(gemini_contents, {
          role = 'model', -- Gemini uses 'model' instead of 'assistant'
          parts = {
            { text = text },
          },
        })
      end
    elseif msg.role == 'tool' then
      -- Handle tool results
      table.insert(gemini_contents, {
        role = 'user',
        parts = {
          { text = msg.content },
        },
      })
    end
  end

  local body = {
    contents = gemini_contents,
    generationConfig = {
      temperature = 1.0,
      maxOutputTokens = 8192,
    },
  }

  if system_instruction then
    body.systemInstruction = system_instruction
  end

  -- Convert tools to Gemini format
  local tools = require('chat.tools').request_tools(opt.session)
  if tools and #tools > 0 then
    body.tools = M._convert_tools(tools)
  end

  local model = sessions.get_session_model(opt.session)
  local body_json = vim.json.encode(body)

  local cmd = curl.build_request({
    url = string.format(
      'https://generativelanguage.googleapis.com/v1beta/models/%s:streamGenerateContent?key=%s&alt=sse',
      model,
      api_key
    ),
    method = 'POST',
    headers = {
      'Content-Type: application/json',
    },
    stdin_body = true,
  })

  local jobid = job.start(cmd, {
    on_stdout = opt.on_stdout,
    on_stderr = opt.on_stderr,
    on_exit = opt.on_exit,
  })
  tokens.bind(jobid, 'gemini', key_index)
  job.send(jobid, body_json)
  job.send(jobid, nil)
  sessions.set_session_jobid(opt.session, jobid)

  return jobid
end

-- Convert OpenAI tools format to Gemini format
function M._convert_tools(tools)
  local gemini_tools = {}
  for _, tool in ipairs(tools) do
    if tool.type == 'function' then
      table.insert(gemini_tools, {
        functionDeclarations = {
          {
            name = tool['function'].name,
            description = tool['function'].description,
            parameters = tool['function'].parameters,
          },
        },
      })
    end
  end
  return gemini_tools
end

return M

