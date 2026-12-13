local M = {}

local config = require('chat.config')
local sessions = require('chat.sessions')
local formatter = require('chat.formatter')
local util = require('chat.util')
local usage_util = require('chat.usage')
local icons = require('chat.icons')
local title = require('chat.windows.title')

-- Result window state
local result_win = -1
local result_buf = -1

-- Line-to-message mapping: { [absolute_msg_index] = { start_line, end_line } }
-- Keys are absolute indices into the session's message array, not indices into
-- the rendered slice: paging hides older messages and appends add new ones, so
-- a relative index would silently make `dd` delete the wrong message.
-- Updated on every render, used by delete_message_at_cursor
local message_line_map = {}

-- Paging state of the rendered window.
-- `rendered_session` is the session the current buffer content belongs to and
-- `visible_count` is how many trailing messages are rendered right now. The
-- pair is what makes "load more" sticky: it survives streaming appends, so
-- pressing <Enter> a second time extends the same page instead of resetting it.
local rendered_session = nil
local visible_count = 0

--- Paging hint marker. Kept as its own constant because the hint text and the
--- extmark that styles it are built in two different places.
local HINT_MARKER = '↑'

--- Namespace of the paging hint extmark. An extmark is used instead of a
--- matchadd pattern: `matchadd` can only match text, and a message that
--- happens to start with the marker (a user quoting the `↑` token pill, for
--- example) would have been highlighted as chrome. The extmark pins the
--- highlight to row 1 of the page that actually rendered the hint.
local HINT_NS = vim.api.nvim_create_namespace('chat_result_hint')

--- Messages rendered per page. `nil` means paging is disabled and the whole
--- session is rendered (the behaviour before paging existed).
--- @return number|nil page size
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

--- Text of the paging hint line.
---
--- The count of hidden messages is deliberately left out: streaming appends
--- rows without re-rendering the buffer, so any number baked into this line
--- would go stale while the cursor is still sitting on it.
--- @return string|nil hint line, or nil when paging is disabled
local function hint_line()
  local size = page_size()
  if not size then
    return nil
  end
  return string.format(
    '%s Earlier messages hidden · press <Enter> here to load up to %d more',
    HINT_MARKER,
    size
  )
end

function M.get_win()
  return result_win
end

function M.get_buf()
  return result_buf
end

function M.set_win(win)
  result_win = win
end

function M.set_buf(buf)
  result_buf = buf
end

function M.is_buf_valid()
  return vim.api.nvim_buf_is_valid(result_buf)
end

--- How many trailing messages are currently rendered.
--- Exposed for tests and for diagnostics: the buffer content alone cannot
--- tell "50 of 60" apart from "all 50", because the hint line is the only
--- difference and it is a plain string.
--- @return number visible_message_count
function M.get_visible_count()
  return visible_count
end

--- Configured page size, or nil when paging is disabled.
--- @return number|nil page_size
function M.page_size()
  return page_size()
end

--- Current spinner frame, read lazily from package.loaded so that
--- chat.windows.result does not grow a hard dependency on chat.spinners
--- (spinners -> windows -> windows.result would be a require cycle).
--- @return string|nil frame
local function spinner_frame()
  local spinners = package.loaded['chat.spinners']
  if type(spinners) ~= 'table' then
    return nil
  end
  return spinners.frame
end

--- Build the result window title as separate pills.
--- 1. session title (falls back to `text`, e.g. "chat.nvim") plus the live
---    spinner frame while a request is running
--- 2. cumulative tokens with the prompt↑ / completion↓ split
--- 3. prompt cache hit ratio
--- Pills 2 and 3 only appear once the session has usage, so a fresh session
--- shows a single clean pill. The cache pill is skipped when the provider
--- reported no cache numbers, matching the per-message footer.
--- @param session string Session ID
--- @param text string Fallback label for the first pill
--- @return table[] title chunks for vim.api.nvim_win_set_config
function M.build_title(session, text)
  local session_title = vim.trim(sessions.get_session_title(session) or '')
  local label = session_title ~= '' and session_title or vim.trim(text or '')
  if label == '' then
    label = 'chat.nvim'
  end
  -- Append the live spinner frame to the session pill. Every title rebuild
  -- (rename, token refresh, ...) goes through here, so reading the frame from
  -- state keeps the animation running instead of relying on the `text`
  -- argument, which was dropped whenever the session had a title.
  local frame = spinner_frame()
  if frame then
    label = label .. ' ' .. frame
  end

  local labels = { ' ' .. label .. ' ' }

  local total, prompt, complete, cached = sessions.get_total_tokens(session)
  if total and total > 0 then
    table.insert(
      labels,
      string.format(
        ' %s (%s↑/%s↓) ',
        util.format_number(total),
        util.format_number(prompt or 0),
        util.format_number(complete or 0)
      )
    )

    -- Cache hit ratio: same normalization the per-message line uses, so
    -- DeepSeek/Anthropic payloads report a real percentage. The glyph comes
    -- from icons.padded(), so a disabled cache icon (`icons.cache = ''`)
    -- shortens the pill instead of leaving a double space.
    if cached and cached > 0 then
      table.insert(
        labels,
        ' '
          .. icons.padded('cache')
          .. string.format(
            '%d%%',
            math.floor(
              usage_util.hit_ratio({
                prompt_tokens = prompt or 0,
                cached_tokens = cached,
              }) * 100
            )
          )
          .. ' '
      )
    end
  end

  -- Pass the labels explicitly: `unpack` is not used anywhere else in the
  -- codebase, and the pill row is capped at three entries anyway.
  return title.build(labels[1], labels[2], labels[3])
end

function M.set_title(text, session)
  if vim.api.nvim_win_is_valid(result_win) then
    vim.api.nvim_win_set_config(result_win, {
      title = M.build_title(session, text),
      title_pos = 'center',
    })
  end
end

function M.auto_scroll()
  if config.config.auto_scroll then
    if
      vim.api.nvim_buf_is_valid(result_buf)
      and vim.api.nvim_win_is_valid(result_win)
    then
      return vim.api.nvim_win_get_cursor(result_win)[1]
        == vim.api.nvim_buf_line_count(result_buf)
    end
  end
  return false
end

function M.scroll_to_bottom()
  if
    vim.api.nvim_win_is_valid(result_win)
    and vim.api.nvim_buf_is_valid(result_buf)
  then
    vim.api.nvim_win_set_cursor(
      result_win,
      { vim.api.nvim_buf_line_count(result_buf), 0 }
    )
  end
end

function M.push_text(chunk)
  if not vim.api.nvim_buf_is_valid(result_buf) then
    return
  end

  local last_line = vim.api.nvim_buf_get_lines(result_buf, -2, -1, false)[1]
  local lines = { last_line }

  if chunk.is_start then
    local thinking_lines = formatter.generate_message({
      role = 'assistant',
      created = os.time(),
      reasoning_content = '',
    })
    for _, v in ipairs(thinking_lines) do
      table.insert(lines, v)
    end
    if chunk.reasoning_content then
      table.insert(lines, '> ')
    else
      table.insert(lines, '')
    end
  end

  if chunk.reasoning_content then
    local rcs = vim.split(chunk.reasoning_content, '\n')
    lines[#lines] = lines[#lines] .. rcs[1]
    for i = 2, #rcs do
      table.insert(lines, '> ' .. rcs[i])
    end
  elseif chunk.content then
    local cs = vim.split(chunk.content, '\n')
    lines[#lines] = lines[#lines] .. cs[1]
    for i = 2, #cs do
      table.insert(lines, cs[i])
    end
  end

  if M.auto_scroll() then
    util.buf_set_lines(result_buf, -2, -1, lines)
    M.scroll_to_bottom()
  else
    util.buf_set_lines(result_buf, -2, -1, lines)
  end
end

function M.on_message(session, current_session, message)
  if session ~= current_session then
    return
  end

  local need_scroll = M.auto_scroll()
  if not vim.api.nvim_buf_is_valid(result_buf) then
    return
  end

  local line_count = vim.api.nvim_buf_line_count(result_buf)
  local start = -1
  if
    line_count == 1
    and vim.api.nvim_buf_get_lines(result_buf, 0, -1, false)[1] == ''
  then
    start = 0
  end

  if vim.api.nvim_buf_get_lines(result_buf, -2, -1, false)[1] ~= '' then
    util.buf_set_lines(result_buf, -1, -1, { '' })
  end

  util.buf_set_lines(
    result_buf,
    start,
    -1,
    formatter.generate_message(message, session)
  )

  if need_scroll then
    M.scroll_to_bottom()
  end
end

function M.on_tool_call_done(session, current_session, messages)
  if session ~= current_session then
    return
  end

  local need_scroll = M.auto_scroll()
  if not vim.api.nvim_buf_is_valid(result_buf) then
    return
  end

  for _, message in ipairs(messages) do
    util.buf_set_lines(
      result_buf,
      -1,
      -1,
      formatter.generate_message(message, session)
    )
  end

  if need_scroll then
    M.scroll_to_bottom()
  end
end

function M.on_tool_call_start(session, current_session, message)
  if session ~= current_session then
    return
  end

  if not vim.api.nvim_buf_is_valid(result_buf) then
    return
  end

  local need_scroll = M.auto_scroll()
  local lines = formatter.generate_message(message, session)

  if vim.api.nvim_buf_get_lines(result_buf, -2, -1, false)[1] ~= '' then
    util.buf_set_lines(result_buf, -1, -1, { '' })
  end

  util.buf_set_lines(result_buf, -1, -1, lines)

  if need_scroll then
    M.scroll_to_bottom()
  end
end

function M.close()
  if vim.api.nvim_win_is_valid(result_win) then
    vim.api.nvim_win_close(result_win, true)
    result_win = -1
  end
  if vim.api.nvim_buf_is_valid(result_buf) then
    result_buf = -1
  end
  -- The buffer is gone, so its paging state is meaningless: a reopened window
  -- has to start at the newest page instead of inheriting the page count of a
  -- conversation the user can no longer see.
  rendered_session = nil
  visible_count = 0
end

function M.create_buffer(session)
  result_buf = vim.api.nvim_create_buf(false, false)
  vim.api.nvim_set_option_value('buftype', 'nofile', { buf = result_buf })
  vim.api.nvim_set_option_value('modifiable', false, { buf = result_buf })
  vim.api.nvim_set_option_value('filetype', 'markdown', { buf = result_buf })
  vim.treesitter.start(result_buf, 'markdown')

  if config.config.render_markdown then
    vim.api.nvim_buf_call(result_buf, function()
      pcall(function()
        vim.cmd('RenderMarkdown buf_enable')
      end)
    end)
  end

  -- Forget the paging state of any previous buffer, so a session opened after
  -- a "load more" starts at the newest page again. render() then fills the
  -- buffer, including the hint line and the in-flight streaming block.
  rendered_session = nil
  visible_count = 0
  M.render(session)

  return result_buf
end

function M.open_window(buf, start_row, start_col, screen_height, screen_width)
  result_win = vim.api.nvim_open_win(buf, false, {
    relative = 'editor',
    row = start_row,
    col = start_col,
    height = screen_height - 5,
    width = screen_width,
    border = config.config.border,
    -- Initial title: only the first pill, tokens and cache pills are added
    -- later by set_title() once the session reports usage.
    title = title.pill(' chat.nvim '),
    title_pos = 'center',
  })

  vim.api.nvim_set_option_value(
    'winhighlight',
    config.config.winhighlight,
    { win = result_win }
  )
  -- Highlight the `[time] <role icon>` prefix. The pattern has to be built
  -- from the configured icons: it used to be the literal class
  -- `[🤖👤❌🔁]`, which only worked because those four glyphs happen to be
  -- safe inside a class. A user icon such as `]`, `^` or `\` would have
  -- broken it silently, so icons.role_pattern() joins escaped alternatives
  -- instead. It returns nil when every role icon is disabled.
  local role_pattern = icons.role_pattern()
  if role_pattern then
    vim.fn.matchadd('Comment', role_pattern, 10, -1, { window = result_win })
  end
  vim.api.nvim_set_option_value('wrap', true, { win = result_win })
  vim.api.nvim_set_option_value('linebreak', false, { win = result_win })
  vim.api.nvim_set_option_value('number', false, { win = result_win })
  vim.api.nvim_set_option_value('list', false, { win = result_win })
  vim.api.nvim_set_option_value('signcolumn', 'yes', { win = result_win })

  -- Scroll to bottom on initial open
  M.scroll_to_bottom()

  return result_win
end

--- Render the result buffer with the newest page of the session.
---
--- Only the last `result.page_size` messages are drawn, so opening a long
--- session stays fast instead of formatting thousands of messages. When older
--- messages exist, line 1 becomes the `<Enter>` hint handled by load_more().
--- @param session string Session ID
function M.render(session)
  if not vim.api.nvim_buf_is_valid(result_buf) then
    return
  end

  -- A different session starts at the newest page: "load more" belongs to the
  -- conversation it was used in, not to the window.
  if rendered_session ~= session then
    rendered_session = session
    visible_count = page_size() or 0
  end

  local size = page_size()
  if size and visible_count < size then
    -- Never hide messages on a fresh render: a window that has no count yet
    -- always starts with at least one page.
    visible_count = size
  end

  local messages = sessions.get_messages(session)
  local total = #messages
  local visible
  if size then
    visible = math.min(total, visible_count)
  else
    -- Paging disabled: everything is rendered, and the count has to say so.
    visible = total
  end
  -- Keep the state truthful: `visible_count` may exceed the session size
  -- (a page step past the end) or still hold the default 50 for a 5-message
  -- session. Storing the rendered number makes both cases read back correctly
  -- and keeps load_more()'s "nothing left to load" check exact.
  visible_count = visible
  local offset = total - visible

  local lines, line_map = {}, {}
  if visible > 0 then
    lines, line_map =
      formatter.generate_buffer_with_map(messages, session, offset)
  end
  message_line_map = line_map

  -- Older messages are not rendered at all, so the first line has to say where
  -- they went. Every rendered message then sits one line lower.
  local hint = false
  if offset > 0 then
    hint = true
    table.insert(lines, 1, hint_line())
    for _, range in pairs(message_line_map) do
      range.start_line = range.start_line + 1
      range.end_line = range.end_line + 1
    end
  end

  util.buf_set_lines(result_buf, 0, -1, #lines > 0 and lines or { '' })

  -- Style the hint as chrome rather than conversation text. The extmark is
  -- re-applied on every render because buf_set_lines wipes the namespace
  -- together with the lines it replaces.
  vim.api.nvim_buf_clear_namespace(result_buf, HINT_NS, 0, -1)
  if hint then
    vim.api.nvim_buf_set_extmark(result_buf, HINT_NS, 0, 0, {
      end_row = 0,
      end_col = #lines[1],
      hl_group = (config.config.highlights or {}).result_hint or 'Comment',
    })
  end

  if sessions.is_in_progress(session) then
    local reasoning_content = sessions.get_progress_reasoning_content(session)
    local message = sessions.get_progress_message(session)
    if message or reasoning_content then
      local lines_progress = { '' }
      for _, l in
        ipairs(formatter.generate_message({
          role = 'assistant',
          content = message,
          reasoning_content = reasoning_content,
        }, session))
      do
        table.insert(lines_progress, l)
      end
      util.buf_set_lines(result_buf, -1, -1, lines_progress)
    end
  end

  -- Scroll to bottom after rendering new session content
  M.scroll_to_bottom()
end

--- Reveal one more page of older messages.
---
--- Only reacts when the cursor sits on the hint line: `<Enter>` is a reflex
--- key, and inserting a page from anywhere else would move content out from
--- under the reader. After loading, the cursor is put back on the hint line
--- (now still line 1, since the hint always stays at the top of the buffer),
--- so pressing `<Enter>` again walks further back without re-scrolling first.
--- @param session string Session ID
--- @return boolean True if older messages were rendered
function M.load_more(session)
  local size = page_size()
  if not size or not vim.api.nvim_win_is_valid(result_win) then
    return false
  end
  if rendered_session ~= session then
    return false
  end
  -- Line 1 is the hint only while older messages are hidden; a fully loaded
  -- session has a message there and must not consume <Enter>.
  if vim.api.nvim_win_get_cursor(result_win)[1] ~= 1 then
    return false
  end
  if visible_count >= #sessions.get_messages(session) then
    return false
  end

  visible_count = visible_count + size
  M.render(session)

  -- render() jumps to the bottom, and line 1 is the hint again after
  -- re-rendering (there are still hidden messages if this call was needed).
  -- Park the view on it so the freshly loaded page is what the reader sees
  -- next, and so the key stays repeatable.
  if vim.api.nvim_win_is_valid(result_win) then
    vim.api.nvim_win_set_cursor(result_win, { 1, 0 })
    vim.fn.winrestview({ topline = 1 })
  end

  return true
end

--- Delete the message at the current cursor position in the result window.
--- Looks up the message index from the line-to-message mapping,
--- removes it from the session, and re-renders.
--- @param session string Session ID
--- @return boolean True if a message was deleted
function M.delete_message_at_cursor(session)
  if not vim.api.nvim_win_is_valid(result_win) then
    return false
  end

  local cursor = vim.api.nvim_win_get_cursor(result_win)
  local line = cursor[1]

  -- When streaming is in progress, the last displayed block is the SSE
  -- streaming content, which is not a stored message (not in message_line_map).
  -- Skip it - only allow deleting stored messages above the streaming content.
  if sessions.is_in_progress(session) then
    local last_end = 0
    for _, range in pairs(message_line_map) do
      if range.end_line > last_end then
        last_end = range.end_line
      end
    end
    if line > last_end then
      return false
    end
  end

  -- Find which message this line belongs to. The keys are absolute indices, so
  -- the table is a holey array: after paging, the first rendered message is
  -- #messages - page_size + 1 and its key is nowhere near 1. ipairs() would
  -- stop at the very first gap and report "no message here" for every line, so
  -- this has to be a pairs() scan with the smallest match winning.
  local msg_index = nil
  for i, range in pairs(message_line_map) do
    if line >= range.start_line and line <= range.end_line then
      if not msg_index or i < msg_index then
        msg_index = i
      end
    end
  end

  if not msg_index then
    return false
  end

  -- Delete from session data
  sessions.delete_message(session, msg_index)
  require('chat.sessions.storage').write_cache(session)

  -- Re-render
  M.render(session)

  return true
end

return M

