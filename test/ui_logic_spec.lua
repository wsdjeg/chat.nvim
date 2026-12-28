-- Coverage for lua/chat/{formatter,preview,context,queue,spinners}.lua
-- and lua/chat/sessions/nudge.lua
local lu = require('luaunit')
local config = require('chat.config')

local formatter = require('chat.formatter')
local preview = require('chat.preview')
local context = require('chat.context')
local queue = require('chat.queue')

local real_windows = package.loaded['chat.windows'] or require('chat.windows')
local real_sessions = package.loaded['chat.sessions'] or require('chat.sessions')
local real_protocol = package.loaded['chat.protocol']
if not real_protocol then
  real_protocol = require('chat.protocol')
end

local function wait_schedule(ms)
  vim.wait(ms or 200, function()
    return false
  end, 20)
end

TestFormatter = {}

function TestFormatter:test_user_message()
  local lines = formatter.generate_message({
    role = 'user',
    content = 'line1\nline2',
    created = os.time(),
  })
  lu.assertStrContains(lines[1], '👤 You: line1')
  lu.assertEquals(lines[2], 'line2')
  lu.assertEquals(lines[#lines], '')
end

function TestFormatter:test_custom_names()
  -- custom display names from the `names` config
  local saved = config.config.names
  config.config.names = { bot = 'Nova', user = 'Tester' }
  local user_lines = formatter.generate_message({
    role = 'user',
    content = 'hi',
    created = os.time(),
  })
  lu.assertStrContains(user_lines[1], '👤 Tester: hi')
  local bot_lines = formatter.generate_message({
    role = 'assistant',
    content = 'hello',
    created = os.time(),
  })
  lu.assertStrContains(bot_lines[1], '🤖 Nova:')
  config.config.names = saved
end

function TestFormatter:test_assistant_message()
  local lines = formatter.generate_message({
    role = 'assistant',
    content = 'hello\nworld',
    created = os.time(),
  })
  lu.assertStrContains(lines[1], '🤖 Bot:')
  lu.assertEquals(lines[3], 'hello')
  lu.assertEquals(lines[4], 'world')
end

function TestFormatter:test_assistant_with_reasoning()
  local lines = formatter.generate_message({
    role = 'assistant',
    reasoning_content = 'hmm\nlet me think',
    content = 'answer',
    created = os.time(),
  })
  lu.assertStrContains(lines[1], 'thinking ...')
  lu.assertEquals(lines[3], '> hmm')
  lu.assertEquals(lines[4], '> let me think')
  -- content follows after blank line
  lu.assertEquals(lines[6], 'answer')
end

function TestFormatter:test_assistant_tool_calls()
  local sid = real_sessions.new()
  local lines = formatter.generate_message({
    role = 'assistant',
    content = 'using tools',
    tool_calls = {
      {
        id = 't1',
        ['function'] = { name = 'get_time', arguments = '{}' },
      },
      -- nil entries are skipped via goto continue
    },
    created = os.time(),
  }, sid)
  local joined = table.concat(lines, '\n')
  lu.assertStrContains(joined, '🔧 Executing tool')
  lu.assertStrContains(joined, 'get_time')
end

function TestFormatter:test_assistant_tool_call_nil_entry()
  local sid = real_sessions.new()
  local calls = {}
  calls[1] = {
    id = 't1',
    ['function'] = { name = 'get_time', arguments = '{}' },
  }
  -- sparse array with nil hole
  local lines = formatter.generate_message({
    role = 'assistant',
    tool_calls = { calls[1], nil },
    created = os.time(),
  }, sid)
  lu.assertStrContains(table.concat(lines, '\n'), 'get_time')
end

function TestFormatter:test_tool_call_multiline_message_is_flush_left()
  local sid = real_sessions.new()
  local lines = formatter.generate_message({
    role = 'assistant',
    tool_calls = {
      {
        id = 't1',
        ['function'] = {
          name = 'git_commit',
          arguments = vim.json.encode({
            amend = true,
            message = 'refactor: unify naming\n\n- first point',
          }),
        },
      },
    },
    created = os.time(),
  }, sid)
  local joined = table.concat(lines, '\n')
  lu.assertStrContains(joined, 'git_commit amend=true message=')
  -- the block is drawn from column 0, not indented under the header prefix
  lu.assertStrContains(joined, '\n> refactor: unify naming')
  lu.assertStrContains(joined, '\n>\n')
  lu.assertStrContains(joined, '\n> - first point')
end

function TestFormatter:test_tool_error_message()
  local lines = formatter.generate_message({
    role = 'tool',
    tool_call_state = { error = 'boom\nline2' },
    created = os.time(),
  })
  lu.assertStrContains(lines[1], '❌ : Tool Error: boom')
  -- continuation lines are indented to align with the base prefix
  lu.assertStrContains(lines[2], 'line2')
end

function TestFormatter:test_tool_success_message()
  local lines = formatter.generate_message({
    role = 'tool',
    tool_call_state = { name = 'read_file' },
    created = os.time(),
  })
  lu.assertStrContains(lines[1], '✅ Tool execution complete: read_file')
end

function TestFormatter:test_tool_success_no_state()
  local lines = formatter.generate_message({
    role = 'tool',
    created = os.time(),
  })
  lu.assertStrContains(lines[1], 'Tool execution complete: ')
end

function TestFormatter:test_plain_content_fallback()
  local lines = formatter.generate_message({
    role = 'custom-role',
    content = 'plain\ntext',
    created = os.time(),
  })
  lu.assertEquals(lines, { 'plain', 'text' })
end

function TestFormatter:test_on_complete_without_usage()
  -- role nil: completion notices bypass the assistant branch
  local lines = formatter.generate_message({
    on_complete = true,
    created = os.time(),
  })
  lu.assertStrContains(lines[1], '✅ Completed')
  lu.assertNil(lines[1]:find('Tokens'))
end

function TestFormatter:test_on_complete_with_usage()
  local lines = formatter.generate_message({
    on_complete = true,
    usage = {
      total_tokens = 1500,
      prompt_tokens = 1000,
      completion_tokens = 500,
    },
    created = os.time(),
  })
  lu.assertStrContains(lines[1], 'Tokens: 1.5K (1.0K↑/500↓)')
end

function TestFormatter:test_on_complete_with_cached_tokens()
  local lines = formatter.generate_message({
    on_complete = true,
    usage = {
      total_tokens = 1000,
      prompt_tokens = 1000,
      completion_tokens = 0,
      prompt_tokens_details = { cached_tokens = 400 },
    },
    created = os.time(),
  })
  lu.assertStrContains(lines[1], '💾 40%')
end

function TestFormatter:test_on_complete_cached_tokens_other_providers()
  -- DeepSeek reports prompt_cache_hit_tokens
  local lines = formatter.generate_message({
    on_complete = true,
    usage = {
      total_tokens = 2000,
      prompt_tokens = 2000,
      completion_tokens = 0,
      prompt_cache_hit_tokens = 1500,
    },
    created = os.time(),
  })
  lu.assertStrContains(lines[1], '💾 75%')

  -- Anthropic reports cache_read_input_tokens
  lines = formatter.generate_message({
    on_complete = true,
    usage = {
      total_tokens = 4000,
      prompt_tokens = 4000,
      completion_tokens = 0,
      cache_read_input_tokens = 1000,
    },
    created = os.time(),
  })
  lu.assertStrContains(lines[1], '💾 25%')
end

function TestFormatter:test_on_complete_ignores_non_table_usage()
  local lines = formatter.generate_message({
    on_complete = true,
    usage = vim.NIL,
    created = os.time(),
  })
  lu.assertStrContains(lines[1], '✅ Completed')
  lu.assertNil(lines[1]:find('Tokens'))
end

function TestFormatter:test_error_message()
  local lines = formatter.generate_message({
    role = nil,
    error = 'oops\nsecond line',
    created = os.time(),
  })
  lu.assertStrContains(lines[1], '❌ : oops')
  lu.assertStrContains(lines[2], 'second line')
end

function TestFormatter:test_empty_message()
  -- assistant with no content still renders header + blank line
  local lines = formatter.generate_message({ role = 'assistant' }, 'x')
  lu.assertEquals(#lines, 2)
  lu.assertEquals(lines[2], '')
end

function TestFormatter:test_generate_buffer()
  local lines = formatter.generate_buffer({
    { role = 'user', content = 'q', created = os.time() },
    { role = 'assistant', content = 'a', created = os.time() },
  }, 'x')
  lu.assertTrue(#lines >= 4)
end

function TestFormatter:test_generate_preview_keeps_only_the_newest_page()
  -- The picker preview is a scratch buffer rebuilt on every cursor move, so it
  -- formats one page instead of the whole history.
  local saved = config.config.result
  config.config.result = { page_size = 2 }
  local ok, err = pcall(function()
    -- `unique-N` markers, not `m1`..`m10`: `m1` is a prefix of `m10`, so a
    -- substring assertion would pass even when the old pages leaked through.
    local function marker(i)
      return 'unique-' .. i .. '-end'
    end

    local messages = {}
    for i = 1, 10 do
      table.insert(messages, {
        role = 'user',
        content = marker(i),
        created = os.time(),
      })
    end

    local lines = formatter.generate_preview(messages, 'x')
    local joined = table.concat(lines, '\n')

    lu.assertStrContains(lines[1], '8 earlier messages hidden')
    lu.assertEquals('', lines[2], 'hint is followed by a blank line')

    -- Only the two newest messages are rendered.
    lu.assertStrContains(joined, marker(9))
    lu.assertStrContains(joined, marker(10))
    for i = 1, 8 do
      lu.assertNotStrContains(joined, marker(i))
    end

    -- The page is exactly a tail of the full render: paging hides rows, it
    -- never reformats them.
    local tail = formatter.generate_buffer({ messages[9], messages[10] }, 'x')
    for i = 1, #tail do
      lu.assertEquals(tail[i], lines[#lines - #tail + i])
    end
    lu.assertTrue(
      #formatter.generate_buffer(messages, 'x') > #lines,
      'the full render is longer than the page'
    )
  end)
  config.config.result = saved
  if not ok then
    error(err)
  end
end

function TestFormatter:test_generate_preview_renders_everything_when_paging_disabled()
  -- `result.page_size = 0` means "no paging", the behaviour before paging
  -- existed: no hint line, and the whole session is rendered.
  local saved = config.config.result
  config.config.result = { page_size = 0 }
  local ok, err = pcall(function()
    local messages = {}
    for i = 1, 3 do
      table.insert(messages, {
        role = 'user',
        content = 'm' .. i,
        created = os.time(),
      })
    end

    local lines = formatter.generate_preview(messages, 'x')
    lu.assertEquals(
      formatter.generate_buffer(messages, 'x'),
      lines,
      'paging disabled renders the whole session'
    )
    lu.assertNotStrContains(table.concat(lines, '\n'), 'hidden')
  end)
  config.config.result = saved
  if not ok then
    error(err)
  end
end

function TestFormatter:test_generate_preview_has_no_hint_for_a_short_session()
  local messages = {
    { role = 'user', content = 'only', created = os.time() },
  }
  local lines = formatter.generate_preview(messages, 'x')
  lu.assertEquals(formatter.generate_buffer(messages, 'x'), lines)
  lu.assertNotStrContains(table.concat(lines, '\n'), 'hidden')
end

function TestFormatter:test_generate_buffer_with_map()
  local messages = {
    { role = 'user', content = 'q1\nq2', created = os.time() },
    { role = 'assistant', content = 'a', created = os.time() },
  }
  local lines, map = formatter.generate_buffer_with_map(messages, 'x')
  lu.assertEquals(#map, 2)
  lu.assertEquals(map[1].start_line, 1)
  lu.assertEquals(map[1].end_line, 3, 'user msg = header + content + blank')
  lu.assertEquals(map[2].start_line, 4)
  lu.assertEquals(map[2].end_line, #lines)
end

function TestFormatter:test_generate_buffer_with_map_offset_keeps_absolute_keys()
  -- Regression guard for result-window paging: a rendered page must still be
  -- addressable by the absolute message index, because that is what
  -- delete_message() and the session array use.
  local messages = {
    { role = 'user', content = 'm1', created = os.time() },
    { role = 'user', content = 'm2', created = os.time() },
    { role = 'user', content = 'm3', created = os.time() },
  }
  local lines, map = formatter.generate_buffer_with_map(messages, 'x', 2)
  lu.assertEquals(#formatter.generate_message(messages[3], 'x'), #lines,
    'only the last message is rendered')
  lu.assertNil(map[1], 'skipped messages have no entry')
  lu.assertNil(map[2])
  lu.assertNotNil(map[3])
  lu.assertEquals(1, map[3].start_line, 'numbering restarts inside the slice')
  lu.assertEquals(#lines, map[3].end_line)

  -- The sliced render must equal the tail of the full render, line for line:
  -- paging hides rows, it never reformats them.
  local full_lines = formatter.generate_buffer_with_map(messages, 'x')
  for i = 1, #lines do
    lu.assertEquals(full_lines[#full_lines - #lines + i], lines[i])
  end
end

TestPreview = {}

function TestPreview:test_generate_html_minimal()
  local html = preview.generate_html({
    id = 'sess-1',
    provider = 'openai',
    model = 'gpt-x',
    cwd = '/tmp/x',
    prompt = 'be <helpful>',
    messages = {},
  })
  lu.assertStrContains(html, '<!DOCTYPE html>')
  lu.assertStrContains(html, 'sess-1')
  lu.assertStrContains(html, 'be &lt;helpful&gt;')
end

function TestPreview:test_generate_html_defaults()
  local html = preview.generate_html({})
  lu.assertStrContains(html, 'unknown')
end

function TestPreview:test_generate_html_message_roles()
  local html = preview.generate_html({
    id = 's',
    messages = {
      { role = 'user', content = 'hi', created = os.time() },
      { role = 'assistant', content = 'hello', created = os.time() },
      { role = 'tool', content = 'result', created = os.time() },
      { role = nil, created = os.time() },
    },
  })
  lu.assertStrContains(html, '👤 You')
  lu.assertStrContains(html, '🤖 Bot')
  lu.assertStrContains(html, '🔧 tool')
  lu.assertStrContains(html, 'role-unknown')
end

function TestPreview:test_generate_html_custom_names()
  -- HTML preview uses the same `names` config as the chat window
  local saved = config.config.names
  config.config.names = { bot = 'Nova', user = 'Tester' }
  local html = preview.generate_html({
    id = 's',
    messages = {
      { role = 'user', content = 'hi', created = os.time() },
      { role = 'assistant', content = 'hello', created = os.time() },
    },
  })
  lu.assertStrContains(html, '👤 Tester')
  lu.assertStrContains(html, '🤖 Nova')
  config.config.names = saved
end

function TestPreview:test_generate_html_reasoning_and_tools()
  local html = preview.generate_html({
    id = 's',
    messages = {
      {
        role = 'assistant',
        reasoning_content = 'deep thought',
        content = 'ans',
        tool_calls = {
          { ['function'] = { name = 'read_file', arguments = '{"filepath":"x"}' } },
          { ['function'] = { name = 'bad_tool', arguments = 'not json' } },
        },
        created = os.time(),
      },
    },
  })
  lu.assertStrContains(html, 'deep thought')
  lu.assertStrContains(html, 'read_file')
  lu.assertStrContains(html, 'not json')
end

function TestPreview:test_generate_html_usage_cached_deepseek()
  -- cache hits from non-OpenAI providers must reach the exported HTML
  local html = preview.generate_html({
    id = 's',
    messages = {
      {
        role = 'assistant',
        content = 'hi',
        on_complete = true,
        usage = {
          total_tokens = 1000,
          prompt_tokens = 1000,
          completion_tokens = 0,
          prompt_cache_hit_tokens = 500,
        },
        created = os.time(),
      },
    },
  })
  lu.assertStrContains(html, 'Tokens: 1000 (1000↑/0↓)')
  lu.assertStrContains(html, 'Cached: 500 tokens (50%)')
end

function TestPreview:test_generate_html_usage_without_cache()
  local html = preview.generate_html({
    id = 's',
    messages = {
      {
        role = 'assistant',
        content = 'hi',
        on_complete = true,
        usage = { total_tokens = 10, prompt_tokens = 10 },
        created = os.time(),
      },
    },
  })
  lu.assertStrContains(html, 'Tokens: 10 (10↑/0↓)')
  lu.assertNil(html:find('Cached:', 1, true))
end

function TestPreview:test_generate_html_tool_error_and_result()
  local html = preview.generate_html({
    id = 's',
    messages = {
      { role = 'tool', tool_call_state = { error = 'failed!' }, created = os.time() },
      { role = 'tool', tool_call_state = { name = 'git_add' }, content = 'ok', created = os.time() },
    },
  })
  lu.assertStrContains(html, 'Tool Error')
  lu.assertStrContains(html, 'failed!')
  lu.assertStrContains(html, 'Tool execution complete: git_add')
end

function TestPreview:test_generate_html_complete_and_error()
  local html = preview.generate_html({
    id = 's',
    messages = {
      {
        role = 'assistant',
        on_complete = true,
        usage = {
          total_tokens = 100,
          prompt_tokens = 60,
          completion_tokens = 40,
          prompt_tokens_details = { cached_tokens = 30 },
        },
        created = os.time(),
      },
      { role = 'assistant', error = 'boom', created = os.time() },
    },
  })
  lu.assertStrContains(html, 'Tokens: 100 (60↑/40↓)')
  lu.assertStrContains(html, 'Cached: 30 tokens (50%)')
  lu.assertStrContains(html, 'boom')
end

function TestPreview:test_markdown_code_blocks()
  local html = preview.generate_html({
    id = 's',
    messages = {
      { role = 'assistant', content = 'Look:\n```lua\nprint("hi")\n```\ndone', created = os.time() },
    },
  })
  lu.assertStrContains(html, '<pre><code class="language-lua">')
  lu.assertStrContains(html, 'print(&quot;hi&quot;)')
  lu.assertStrContains(html, 'done')
end

function TestPreview:test_inline_markdown()
  local html = preview.generate_html({
    id = 's',
    messages = {
      { role = 'assistant', content = '**bold** *ital* `code`', created = os.time() },
    },
  })
  lu.assertStrContains(html, '<strong>bold</strong>')
  lu.assertStrContains(html, '<em>ital</em>')
  lu.assertStrContains(html, '<code class="inline-code">code</code>')
end

function TestPreview:test_unterminated_code_block()
  local html = preview.generate_html({
    id = 's',
    messages = {
      { role = 'assistant', content = 'text\n```lua\ncode without end', created = os.time() },
    },
  })
  -- unterminated block is treated as plain text, not a code block
  lu.assertFalse(html:find('language%-lua', 1, false) ~= nil)
  lu.assertStrContains(html, 'code without end')
end

function TestPreview:test_code_block_no_language()
  local html = preview.generate_html({
    id = 's',
    messages = {
      { role = 'assistant', content = '```\nplain code\n```', created = os.time() },
    },
  })
  lu.assertStrContains(html, 'language-plaintext')
end

-- ─── Mobile / narrow-viewport layout ─────────────────────────────────────
-- Regression: a single long unbroken token (API request id, URL, tool
-- output line) used to stretch the message cards past the window edge on
-- phones, and the cards did not all inherit the width of their parent.
TestPreviewLayout = {}

local function css_style(html)
  return html:match('<style>(.-)</style>') or ''
end

--- All declaration blocks whose header ends with `selector {`, searched in a
--- raw CSS string (the whole <style> body, or a slice such as a media query).
--- A selector can appear more than once: in the shared width-constraint list
--- (which ends with the last selector), in its own rule, and inside a media
--- query. Callers below therefore assert "some block declares X" instead of
--- assuming a single canonical block.
local function css_blocks(style, selector)
  local blocks, pos = {}, 1
  while true do
    local start = style:find(selector .. ' {', pos, true)
    if not start then
      break
    end
    local stop = style:find('}', start, true)
    table.insert(blocks, style:sub(start, stop or #style))
    pos = start + 1
  end
  return blocks
end

local function assert_css(style, selector, decl)
  for _, block in ipairs(css_blocks(style, selector)) do
    if block:find(decl, 1, true) then
      return
    end
  end
  lu.fail(string.format('%s must declare %q', selector, decl))
end

function TestPreviewLayout:test_viewport_meta_allows_mobile_width()
  local html = preview.generate_html({ id = 's', messages = {} })
  lu.assertStrContains(html, 'width=device-width')
  lu.assertStrContains(html, 'viewport-fit=cover')
end

function TestPreviewLayout:test_error_card_breaks_long_tokens()
  -- "request_id=..." has no spaces: only `overflow-wrap: anywhere`
  -- (or break-word with a zero-min-content layout) keeps it in the card.
  local long_id = 'req_' .. string.rep('0123456789abcdef', 4)
  local html = preview.generate_html({
    id = 's',
    messages = {
      {
        role = 'assistant',
        error = 'API Error 400: ' .. long_id,
        created = os.time(),
      },
    },
  })
  lu.assertStrContains(html, long_id)
  lu.assertStrContains(html, '<div class="error-message">')
  assert_css(css_style(html), '.error-message', 'overflow-wrap: anywhere')
end

function TestPreviewLayout:test_all_text_blocks_break_long_tokens()
  local html = preview.generate_html({ id = 's', messages = {} })
  local style = css_style(html)
  local selectors = {
    '.message-content',
    '.reasoning-content',
    '.tool-arguments',
    '.tool-result-content',
    '.tool-error',
    '.meta-value',
    '.meta-value-scrollable',
    '.tool-call-header',
    '.tool-result-header',
    '.error-message',
  }
  for _, selector in ipairs(selectors) do
    assert_css(style, selector, 'overflow-wrap: anywhere')
  end
end

function TestPreviewLayout:test_cards_respect_parent_width()
  local html = preview.generate_html({ id = 's', messages = {} })
  local style = css_style(html)
  -- one shared constraint list covers every message component, so they do
  -- not each need their own ad-hoc width rule
  lu.assertStrContains(style, 'max-width: 100%;\n      min-width: 0;')
  for _, selector in ipairs({
    '.messages',
    '.message',
    '.message-content',
    '.reasoning-content',
    '.tool-calls',
    '.tool-arguments',
    '.tool-result',
    '.tool-result-content',
    '.tool-error',
    '.on-complete',
    '.error-message',
  }) do
    lu.assertTrue(
      #css_blocks(style, selector) > 0,
      selector .. ' is width-constrained'
    )
  end
end

function TestPreviewLayout:test_container_and_grid_do_not_force_overflow()
  local html = preview.generate_html({ id = 's', messages = {} })
  local style = css_style(html)
  assert_css(style, '.container', 'width: 100%')
  assert_css(style, '.container', 'max-width: 1200px')
  -- minmax(200px, 1fr) alone overflows when the viewport is narrower than
  -- 200px + padding; min() clamps the track to the available width.
  assert_css(style, '.session-meta', 'minmax(min(200px, 100%), 1fr)')
end

function TestPreviewLayout:test_mobile_media_query_uses_available_width()
  local html = preview.generate_html({ id = 's', messages = {} })
  local style = css_style(html)
  local media = style:find('@media (max-width: 640px)', 1, true)
  lu.assertNotNil(media, 'mobile breakpoint present')
  local mobile = style:sub(media)
  assert_css(mobile, 'body', 'padding: 10px')
  assert_css(mobile, '.session-meta', 'grid-template-columns: 1fr')
  assert_css(mobile, '.message', 'padding: 12px')
end

function TestPreviewLayout:test_code_blocks_scroll_instead_of_expanding()
  -- code keeps `white-space: pre` and scrolls inside its own card; it must
  -- not wrap nor widen the page
  local html = preview.generate_html({ id = 's', messages = {} })
  local style = css_style(html)
  assert_css(style, '.message-content pre', 'overflow-x: auto')
  assert_css(style, '.message-content pre code', 'white-space: pre')
  assert_css(style, '.message-content pre code', 'overflow-wrap: normal')
end

function TestPreviewLayout:test_tables_scroll_instead_of_expanding()
  -- a wide table gets its own horizontal scroll box, like a code block: it
  -- must not stretch the message card past the viewport
  local html = preview.generate_html({ id = 's', messages = {} })
  local style = css_style(html)
  assert_css(style, '.table-wrap', 'overflow-x: auto')
  assert_css(style, '.table-wrap', 'max-width: 100%')
  -- the message body keeps `white-space: pre-wrap`, which would otherwise put
  -- a blank line between every table row
  assert_css(style, '.message-content table.md-table', 'white-space: normal')
end

-- ─── Markdown tables ─────────────────────────────────────────────────────

TestPreviewTables = {}

--- Render one assistant message whose content is `content`, return the HTML.
local function preview_html(content)
  return preview.generate_html({
    id = 's',
    messages = { { role = 'assistant', content = content, created = os.time() } },
  })
end

function TestPreviewTables:test_renders_a_gfm_table()
  local html = preview_html('| Tool | Kind |\n| --- | --- |\n| read_file | file |\n| git_status | git |')
  lu.assertStrContains(html, '<table class="md-table">')
  lu.assertStrContains(html, '<thead><tr>')
  lu.assertStrContains(html, '<th>Tool</th>')
  lu.assertStrContains(html, '<th>Kind</th>')
  lu.assertStrContains(html, '<td>read_file</td>')
  lu.assertStrContains(html, '<td>git_status</td>')
  lu.assertStrContains(html, '</tbody></table></div>')
  -- the pipe syntax itself is gone
  lu.assertNotStrContains(html, '| --- |')
end

function TestPreviewTables:test_column_alignment()
  local html = preview_html(
    '| left | center | right | plain |\n'
      .. '| :--- | :---: | ---: | --- |\n'
      .. '| a | b | c | d |'
  )
  lu.assertStrContains(html, '<th style="text-align: left">left</th>')
  lu.assertStrContains(html, '<th style="text-align: center">center</th>')
  lu.assertStrContains(html, '<th style="text-align: right">right</th>')
  lu.assertStrContains(html, '<th>plain</th>')
  -- the body cells carry the same alignment as their header
  lu.assertStrContains(html, '<td style="text-align: right">c</td>')
  lu.assertStrContains(html, '<td>d</td>')
end

function TestPreviewTables:test_table_without_outer_pipes()
  local html = preview_html('a | b\n--- | ---\n1 | 2')
  lu.assertStrContains(html, '<th>a</th>')
  lu.assertStrContains(html, '<th>b</th>')
  lu.assertStrContains(html, '<td>1</td>')
  lu.assertStrContains(html, '<td>2</td>')
end

function TestPreviewTables:test_escaped_pipe_stays_in_the_cell()
  local html = preview_html('| expr | note |\n| --- | --- |\n| a \\| b | or |')
  lu.assertStrContains(html, '<td>a | b</td>')
  lu.assertStrContains(html, '<td>or</td>')
end

function TestPreviewTables:test_table_cells_support_inline_markdown()
  local html = preview_html('| **bold** | `code` |\n| --- | --- |\n| x | y |')
  lu.assertStrContains(html, '<th><strong>bold</strong></th>')
  lu.assertStrContains(html, '<th><code class="inline-code">code</code></th>')
end

function TestPreviewTables:test_table_cells_are_html_escaped()
  local html = preview_html('| html |\n| --- |\n| <script>alert(1)</script> |')
  lu.assertStrContains(html, '&lt;script&gt;')
  lu.assertNotStrContains(html, '<script>alert(1)</script>')
end

function TestPreviewTables:test_prose_around_a_table_survives()
  local html = preview_html('before\n\n| a |\n| --- |\n| 1 |\n\nafter')
  lu.assertStrContains(html, 'before')
  lu.assertStrContains(html, 'after')
  lu.assertStrContains(html, '<table class="md-table">')
end

function TestPreviewTables:test_ragged_rows_are_padded_to_the_header()
  -- a short row would otherwise shift the columns; a long one would overflow
  local html = preview_html('| a | b |\n| --- | --- |\n| 1 |\n| 1 | 2 | 3 |')
  lu.assertStrContains(html, '<tr><td>1</td><td></td></tr>')
  lu.assertStrContains(html, '<tr><td>1</td><td>2</td></tr>')
  lu.assertNotStrContains(html, '<td>3</td>')
end

function TestPreviewTables:test_horizontal_rule_is_not_a_table()
  -- `---` alone has no pipe, so it must stay plain text
  local html = preview_html('title\n---\nbody')
  lu.assertNotStrContains(html, '<table')
  lu.assertStrContains(html, 'title')
  lu.assertStrContains(html, '---')
end

function TestPreviewTables:test_delimiter_without_pipe_is_not_a_table()
  local html = preview_html('| a | b |\n---\n| 1 | 2 |')
  lu.assertNotStrContains(html, '<table')
end

function TestPreviewTables:test_table_inside_a_code_fence_stays_code()
  local html = preview_html('```markdown\n| a | b |\n| --- | --- |\n| 1 | 2 |\n```')
  lu.assertNotStrContains(html, '<table')
  lu.assertStrContains(html, 'language-markdown')
  lu.assertStrContains(html, '| a | b |')
end

function TestPreviewTables:test_column_count_mismatch_is_not_a_table()
  local html = preview_html('| a | b | c |\n| --- | --- |\n| 1 | 2 | 3 |')
  lu.assertNotStrContains(html, '<table')
end

function TestPreviewTables:test_header_without_body_rows_still_renders()
  local html = preview_html('| a | b |\n| --- | --- |')
  lu.assertStrContains(html, '<table class="md-table">')
  lu.assertStrContains(html, '<th>a</th>')
  lu.assertNotStrContains(html, '<tbody>')
end

-- ─── Markdown headings ───────────────────────────────────────────────────

TestPreviewHeadings = {}

function TestPreviewHeadings:test_atx_levels_become_h_tags()
  local html = preview_html(
    '# Title\n\n## Status\n\n### Don\'t store it\n\ntext'
  )
  lu.assertStrContains(html, '<h1>Title</h1>')
  lu.assertStrContains(html, '<h2>Status</h2>')
  lu.assertStrContains(html, '<h3>Don&#39;t store it</h3>')
  -- the markers themselves are gone
  lu.assertNotStrContains(html, '## Status')
  lu.assertStrContains(html, 'text')
end

function TestPreviewHeadings:test_six_levels_and_seven_hashes()
  local html = preview_html('###### six\n\n####### seven')
  lu.assertStrContains(html, '<h6>six</h6>')
  -- seven hashes is not a heading: it stays plain text
  lu.assertStrContains(html, '####### seven')
  lu.assertNotStrContains(html, '<h7>')
end

function TestPreviewHeadings:test_hashtag_without_space_is_not_a_heading()
  local html = preview_html('#hashtag\n\n##also')
  -- `<h1>` also opens the session header, so the assertion names the text
  -- that would have been wrapped in a heading instead
  lu.assertNotStrContains(html, '<h1>hashtag')
  lu.assertNotStrContains(html, '<h2>also')
  lu.assertStrContains(html, '#hashtag')
  lu.assertStrContains(html, '##also')
end

function TestPreviewHeadings:test_closing_hashes_are_dropped()
  local html = preview_html('## Title ##')
  lu.assertStrContains(html, '<h2>Title</h2>')
end

function TestPreviewHeadings:test_empty_heading_stays_plain_text()
  -- a heading with no text would swallow the line and show nothing at all
  local html = preview_html('##   ')
  lu.assertNotStrContains(html, '<h2>')
end

function TestPreviewHeadings:test_heading_supports_inline_markdown_and_escapes_html()
  local html = preview_html('## **bold** `code` <script>x</script>')
  lu.assertStrContains(html, '<h2><strong>bold</strong>')
  lu.assertStrContains(html, '<code class="inline-code">code</code>')
  lu.assertStrContains(html, '&lt;script&gt;')
  lu.assertNotStrContains(html, '<script>x</script>')
end

function TestPreviewHeadings:test_heading_inside_a_code_fence_stays_code()
  local html = preview_html('```markdown\n## Not a heading\n```')
  lu.assertNotStrContains(html, '<h2>')
  lu.assertStrContains(html, 'language-markdown')
  lu.assertStrContains(html, '## Not a heading')
end

function TestPreviewHeadings:test_prose_around_headings_and_tables_survives()
  local html = preview_html(
    'intro\n\n## Section\n\n| a |\n| --- |\n| 1 |\n\nafter'
  )
  lu.assertStrContains(html, 'intro')
  lu.assertStrContains(html, '<h2>Section</h2>')
  lu.assertStrContains(html, '<table class="md-table">')
  lu.assertStrContains(html, 'after')
end

function TestPreviewHeadings:test_heading_css_separates_it_from_prose()
  -- the card keeps `white-space: pre-wrap`, so the heading needs
  -- `white-space: normal` back plus its own margins to read as a heading.
  -- One shared rule covers all six levels; it closes with the `h6` selector,
  -- which is the block `css_blocks` finds for it (`h1`..`h6` appear again in
  -- the per-level font-size rules, and both are checked).
  local html = preview.generate_html({ id = 's', messages = {} })
  local style = css_style(html)
  assert_css(style, '.message-content h6', 'white-space: normal')
  assert_css(style, '.message-content h6', 'margin: 16px 0 8px')
  assert_css(style, '.message-content h1', 'font-size: 22px')
end

-- ─── Inline code spans ───────────────────────────────────────────────────

TestPreviewInlineCode = {}

function TestPreviewInlineCode:test_single_backticks_still_render_as_code()
  local html = preview_html('run `make test` now')
  lu.assertStrContains(html, '<code class="inline-code">make test</code>')
end

function TestPreviewInlineCode:test_double_backticks_hold_a_backtick_sample()
  -- Regression: the inline pass matched one backtick at a time, so a code
  -- span written as a double run around a backtick sample split into two
  -- empty-looking spans with the sample left as prose in between.
  local html = preview_html('``空格`code`空格``')
  lu.assertEquals(select(2, html:gsub('class="inline%-code"', '')), 1)
  lu.assertStrContains(
    html,
    '<code class="inline-code">空格`code`空格</code>'
  )
  -- no stray backtick survives outside the span
  lu.assertNotStrContains(html, '``')
end

function TestPreviewInlineCode:test_code_span_keeps_emphasis_markers_verbatim()
  local html = preview_html('`**not bold** and *not italic*`')
  lu.assertStrContains(
    html,
    '<code class="inline-code">**not bold** and *not italic*</code>'
  )
  lu.assertNotStrContains(html, '<strong>')
  lu.assertNotStrContains(html, '<em>')
end

function TestPreviewInlineCode:test_code_span_content_is_html_escaped()
  local html = preview_html('`<script>alert(1)</script>`')
  lu.assertStrContains(html, '&lt;script&gt;alert(1)&lt;/script&gt;')
  lu.assertNotStrContains(html, '<script>alert(1)</script>')
end

function TestPreviewInlineCode:test_unmatched_backtick_stays_literal()
  local html = preview_html('a ` lone backtick')
  lu.assertStrContains(html, '` lone backtick')
  lu.assertNotStrContains(html, 'inline-code"> ')
end

function TestPreviewInlineCode:test_padded_span_drops_one_space_from_each_end()
  -- CommonMark's rule: the models pad a span with spaces when its content
  -- starts or ends with a backtick, so one space on each side is stripped.
  local html = preview_html('`` `code` ``')
  lu.assertStrContains(html, '<code class="inline-code">`code`</code>')
end

function TestPreviewInlineCode:test_bold_and_italic_still_work_beside_a_span()
  local html = preview_html('**bold** `code` *ital*')
  lu.assertStrContains(html, '<strong>bold</strong>')
  lu.assertStrContains(html, '<code class="inline-code">code</code>')
  lu.assertStrContains(html, '<em>ital</em>')
end

function TestPreviewInlineCode:test_code_span_in_a_table_cell_and_a_heading()
  local table_html = preview_html('| a |\n| --- |\n| ``x`y`` |')
  lu.assertStrContains(table_html, '<td><code class="inline-code">x`y</code></td>')

  local heading_html = preview_html('## ``a`b``')
  lu.assertStrContains(
    heading_html,
    '<h2><code class="inline-code">a`b</code></h2>'
  )
end

-- ─── Paging ──────────────────────────────────────────────────────────────

TestPreviewPaging = {}

--- Markers unique per index so a substring assertion cannot match a
--- neighbour (`m1` is a prefix of `m10`).
local function preview_markers(count)
  local messages = {}
  for i = 1, count do
    table.insert(messages, {
      role = 'user',
      content = 'marker-' .. i .. '-end',
      created = os.time(),
    })
  end
  return messages
end

function TestPreviewPaging:test_default_page_renders_only_the_newest_messages()
  local messages = preview_markers(50)
  local html = preview.generate_html({ id = 's', messages = messages })

  for i = 1, 30 do
    lu.assertNotStrContains(html, 'marker-' .. i .. '-end')
  end
  for i = 31, 50 do
    lu.assertStrContains(html, 'marker-' .. i .. '-end')
  end
  lu.assertStrContains(html, '30 earlier messages hidden')
  -- the button carries the two numbers the client has to send back
  lu.assertStrContains(html, 'data-before="31"')
  lu.assertStrContains(html, 'data-page-size="20"')
end

--- The "load earlier" control only exists when older messages remain. The
--- id alone is not a usable marker: the inline script mentions it too.
local EARLIER_BUTTON = '<button type="button" id="chat-load-earlier"'

function TestPreviewPaging:test_short_session_has_no_load_more_control()
  local html = preview.generate_html({ id = 's', messages = preview_markers(5) })
  lu.assertNotStrContains(html, '<div class="earlier-bar">')
  lu.assertNotStrContains(html, EARLIER_BUTTON)
  for i = 1, 5 do
    lu.assertStrContains(html, 'marker-' .. i .. '-end')
  end
end

function TestPreviewPaging:test_page_size_zero_renders_everything()
  local saved = config.config.preview
  config.config.preview = { page_size = 0 }
  local ok, err = pcall(function()
    local html = preview.generate_html({ id = 's', messages = preview_markers(50) })
    for i = 1, 50 do
      lu.assertStrContains(html, 'marker-' .. i .. '-end')
    end
    lu.assertNotStrContains(html, EARLIER_BUTTON)
  end)
  config.config.preview = saved
  if not ok then
    error(err)
  end
end

function TestPreviewPaging:test_request_limit_overrides_the_configured_page_size()
  local html =
    preview.generate_html({ id = 's', messages = preview_markers(50) }, { limit = 3 })
  lu.assertStrContains(html, 'marker-50-end')
  lu.assertStrContains(html, 'marker-48-end')
  lu.assertNotStrContains(html, 'marker-47-end')
  lu.assertStrContains(html, 'data-page-size="3"')
  lu.assertStrContains(html, '47 earlier messages hidden')
end

function TestPreviewPaging:test_fragment_returns_the_previous_page()
  local messages = preview_markers(50)
  local html, meta = preview.generate_fragment(
    { id = 's', messages = messages },
    { before = 31, limit = 20 }
  )
  lu.assertEquals(meta.first, 11)
  lu.assertEquals(meta.last, 30)
  lu.assertEquals(meta.total, 50)

  for i = 11, 30 do
    lu.assertStrContains(html, 'marker-' .. i .. '-end')
  end
  for i = 1, 10 do
    lu.assertNotStrContains(html, 'marker-' .. i .. '-end')
  end
  -- a fragment is bare cards: the browser prepends it into an existing page
  lu.assertNotStrContains(html, '<!DOCTYPE html>')
  lu.assertNotStrContains(html, 'session-header')
  lu.assertNotStrContains(html, 'chat-load-earlier')
end

function TestPreviewPaging:test_walking_backwards_covers_every_message_once()
  local messages = preview_markers(50)
  local session_data = { id = 's', messages = messages }
  local seen = {}

  -- newest page (the one `generate_html` embeds)
  local html = preview.generate_html(session_data)
  for i = 31, 50 do
    lu.assertTrue(
      html:find('marker-' .. i .. '-end', 1, true) ~= nil,
      'newest page has ' .. i
    )
    seen[i] = true
  end

  -- then walk backwards with the `before` cursor the button reports
  local before = 31
  while before > 1 do
    local fragment, meta = preview.generate_fragment(session_data, { before = before })
    lu.assertTrue(meta.last < before)
    for i = meta.first, meta.last do
      lu.assertTrue(
        fragment:find('marker-' .. i .. '-end', 1, true) ~= nil,
        'fragment has ' .. i
      )
      lu.assertNil(seen[i], 'message ' .. i .. ' rendered twice')
      seen[i] = true
    end
    before = meta.first
  end

  for i = 1, 50 do
    lu.assertTrue(seen[i], 'message ' .. i .. ' was never rendered')
  end
end

function TestPreviewPaging:test_fragment_past_the_beginning_is_empty()
  local html, meta = preview.generate_fragment(
    { id = 's', messages = preview_markers(5) },
    { before = 1 }
  )
  lu.assertEquals(html, '')
  lu.assertEquals(meta.first, 1)
  lu.assertEquals(meta.last, 0)
  lu.assertEquals(meta.total, 5)
end

function TestPreviewPaging:test_earlier_button_text_uses_singular_when_one_is_hidden()
  -- 21 messages, page size 20 -> exactly one message is hidden
  local html = preview.generate_html({ id = 's', messages = preview_markers(21) })
  lu.assertStrContains(html, '1 earlier message hidden')
  lu.assertNotStrContains(html, '1 earlier messages')
end

TestContextTruncate = {}

local function make_messages(n, pattern)
  local msgs = {}
  for i = 1, n do
    local role
    if pattern then
      role = pattern[((i - 1) % #pattern) + 1]
    else
      role = (i % 3 == 0) and 'assistant' or 'user'
    end
    table.insert(msgs, { role = role, content = 'm' .. i })
  end
  return msgs
end

--- Index of the volatile "[Context Window Notice]" system message, or nil.
local function find_notice(list)
  for i, m in ipairs(list) do
    if m.role == 'system' and m.content and m.content:find(
      '[Context Window Notice]', 1, true
    ) then
      return i
    end
  end
  return nil
end

function TestContextTruncate:test_no_truncation_below_threshold()
  local msgs = make_messages(10)
  local result, truncated = context.truncate_messages(msgs)
  lu.assertFalse(truncated)
  lu.assertEquals(result, msgs)
end

function TestContextTruncate:test_nil_messages()
  local result, truncated = context.truncate_messages(nil)
  lu.assertNil(result)
  lu.assertFalse(truncated)
end

function TestContextTruncate:test_truncation_basic()
  local msgs = {}
  table.insert(msgs, { role = 'system', content = 'sys' })
  for i = 1, 59 do
    table.insert(msgs, { role = 'user', content = 'm' .. i })
  end
  local result, truncated = context.truncate_messages(msgs)
  lu.assertTrue(truncated)
  lu.assertEquals(result[1].role, 'system')
  lu.assertEquals(result[1].content, 'sys')
  -- 59 non-system msgs, keep_recent=10 -> start ~50
  lu.assertTrue(#result < #msgs)

  -- The volatile notice (counts change on every request) is the very last
  -- entry, never in front of cached history.
  local notice_index = find_notice(result)
  lu.assertNotNil(notice_index, 'notice emitted after truncation')
  lu.assertEquals(result[notice_index].role, 'system')
  lu.assertEquals(notice_index, #result, 'notice is the last entry')
  lu.assertEquals(result[#result - 1].role, 'user')
end

function TestContextTruncate:test_truncation_respects_config()
  local msgs = make_messages(60)
  local result, truncated = context.truncate_messages(msgs, {
    trigger_threshold = 10,
    keep_recent = 3,
  })
  lu.assertTrue(truncated)
  -- 60 msgs, cutoff backtracks from idx 57 to nearest user (56),
  -- kept = 56..60 (5 msgs) + 1 context notice
  lu.assertEquals(#result, 6)
  -- kept window is user, assistant, user, user, assistant: the notice is
  -- the very last entry, the trailing assistant stays the last real message
  lu.assertEquals(result[1].role, 'user')
  lu.assertEquals(result[#result - 1].role, 'assistant')
  lu.assertEquals(find_notice(result), #result)
end

function TestContextTruncate:test_cutoff_before_first_user_no_truncation()
  -- All assistant messages: no user boundary found -> safety fallback
  local msgs = { { role = 'system', content = 'sys' } }
  for i = 1, 59 do
    table.insert(msgs, { role = 'assistant', content = 'm' .. i })
  end
  local result, truncated = context.truncate_messages(msgs)
  lu.assertFalse(truncated)
  lu.assertEquals(result, msgs)
end

function TestContextTruncate:test_cutoff_negative_no_truncation()
  local msgs = make_messages(60)
  local _, truncated = context.truncate_messages(msgs, {
    trigger_threshold = 10,
    keep_recent = 100,
  })
  lu.assertFalse(truncated)
end

function TestContextTruncate:test_orphaned_tool_result_removed()
  -- A user message separates the assistant tool_call from its result;
  -- truncation keeps from the user boundary, orphaning the tool result
  local msgs = { { role = 'system', content = 'sys' } }
  for i = 1, 39 do
    table.insert(msgs, { role = 'user', content = 'u' .. i })
  end
  table.insert(msgs, { role = 'assistant', tool_calls = { { id = 'tc1' } } }) -- idx 40 (truncated away)
  table.insert(msgs, { role = 'user', content = 'confirm?' }) -- idx 41 = start boundary
  table.insert(msgs, { role = 'tool', tool_call_id = 'tc1', content = 'orphan result' }) -- idx 42 (kept)
  for i = 1, 10 do
    table.insert(msgs, { role = 'user', content = 'recent' .. i }) -- idx 43-52
  end

  local result, truncated = context.truncate_messages(msgs, {
    trigger_threshold = 10,
    keep_recent = 10,
  })
  lu.assertTrue(truncated)
  local has_orphan = false
  for _, m in ipairs(result) do
    if m.role == 'tool' and m.tool_call_id == 'tc1' then
      has_orphan = true
    end
  end
  lu.assertFalse(has_orphan, 'orphaned tool result should be removed')
end

function TestContextTruncate:test_orphaned_tool_call_removed()
  -- assistant tool_call (no result, no text) lands inside the kept window
  local msgs = { { role = 'system', content = 'sys' } }
  for i = 1, 45 do
    table.insert(msgs, { role = 'user', content = 'u' .. i })
  end
  -- idx 46: assistant with tool_calls only (will be kept, then dropped)
  table.insert(msgs, { role = 'assistant', tool_calls = { { id = 'tc2' } } })
  for i = 1, 8 do
    table.insert(msgs, { role = 'user', content = 'recent' .. i }) -- idx 47-54
  end

  local result, truncated = context.truncate_messages(msgs, {
    trigger_threshold = 10,
    keep_recent = 10,
  })
  lu.assertTrue(truncated)
  for _, m in ipairs(result) do
    if m.role == 'assistant' and m.tool_calls then
      for _, tc in ipairs(m.tool_calls) do
        lu.assertNotEquals(tc.id, 'tc2', 'orphaned tool_call removed')
      end
    end
  end
end

function TestContextTruncate:test_tool_call_with_content_kept_without_calls()
  -- assistant with BOTH text and orphaned tool_calls: keep text, strip calls
  local msgs = { { role = 'system', content = 'sys' } }
  for i = 1, 45 do
    table.insert(msgs, { role = 'user', content = 'u' .. i })
  end
  table.insert(msgs, {
    role = 'assistant',
    content = 'text answer',
    tool_calls = { { id = 'tc3' } },
  }) -- idx 46, inside kept window
  for i = 1, 8 do
    table.insert(msgs, { role = 'user', content = 'recent' .. i }) -- idx 47-54
  end

  local result = context.truncate_messages(msgs, {
    trigger_threshold = 10,
    keep_recent = 10,
  })
  local kept_with_text = false
  for _, m in ipairs(result) do
    if m.role == 'assistant' and m.content == 'text answer' then
      kept_with_text = true
      lu.assertNil(m.tool_calls, 'tool_calls stripped when orphaned')
    end
  end
  lu.assertTrue(kept_with_text)
end

function TestContextTruncate:test_generate_context_notice()
  -- total and window_start live in ONE coordinate space (conversation
  -- messages, system excluded), so the printed counts agree with each other.
  local notice = context._generate_context_notice(582, 493)
  lu.assertStrContains(
    notice,
    'Showing the latest 90 of 582 messages; the earlier 492 were truncated.'
  )
  lu.assertNil(notice:find('total history', 1, true))

  -- Paging walks backwards across the truncation boundary. 90 messages are
  -- shown, so offset=-110 (582-110+1 = 473) is the 20 messages right before
  -- the window, and offset=-130 continues immediately above them.
  lu.assertStrContains(notice, 'offset=-110, limit=20')
  lu.assertStrContains(notice, 'offset=-130, limit=20')
  lu.assertStrContains(notice, 'negative offset')
end

function TestContextTruncate:test_context_notice_first_page_only()
  -- 15 hidden messages are fewer than a page, so the example must advertise
  -- the real size instead of a full one, and no second page is printed.
  local notice = context._generate_context_notice(30, 16)
  lu.assertStrContains(notice, 'offset=-30, limit=15')
  lu.assertEquals(select(2, notice:gsub('\n%- get_history', '')), 1)
end

function TestContextTruncate:test_notice_total_excludes_system_messages()
  -- Regression: the notice used to report `#messages` (system included) as
  -- the total while the window bounds were conversation indexes, so
  -- "567 total, showing 493-566" disagreed with itself by exactly the
  -- number of system messages.
  local msgs = { { role = 'system', content = 'sys' } }
  for i = 1, 59 do
    table.insert(msgs, { role = 'user', content = 'm' .. i })
  end

  local result = context.truncate_messages(msgs, {
    trigger_threshold = 10,
    keep_recent = 10,
  })
  local notice = result[#result].content
  local total = tonumber(notice:match('of (%d+)'))
  lu.assertEquals(total, 59, 'system messages are not conversation messages')
  lu.assertEquals(select(2, notice:gsub('Showing the latest', '')), 1)
end

function TestContextTruncate:test_context_notice_no_truncation()
  lu.assertStrContains(context._generate_context_notice(10, 1), 'All 10')
  lu.assertStrContains(
    context._generate_context_notice(0, 1),
    'No conversation messages'
  )
end

function TestContextTruncate:test_get_stats()
  lu.assertEquals(context.get_stats(nil), { count = 0 })
  local stats = context.get_stats({
    { role = 'user' },
    { role = 'user' },
    { role = 'assistant' },
    { role = 'tool' },
    { role = 'system' },
    { role = 'unknown' },
  })
  lu.assertEquals(stats.count, 6)
  lu.assertEquals(stats.user_count, 2)
  lu.assertEquals(stats.assistant_count, 1)
  lu.assertEquals(stats.tool_count, 1)
  lu.assertEquals(stats.system_count, 1)
end

function TestContextTruncate:test_truncation_notice_last_assistant_second_to_last()
  -- Auto-continue (finish_reason == "length") strips the trailing notice
  -- (see chat.sessions.continue) and resends the truncated assistant as the
  -- final entry. The notice is the very last request message: no volatile
  -- content may precede the cached history.
  local msgs = { { role = 'system', content = 'sys' } }
  for i = 1, 58 do
    table.insert(msgs, { role = 'user', content = 'm' .. i })
  end
  table.insert(msgs, { role = 'assistant', content = 'partial answer' })

  local result, truncated = context.truncate_messages(msgs)

  lu.assertTrue(truncated)
  lu.assertEquals(
    result[#result - 1].role,
    'assistant',
    'trailing assistant stays the last real entry for auto-continue'
  )
  lu.assertEquals(result[#result - 1].content, 'partial answer')

  -- The notice is still emitted, but as the very last entry: it must never
  -- sit in front of the cached history.
  local notice_index = find_notice(result)
  lu.assertNotNil(notice_index, 'notice emitted after truncation')
  lu.assertTrue(notice_index > 1, 'notice must not sit at the head')
  lu.assertEquals(notice_index, #result, 'notice is the last entry')

  -- The continue flow strips the notice before resending
  local stripped = context.strip_trailing_notice(result)
  lu.assertEquals(stripped[#stripped].role, 'assistant')
  lu.assertEquals(stripped[#stripped].content, 'partial answer')
end

TestQueue = {}

local Q = {}

--- Record what windows.send_message() received.
--- `queue.push` stores the whole entry and pops it back out, so the three
--- arguments are (session, entry.content, entry).
local function record_send(session, content, entry)
  Q.sent[#Q.sent + 1] = { session = session, content = content, entry = entry }
end

local function queue_stubs()
  package.loaded['chat.windows'] = {
    send_message = function(session, content, entry)
      record_send(session, content, entry)
      return Q.send_result
    end,
  }
  package.loaded['chat.sessions'] = {
    is_in_progress = function()
      return Q.in_progress
    end,
  }
end

function TestQueue:setUp()
  Q = { sent = {}, send_result = nil, in_progress = false }
  queue_stubs()
  queue.stop()
end

function TestQueue:tearDown()
  queue.stop()
  package.loaded['chat.windows'] = real_windows
  package.loaded['chat.sessions'] = real_sessions
end

function TestQueue:test_push_and_process()
  -- A successful send makes the session busy (in_progress flips to true)
  package.loaded['chat.windows'].send_message = function(session, content, entry)
    record_send(session, content, entry)
    Q.in_progress = true
    return nil
  end
  queue.push('q-sess', { content = 'hello', origin = 'http' })
  wait_schedule()
  lu.assertEquals(#Q.sent, 1)
  lu.assertEquals(Q.sent[1].content, 'hello')
  lu.assertEquals(Q.sent[1].entry.origin, 'http')
  lu.assertFalse(queue.has_pending('q-sess'))
end

function TestQueue:test_pop_returns_the_pushed_entry()
  -- Whatever push() stored is handed back verbatim: origin survives the trip.
  queue.push('echo-sess', { content = 'payload', origin = 'scheduler' })
  local entry = queue.pop('echo-sess')
  lu.assertNotNil(entry)
  lu.assertEquals(entry.content, 'payload')
  lu.assertEquals(entry.origin, 'scheduler')
  queue.stop()
end

function TestQueue:test_push_rejects_non_entry()
  -- The queue only speaks entries; a bare string would produce a nil content
  -- downstream, so it is refused instead of silently queued.
  queue.push('bad-sess', 'just a string')
  wait_schedule(50)
  lu.assertEquals(#Q.sent, 0)
  -- has_pending returns nil for an unknown session: normalize to a boolean,
  -- luaunit's assertFalse requires a strict false.
  lu.assertFalse(not not queue.has_pending('bad-sess'))
  queue.stop()
end

function TestQueue:test_push_when_busy_defers()
  Q.in_progress = true
  queue.push('busy-sess', { content = 'later' })
  wait_schedule(100)
  lu.assertEquals(#Q.sent, 0, 'message not sent while busy')
  lu.assertTrue(queue.has_pending('busy-sess'))
  -- becomes free
  Q.in_progress = false
  -- make the freed-up send SUCCEED (session becomes busy) so nothing
  -- is requeued and left behind in the module-level queue
  package.loaded['chat.windows'].send_message = function(session, content, entry)
    record_send(session, content, entry)
    Q.in_progress = true
    return nil
  end
  queue._process_queue()
  lu.assertEquals(#Q.sent, 1)
  lu.assertEquals(Q.sent[1].content, 'later')
end

function TestQueue:test_pop_empty()
  lu.assertNil(queue.pop('nope'))
  lu.assertFalse(not not queue.has_pending('nope'))
end

function TestQueue:test_skill_result_marks_handled()
  Q.send_result = true
  queue.push('skill-sess', { content = '/model gpt-4', origin = 'http' })
  wait_schedule()
  lu.assertEquals(#Q.sent, 1)
  lu.assertFalse(queue.has_pending('skill-sess'))
end

function TestQueue:test_failed_send_requeues_then_drops()
  queue.push('fail-sess', { content = 'msg', origin = 'integration' })
  wait_schedule(50)
  -- First attempt (from push) failed -> requeued
  lu.assertEquals(#Q.sent, 1)
  lu.assertTrue(queue.has_pending('fail-sess'))
  -- The retried entry keeps its origin: the whole entry is pushed back.
  lu.assertEquals(Q.sent[1].entry.origin, 'integration')
  -- Second attempt
  queue._process_queue()
  lu.assertEquals(#Q.sent, 2)
  lu.assertTrue(queue.has_pending('fail-sess'))
  lu.assertEquals(Q.sent[2].entry.origin, 'integration')
  -- Third attempt hits MAX_RETRIES -> dropped
  queue._process_queue()
  lu.assertEquals(#Q.sent, 3)
  lu.assertFalse(queue.has_pending('fail-sess'), 'message dropped after retries')
end

function TestQueue:test_successful_send_resets_retry()
  Q.in_progress = false
  local orig_send = package.loaded['chat.windows'].send_message
  package.loaded['chat.windows'].send_message = function(session, content, entry)
    record_send(session, content, entry)
    Q.in_progress = true -- send succeeded, session now busy
    return nil
  end
  queue.push('ok-sess', { content = 'msg', origin = 'local' })
  wait_schedule()
  lu.assertEquals(#Q.sent, 1)
  lu.assertFalse(queue.has_pending('ok-sess'))
  package.loaded['chat.windows'].send_message = orig_send
  queue.stop()
end

function TestQueue:test_process_queue_empty_stops_timer()
  queue._process_queue()
  -- No error, nothing sent
  lu.assertEquals(#Q.sent, 0)
end

function TestQueue:test_start_noop()
  queue.start()
  queue.stop()
end

TestSpinners = {}

function TestSpinners:setUp()
  self.titles = {}
  package.loaded['chat.windows'] = {
    set_result_win_title = function(t)
      self.titles[#self.titles + 1] = t
    end,
  }
end

function TestSpinners:tearDown()
  require('chat.spinners').stop()
  package.loaded['chat.windows'] = real_windows
end

function TestSpinners:test_start_stop()
  local spinners = require('chat.spinners')
  spinners.stop()
  spinners.start()
  lu.assertNotNil(spinners.id)
  lu.assertTrue(#self.titles >= 1)
  lu.assertStrContains(self.titles[1], 'chat.nvim')
  -- Wait for at least one frame rotation
  wait_schedule(200)
  spinners.stop()
  lu.assertNil(spinners.id)
  lu.assertStrContains(self.titles[#self.titles], 'chat.nvim')
end

function TestSpinners:test_start_idempotent()
  local spinners = require('chat.spinners')
  spinners.stop()
  spinners.start()
  local id = spinners.id
  spinners.start()
  lu.assertEquals(spinners.id, id, 'second start is a no-op')
  spinners.stop()
end

TestNudge = {}

function TestNudge:setUp()
  self.current = nil
  self.windows_calls = {}
  package.loaded['chat.windows'] = {
    on_message = function(sid, msg)
      self.windows_calls[#self.windows_calls + 1] = msg
    end,
    current_session = function()
      return self.current
    end,
    redraw_title = function() end,
    set_result_win_title = function() end,
  }
  self.request_calls = 0
  package.loaded['chat.protocol'] = {
    request = function(opt)
      self.request_calls = self.request_calls + 1
      self.last_request = opt
      return 42
    end,
  }
  local sessions = require('chat.sessions')
  sessions.set_cache_dir(vim.fn.tempname() .. '_nudge_sessions/')
  self.sessions = sessions
  self.sessions_module = real_sessions
end

function TestNudge:tearDown()
  package.loaded['chat.windows'] = real_windows
  package.loaded['chat.sessions'] = real_sessions
  package.loaded['chat.protocol'] = real_protocol
  require('chat.spinners').stop()
end

function TestNudge:make_repo(dirty)
  local dir = vim.fn.tempname() .. '_nudge'
  vim.fn.mkdir(dir, 'p')
  vim.fn.system({ 'git', '-C', dir, 'init' })
  vim.fn.system({ 'git', '-C', dir, 'config', 'user.email', 't@t.com' })
  vim.fn.system({ 'git', '-C', dir, 'config', 'user.name', 'T' })
  if dirty then
    vim.fn.writefile({ 'dirty' }, dir .. '/f.txt')
  end
  return dir
end

function TestNudge:test_nudge_on_dirty_repo()
  if vim.fn.executable('git') ~= 1 then
    return
  end
  local dir = self:make_repo(true)
  local sid = real_sessions.new()
  real_sessions.change_cwd(sid, dir)
  self.current = sid

  local nudge = require('chat.sessions.nudge')
  nudge.nudge_if_dirty(sid)
  wait_schedule(100)

  local msgs = real_sessions.get_messages(sid)
  lu.assertTrue(#msgs >= 1, 'nudge message appended')
  lu.assertStrContains(msgs[1].content, '未提交')
  lu.assertEquals(self.request_calls, 1, 'new request triggered')
  lu.assertTrue(self.request_calls == 1)

  -- Second nudge in same turn is suppressed
  nudge.nudge_if_dirty(sid)
  lu.assertEquals(self.request_calls, 1, 'no double nudge')

  vim.fn.delete(dir, 'rf')
end

function TestNudge:test_no_nudge_on_clean_repo()
  if vim.fn.executable('git') ~= 1 then
    return
  end
  local dir = self:make_repo(false)
  local sid = real_sessions.new()
  real_sessions.change_cwd(sid, dir)

  require('chat.sessions.nudge').nudge_if_dirty(sid)
  wait_schedule(100)
  lu.assertEquals(self.request_calls, 0)
  lu.assertEquals(#real_sessions.get_messages(sid), 0)
  vim.fn.delete(dir, 'rf')
end

function TestNudge:test_no_nudge_on_non_git_dir()
  local dir = vim.fn.tempname() .. '_plain'
  vim.fn.mkdir(dir, 'p')
  local sid = real_sessions.new()
  real_sessions.change_cwd(sid, dir)
  require('chat.sessions.nudge').nudge_if_dirty(sid)
  wait_schedule(100)
  lu.assertEquals(self.request_calls, 0)
  vim.fn.delete(dir, 'rf')
end

function TestNudge:test_reset_allows_nudge_again()
  if vim.fn.executable('git') ~= 1 then
    return
  end
  local dir = self:make_repo(true)
  local sid = real_sessions.new()
  real_sessions.change_cwd(sid, dir)
  -- same-second sid may collide with an earlier test's session;
  -- clear any leaked nudge flag first
  local nudge = require('chat.sessions.nudge')
  nudge.reset(sid)
  -- nudge only fires for the session visible in the chat window
  self.current = sid

  local nudge = require('chat.sessions.nudge')
  nudge.nudge_if_dirty(sid)
  wait_schedule(100)
  lu.assertEquals(self.request_calls, 1)
  nudge.reset(sid)
  nudge.nudge_if_dirty(sid)
  wait_schedule(100)
  lu.assertEquals(self.request_calls, 2, 'nudge again after reset')
  vim.fn.delete(dir, 'rf')
end

function TestNudge:test_unknown_session_ignored()
  require('chat.sessions.nudge').nudge_if_dirty('missing-session')
  lu.assertEquals(self.request_calls, 0)
end

