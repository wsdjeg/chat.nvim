local M = {}

local config = require('chat.config')
local tools = require('chat.tools')
local sessions = require('chat.sessions')
local util = require('chat.util')
local usage_util = require('chat.usage')
local icons = require('chat.icons')
local tool_display = require('chat.tool_display')

--- Build role labels from the `names` / `icons` config.
---
--- The icon goes through `icons.padded()` rather than a literal `'🤖 '`, so a
--- disabled icon (`icons.bot = ''`) drops the glyph *and* its trailing space
--- instead of leaving a hole at the start of the line.
---@return string bot_label label for assistant messages, e.g. '🤖 Bot:'
---@return string user_label label for user messages, e.g. '👤 You:'
local function role_labels()
  local names = config.config.names or {}
  return icons.padded('bot') .. (names.bot or 'Bot') .. ':',
    icons.padded('user') .. (names.user or 'You') .. ':'
end

--- Messages rendered per page, or nil when paging is disabled.
---
--- The result window (`chat.windows.result`) and the picker previews ask the
--- same question -- "how much history is worth formatting at once" -- so they
--- share `result.page_size`. A user who lowered the page size for the result
--- window does not want the picker to ignore it.
---
--- `chat.windows.result` keeps its own copy of this computation: importing it
--- from here would make formatter and result require each other.
--- @return number|nil limit
local function page_size()
  local opts = config.config.result or {}
  local size = tonumber(opts.page_size)
  if size == nil then
    size = 50
  end
  if size <= 0 then
    return nil
  end
  return math.floor(size)
end

function M.generate_message(message, session)
  local bot_label, user_label = role_labels()
  if message.role == 'assistant' and message.tool_calls then
    local msg = {}
    if message.reasoning_content then
      table.insert(
        msg,
        '['
          .. os.date(config.config.strftime, message.created)
          .. '] '
          .. bot_label
          .. ((message.reasoning_content and ' thinking ...') or '')
      )
      table.insert(msg, '')
    end
    if message.reasoning_content then
      for _, line in ipairs(vim.split(message.reasoning_content, '\n')) do
        table.insert(msg, '> ' .. line)
      end
      table.insert(msg, '')
    end
    if message.content then
      for _, line in ipairs(vim.split(message.content, '\n')) do
        table.insert(msg, line)
      end
      table.insert(msg, '')
    end
    for i = 1, #message.tool_calls do
      local tool_call = message.tool_calls[i]
      if not tool_call then
        goto continue
      end
      local base = string.format(
        '[%s] %s %sExecuting tool: ',
        os.date(config.config.strftime, message.created),
        bot_label,
        icons.padded('tool')
      )
      local tool_info = vim.split(
        tools.info(tool_call, { cwd = sessions.getcwd(session) }),
        '\n'
      )
      table.insert(msg, base .. tool_info[1])
      if #tool_info > 1 then
        for j = 2, #tool_info do
          -- A `>` block (a multi-line `message=`, see chat.tool_display) is
          -- prose: indenting it under the header pushes it to the right
          -- margin and it stops reading like text. Scalar overflow stays
          -- aligned under the summary it continues.
          if tool_display.is_block_line(tool_info[j]) then
            table.insert(msg, tool_info[j])
          else
            table.insert(msg, string.rep(' ', vim.api.nvim_strwidth(base)) .. tool_info[j])
          end
        end
      end
      table.insert(msg, '')
      ::continue::
    end
    return msg
  elseif message.role == 'assistant' then
    local msg = {
      '['
        .. os.date(config.config.strftime, message.created)
        .. '] '
        .. bot_label
        .. ((message.reasoning_content and ' thinking ...') or ''),
      '',
    }
    if message.reasoning_content and #message.reasoning_content > 0 then
      for _, line in ipairs(vim.split(message.reasoning_content, '\n')) do
        table.insert(msg, '> ' .. line)
      end
      table.insert(msg, '')
    end
    if message.content then
      for _, line in ipairs(vim.split(message.content, '\n')) do
        table.insert(msg, line)
      end
      table.insert(msg, '')
    end
    return msg
  elseif message.role == 'user' then
    -- `content` is always a string in the history (images are references),
    -- but a hand-built message (test fixture, imported session) may carry
    -- nil; splitting nil would throw and hide the rest of the page.
    local text = type(message.content) == 'string' and message.content or ''
    local content = vim.split(text, '\n')
    local msg = {
      '['
        .. os.date(config.config.strftime, message.created)
        .. '] '
        .. user_label
        .. ' '
        .. content[1],
    }
    if #content > 1 then
      for i = 2, #content do
        table.insert(msg, content[i])
      end
    end
    -- Image references are rendered as a plain `[image: path]` line: the
    -- window never decodes the picture, it only says which file was
    -- attached, and the model sees the actual bytes via the protocol layer.
    if type(message.images) == 'table' then
      for _, image in ipairs(message.images) do
        local path = type(image) == 'table' and image.path
          or (type(image) == 'string' and image or nil)
        if type(path) == 'string' and path ~= '' then
          table.insert(msg, '[image: ' .. path .. ']')
        end
      end
    end
    table.insert(msg, '')
    return msg
  elseif message.role == 'tool' then
    if message.tool_call_state and message.tool_call_state.error then
      local base = string.format(
        '[%s] %s: Tool Error: ',
        os.date(config.config.strftime, message.created),
        icons.padded('error')
      )
      local error_lines = vim.split(message.tool_call_state.error, '\n')
      local msg = { base .. error_lines[1] }
      if #error_lines > 1 then
        for i = 2, #error_lines do
          table.insert(msg, string.rep(' ', vim.api.nvim_strwidth(base)) .. error_lines[i])
        end
      end
      table.insert(msg, '')
      return msg
    else
      local lines = {
        string.format(
          '[%s] %s %sTool execution complete: %s',
          os.date(config.config.strftime, message.created),
          bot_label,
          icons.padded('success'),
          (message.tool_call_state and message.tool_call_state.name) or ''
        ),
        '',
      }
      return lines
    end
  elseif message.content and message.role ~= 'tool' then
    return vim.split(message.content, '\n')
  elseif message.on_complete then
    -- Icon and its trailing space come from the helper, so `icons.success = ''`
    -- leaves a single separator instead of a doubled space.
    local complete_str = ' ' .. icons.padded('success') .. 'Completed'
    -- Normalized usage: cache hits are read through chat.usage so DeepSeek
    -- and Anthropic payloads report a real percentage, not a hardcoded 0.
    if type(message.usage) == 'table' then
      local u = usage_util.normalize(message.usage)
      complete_str = complete_str
        .. string.format(
          ' • Tokens: %s (%s↑/%s↓)',
          util.format_number(u.total_tokens),
          util.format_number(u.prompt_tokens),
          util.format_number(u.completion_tokens)
        )

      if u.cached_tokens > 0 then
        complete_str = complete_str
          .. ' '
          .. icons.padded('cache')
          .. string.format(
            '%d%%',
            math.floor(usage_util.hit_ratio(message.usage) * 100)
          )
      end
    end
    return {
      '['
        .. os.date(config.config.strftime, message.created)
        .. '] '
        .. bot_label
        .. complete_str,
      '',
    }
  elseif message.error then
    local base = string.format(
      '[%s] %s: ',
      os.date(config.config.strftime, message.created),
      icons.padded('error')
    )
    local error_lines = vim.split(message.error, '\n')
    local msg = { base .. error_lines[1] }
    if #error_lines > 1 then
      for i = 2, #error_lines do
        table.insert(msg, string.rep(' ', vim.api.nvim_strwidth(base)) .. error_lines[i])
      end
    end
    table.insert(msg, '')
    return msg
  elseif message.notice then
    -- UI-only status line (e.g. api-key rotation): kept in the session
    -- history but never sent to the model
    local base = string.format(
      '[%s] %s: ',
      os.date(config.config.strftime, message.created),
      icons.padded('notice')
    )
    local notice_lines = vim.split(message.notice, '\n')
    local msg = { base .. notice_lines[1] }
    if #notice_lines > 1 then
      for i = 2, #notice_lines do
        table.insert(msg, string.rep(' ', vim.api.nvim_strwidth(base)) .. notice_lines[i])
      end
    end
    table.insert(msg, '')
    return msg
  else
    return {}
  end
end

function M.generate_buffer(messages, session)
  local lines = {}
  for _, m in ipairs(messages) do
    for _, l in ipairs(M.generate_message(m, session)) do
      table.insert(lines, l)
    end
  end
  return lines
end

--- Render a session for a one-shot preview, newest page only.
---
--- The picker preview is a scratch buffer that is rebuilt from scratch every
--- time the cursor moves to another entry, so formatting the whole history
--- there repeats the work `generate_buffer` does for the result window -- for
--- a buffer the reader can not page through anyway. Only the newest
--- `result.page_size` messages are formatted, and a hint line says how many
--- were skipped.
---
--- `generate_buffer` stays for callers that want the whole history (and for
--- the result window's paged render, see `generate_buffer_with_map`).
---
--- @param messages table Array of message objects
--- @param session string Session ID
--- @return table lines
function M.generate_preview(messages, session)
  local total = #messages
  local limit = page_size()
  local first = 1
  if limit and total > limit then
    first = total - limit + 1
  end

  local lines = {}
  local hidden = first - 1
  if hidden > 0 then
    table.insert(
      lines,
      string.format(
        '↑ %d earlier message%s hidden · open the session to read the rest',
        hidden,
        hidden == 1 and '' or 's'
      )
    )
    table.insert(lines, '')
  end
  for i = first, total do
    for _, l in ipairs(M.generate_message(messages[i], session)) do
      table.insert(lines, l)
    end
  end
  return lines
end

--- Like generate_buffer, but also returns a line-to-message mapping.
---
--- `offset` keeps the mapping anchored to the session, not to the slice: when
--- the result window renders only its last page, the caller still needs the
--- absolute index, because that is what delete_message() and the session
--- array use. Skipping to `offset` and numbering from `offset + 1` therefore
--- renders the same lines as slicing up front would, but `line_map` stays
--- valid against the full history.
--- @param messages table Array of message objects
--- @param session string Session ID
--- @param offset? number Number of leading messages to skip (default: 0)
--- @return table lines, table line_map { [msg_index] = { start_line, end_line } }
function M.generate_buffer_with_map(messages, session, offset)
  local lines = {}
  local line_map = {}
  local skip = offset or 0
  for i = skip + 1, #messages do
    local m = messages[i]
    local start_line = #lines + 1
    local msg_lines = M.generate_message(m, session)
    for _, l in ipairs(msg_lines) do
      table.insert(lines, l)
    end
    line_map[i] = { start_line = start_line, end_line = #lines }
  end
  return lines, line_map
end

return M

