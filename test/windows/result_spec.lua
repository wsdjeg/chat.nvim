local lu = require('luaunit')
local config = require('chat.config')
local result = require('chat.windows.result')
local sessions = require('chat.sessions')
local title = require('chat.windows.title')

local SESSION = 'sess-1'
local OTHER = 'sess-other'

TestWindowsResult = {}

function TestWindowsResult:setUp()
  config.setup({
    storage_dir = vim.fn.tempname(),
    allowed_path = vim.fs.normalize(vim.fn.getcwd()),
    border = 'single',
    auto_scroll = false,
    render_markdown = false,
    highlights = { title_badge = 'Normal', title = 'Normal' },
    winhighlight = '',
    -- Explicit so a previous test that disabled paging cannot leak in.
    result = { page_size = 50 },
  })
  result.close()
  self.deleted = {}

  sessions.get_messages = function() return {} end
  sessions.is_in_progress = function() return false end
  sessions.get_total_tokens = function() return 0, 0, 0 end
  sessions.get_session_title = function() return '' end
  sessions.get_progress_reasoning_content = function() return nil end
  sessions.get_progress_message = function() return nil end
  sessions.delete_message = function(_, idx)
    table.insert(self.deleted, idx)
  end

  self.buf = result.create_buffer(SESSION)
end

function TestWindowsResult:tearDown()
  result.close()
end

function TestWindowsResult:testCreateBuffer()
  lu.assertTrue(vim.api.nvim_buf_is_valid(self.buf))
  lu.assertEquals('markdown', vim.api.nvim_get_option_value('filetype', { buf = self.buf }))
end

function TestWindowsResult:testOpenWindow()
  local win = result.open_window(self.buf, 0, 0, 20, 80)
  lu.assertTrue(vim.api.nvim_win_is_valid(win))
end

function TestWindowsResult:testSetTitle()
  result.open_window(self.buf, 0, 0, 20, 80)
  sessions.get_session_title = function() return 'My Chat' end
  sessions.get_total_tokens = function() return 100, 40, 60 end
  result.set_title('chat.nvim', SESSION)
  lu.assertTrue(vim.api.nvim_win_is_valid(result.get_win()))
end

function TestWindowsResult:testScrollToBottom()
  result.open_window(self.buf, 0, 0, 20, 80)
  result.scroll_to_bottom()
  lu.assertTrue(vim.api.nvim_win_is_valid(result.get_win()))
end

function TestWindowsResult:testAutoScrollDisabled()
  lu.assertFalse(result.auto_scroll())
end

function TestWindowsResult:testOnMessageCurrentSession()
  result.on_message(SESSION, SESSION, { role = 'assistant', content = 'hi' })
  lu.assertTrue(vim.api.nvim_buf_is_valid(self.buf))
end

function TestWindowsResult:testOnMessageOtherSession()
  local before = vim.api.nvim_buf_line_count(self.buf)
  result.on_message(OTHER, SESSION, { role = 'assistant', content = 'hi' })
  lu.assertEquals(before, vim.api.nvim_buf_line_count(self.buf))
end

function TestWindowsResult:testPushText()
  result.push_text({ content = 'hello' })
  result.push_text({ content = ' world' })
  lu.assertTrue(vim.api.nvim_buf_is_valid(self.buf))
end

function TestWindowsResult:testPushTextNoBuffer()
  result.close()
  result.push_text({ content = 'x' })
end

function TestWindowsResult:testOnToolCallDone()
  result.on_tool_call_done(
    SESSION,
    SESSION,
    { { role = 'assistant', content = 'tool result' } }
  )
  lu.assertTrue(vim.api.nvim_buf_is_valid(self.buf))
end

function TestWindowsResult:testOnToolCallStart()
  result.on_tool_call_start(SESSION, SESSION, { role = 'assistant', content = 'calling tool' })
  lu.assertTrue(vim.api.nvim_buf_is_valid(self.buf))
end

function TestWindowsResult:testRender()
  sessions.get_messages = function() return { { role = 'assistant', content = 'a' } } end
  result.render(SESSION)
  lu.assertTrue(vim.api.nvim_buf_is_valid(self.buf))
end

function TestWindowsResult:testRenderNoBuffer()
  result.close()
  result.render(SESSION)
end

function TestWindowsResult:testDeleteMessageAtCursor()
  sessions.get_messages = function()
    return { { role = 'user', content = 'q', created = os.time() } }
  end
  local buf = result.create_buffer(SESSION)
  result.open_window(buf, 0, 0, 20, 80)
  vim.api.nvim_win_set_cursor(result.get_win(), { 1, 0 })
  local ok = result.delete_message_at_cursor(SESSION)
  lu.assertTrue(ok)
  lu.assertEquals(1, self.deleted[1])
end

function TestWindowsResult:testDeleteMessageAtCursorNoWindow()
  result.close()
  lu.assertFalse(result.delete_message_at_cursor(SESSION))
end

function TestWindowsResult:testClose()
  result.close()
  lu.assertFalse(vim.api.nvim_buf_is_valid(result.get_buf()))
end

function TestWindowsResult:testGetSetWinBuf()
  result.set_win(111)
  result.set_buf(222)
  lu.assertEquals(111, result.get_win())
  lu.assertEquals(222, result.get_buf())
end

function TestWindowsResult:testBuildTitleSinglePillHasNoConnector()
  sessions.get_session_title = function() return '' end
  sessions.get_total_tokens = function() return 0, 0, 0 end
  local chunks = result.build_title(SESSION, 'chat.nvim')
  -- badge + label + badge, nothing else
  lu.assertEquals(3, #chunks)
end

function TestWindowsResult:testBuildTitleConnectorFollowsSingleBorder()
  sessions.get_session_title = function() return 'My Chat' end
  sessions.get_total_tokens = function() return 100, 40, 60 end
  local chunks = result.build_title(SESSION, 'chat.nvim')
  -- two pills joined by one connector, so 3 + 1 + 3 chunks
  lu.assertEquals(7, #chunks)
  -- the gap continues the top border and borrows its highlight
  lu.assertEquals(string.rep('─', title.CONNECTOR_WIDTH), chunks[4][1])
  lu.assertEquals('FloatBorder', chunks[4][2])
end

function TestWindowsResult:testBuildTitleConnectorFollowsDoubleBorder()
  config.config.border = 'double'
  sessions.get_session_title = function() return 'My Chat' end
  sessions.get_total_tokens = function() return 100, 40, 60 end
  local chunks = result.build_title(SESSION, 'chat.nvim')
  lu.assertEquals(string.rep('═', title.CONNECTOR_WIDTH), chunks[4][1])
end

function TestWindowsResult:testBuildTitleConnectorFollowsBorderList()
  -- Neovim's 8-char border list: index 2 is the top edge
  config.config.border = { '╭', '═', '╮', '║', '╯', '═', '╰', '║' }
  sessions.get_session_title = function() return 'My Chat' end
  sessions.get_total_tokens = function() return 100, 40, 60 end
  local chunks = result.build_title(SESSION, 'chat.nvim')
  lu.assertEquals(string.rep('═', title.CONNECTOR_WIDTH), chunks[4][1])
end

function TestWindowsResult:testBuildTitleConnectorBlankForSolidBorder()
  config.config.border = 'solid'
  sessions.get_session_title = function() return 'My Chat' end
  sessions.get_total_tokens = function() return 100, 40, 60 end
  local chunks = result.build_title(SESSION, 'chat.nvim')
  -- 'solid' / 'shadow' / 'none' draw no top edge, so keep the gap blank
  lu.assertEquals(string.rep(' ', title.CONNECTOR_WIDTH), chunks[4][1])
end

function TestWindowsResult:testBuildTitleAppendsSpinnerFrame()
  -- Regression: the spinner used to be passed as the `text` fallback, so it
  -- disappeared as soon as the session had a title. It now comes from
  -- spinners.frame and must survive any title rebuild.
  sessions.get_session_title = function() return 'My Chat' end
  sessions.get_total_tokens = function() return 0, 0, 0 end
  package.loaded['chat.spinners'] = { frame = '⠋' }
  local chunks = result.build_title(SESSION, 'chat.nvim')
  lu.assertEquals(3, #chunks)
  lu.assertStrContains(chunks[2][1], 'My Chat')
  lu.assertStrContains(chunks[2][1], '⠋')
  package.loaded['chat.spinners'] = nil
end

function TestWindowsResult:testBuildTitleWithoutSpinnerFrame()
  sessions.get_session_title = function() return 'My Chat' end
  sessions.get_total_tokens = function() return 0, 0, 0 end
  package.loaded['chat.spinners'] = { frame = nil }
  local chunks = result.build_title(SESSION, 'chat.nvim')
  lu.assertEquals(' My Chat ', chunks[2][1])
  package.loaded['chat.spinners'] = nil
end

--- Build `count` distinct one-line messages so line math stays predictable:
--- every message renders as header + content + blank = 3 lines.
local function build_messages(count)
  local messages = {}
  for i = 1, count do
    messages[i] = {
      role = 'user',
      content = 'msg ' .. i,
      created = os.time(),
    }
  end
  return messages
end

local function first_line()
  return vim.api.nvim_buf_get_lines(result.get_buf(), 0, 1, false)[1]
end

function TestWindowsResult:testRenderKeepsOnlyLastPage()
  sessions.get_messages = function() return build_messages(60) end
  local buf = result.create_buffer(SESSION)
  result.open_window(buf, 0, 0, 20, 80)

  lu.assertEquals(50, result.get_visible_count(), 'one page of 50')
  lu.assertTrue(
    vim.startswith(vim.trim(first_line()), '↑'),
    'older messages hidden -> line 1 is the paging hint, got: '
      .. tostring(first_line())
  )
end

function TestWindowsResult:testRenderShortSessionHasNoHint()
  sessions.get_messages = function() return build_messages(5) end
  local buf = result.create_buffer(SESSION)
  result.open_window(buf, 0, 0, 20, 80)

  lu.assertEquals(5, result.get_visible_count())
  lu.assertFalse(
    vim.startswith(vim.trim(first_line()), '↑'),
    'nothing hidden -> line 1 is a message, got: ' .. tostring(first_line())
  )
end

function TestWindowsResult:testLoadMoreGrowsOnePage()
  sessions.get_messages = function() return build_messages(120) end
  local buf = result.create_buffer(SESSION)
  result.open_window(buf, 0, 0, 20, 80)

  lu.assertEquals(50, result.get_visible_count())
  vim.api.nvim_win_set_cursor(result.get_win(), { 1, 0 })
  lu.assertTrue(result.load_more(SESSION), 'cursor on the hint line loads a page')
  lu.assertEquals(100, result.get_visible_count())

  -- Still hidden, so the hint stays on line 1 and stays repeatable.
  lu.assertTrue(vim.startswith(vim.trim(first_line()), '↑'))
  vim.api.nvim_win_set_cursor(result.get_win(), { 1, 0 })
  lu.assertTrue(result.load_more(SESSION))
  lu.assertEquals(120, result.get_visible_count(), 'clamped to the session size')
  lu.assertFalse(
    vim.startswith(vim.trim(first_line()), '↑'),
    'everything loaded -> the hint disappears'
  )
end

function TestWindowsResult:testLoadMoreIgnoresCursorElsewhere()
  sessions.get_messages = function() return build_messages(120) end
  local buf = result.create_buffer(SESSION)
  result.open_window(buf, 0, 0, 20, 80)

  vim.api.nvim_win_set_cursor(result.get_win(), { 10, 0 })
  lu.assertFalse(
    result.load_more(SESSION),
    '<Enter> off the hint line must not scroll content away'
  )
  lu.assertEquals(50, result.get_visible_count())
end

function TestWindowsResult:testLoadMoreNoOpWhenNothingHidden()
  sessions.get_messages = function() return build_messages(5) end
  local buf = result.create_buffer(SESSION)
  result.open_window(buf, 0, 0, 20, 80)

  vim.api.nvim_win_set_cursor(result.get_win(), { 1, 0 })
  lu.assertFalse(result.load_more(SESSION))
end

function TestWindowsResult:testPagingDisabledRendersEverything()
  config.config.result = { page_size = 0 }
  sessions.get_messages = function() return build_messages(80) end
  local buf = result.create_buffer(SESSION)
  result.open_window(buf, 0, 0, 20, 80)

  lu.assertNil(result.page_size(), '0 disables paging')
  lu.assertEquals(80, result.get_visible_count())
  lu.assertFalse(vim.startswith(vim.trim(first_line()), '↑'))
  vim.api.nvim_win_set_cursor(result.get_win(), { 1, 0 })
  lu.assertFalse(result.load_more(SESSION))
end

function TestWindowsResult:testDeleteAfterPagingUsesAbsoluteIndex()
  -- Regression guard: `dd` used to index the rendered slice. With one page
  -- hidden, that deleted message 1 instead of the message under the cursor.
  -- Messages 1..10 are hidden, so the first rendered one is #11.
  sessions.get_messages = function() return build_messages(60) end
  local buf = result.create_buffer(SESSION)
  result.open_window(buf, 0, 0, 20, 80)

  -- Line 1 is the hint, so the oldest rendered message starts at line 2.
  vim.api.nvim_win_set_cursor(result.get_win(), { 2, 0 })
  lu.assertTrue(result.delete_message_at_cursor(SESSION))
  lu.assertEquals(11, self.deleted[1], 'absolute index, not the slice index')
end

function TestWindowsResult:testDeleteOnHintLineDoesNothing()
  sessions.get_messages = function() return build_messages(60) end
  local buf = result.create_buffer(SESSION)
  result.open_window(buf, 0, 0, 20, 80)

  vim.api.nvim_win_set_cursor(result.get_win(), { 1, 0 })
  lu.assertFalse(
    result.delete_message_at_cursor(SESSION),
    'the hint line is chrome, not a message'
  )
  lu.assertEquals(0, #self.deleted)
end

function TestWindowsResult:testRenderAppendsToLoadedPage()
  -- Streaming appends must not collapse the window back to one page: the user
  -- loaded history on purpose, so the count has to survive the increment.
  sessions.get_messages = function() return build_messages(60) end
  local buf = result.create_buffer(SESSION)
  result.open_window(buf, 0, 0, 20, 80)

  vim.api.nvim_win_set_cursor(result.get_win(), { 1, 0 })
  lu.assertTrue(result.load_more(SESSION))
  lu.assertEquals(60, result.get_visible_count())

  result.on_message(SESSION, SESSION, {
    role = 'assistant',
    content = 'streamed',
    created = os.time(),
  })
  lu.assertEquals(
    60,
    result.get_visible_count(),
    'pure append leaves the page count untouched'
  )
end

function TestWindowsResult:testCloseResetsPagingState()
  sessions.get_messages = function() return build_messages(120) end
  local buf = result.create_buffer(SESSION)
  result.open_window(buf, 0, 0, 20, 80)
  vim.api.nvim_win_set_cursor(result.get_win(), { 1, 0 })
  lu.assertTrue(result.load_more(SESSION))
  lu.assertEquals(100, result.get_visible_count())

  result.close()
  lu.assertEquals(0, result.get_visible_count(), 'reopened window starts over')
end

return TestWindowsResult

