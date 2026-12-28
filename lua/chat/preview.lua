-- lua/chat/preview.lua
local M = {}

local config = require('chat.config')
local usage_util = require('chat.usage')

--- Page size used when `preview.page_size` is missing from the config.
local DEFAULT_PAGE_SIZE = 20

-- Helper function to escape HTML
local function escape_html(text)
  if not text then
    return ''
  end
  text = tostring(text)
  return text
    :gsub('&', '&amp;')
    :gsub('<', '&lt;')
    :gsub('>', '&gt;')
    :gsub('"', '&quot;')
    :gsub("'", '&#39;')
end

-- Format timestamp
local function format_timestamp(unix_timestamp)
  local ok, result = pcall(function()
    return os.date(config.config.strftime, unix_timestamp)
  end)
  if ok then
    return result
  else
    return tostring(unix_timestamp)
  end
end

--- Sentinel pair that marks a lifted code span while the other inline
--- markers are expanded. Neither character is HTML-special, so `escape_html`
--- leaves them untouched and neither emphasis pattern can match inside a code
--- span.
local CODE_OPEN, CODE_CLOSE = '\1', '\2'

--- Length of the backtick run starting at `pos`.
--- @param text string
--- @param pos integer 1-based index of a backtick
--- @return integer
local function backtick_run(text, pos)
  local stop = pos
  while text:sub(stop + 1, stop + 1) == '`' do
    stop = stop + 1
  end
  return stop - pos + 1
end

--- Lift every code span out of `text`, returning the masked text and the span
--- contents.
---
--- A run of N backticks opens a span that only a run of exactly N backticks
--- closes: `` `code` `` (a backtick sample wrapped in a double run) is one
--- span, not two empty ones with the sample left outside. A run with no
--- matching close stays literal text, and CommonMark's padding rule applies —
--- a span padded by one space on both sides drops one space from each end.
--- @param text string
--- @return string masked text with each span replaced by a sentinel
--- @return string[] codes span contents, in order
local function extract_code_spans(text)
  local codes = {}
  local out = {}
  local index = 1
  local total = #text

  while index <= total do
    if text:sub(index, index) ~= '`' then
      local next_tick = text:find('`', index, true)
      local stop = next_tick and next_tick - 1 or total
      table.insert(out, text:sub(index, stop))
      index = stop + 1
    else
      local open_len = backtick_run(text, index)
      local cursor = index + open_len
      local close_start = nil
      while cursor <= total do
        local found = text:find('`', cursor, true)
        if not found then
          break
        end
        local run = backtick_run(text, found)
        if run == open_len then
          close_start = found
          break
        end
        cursor = found + run
      end

      if not close_start then
        -- no run of the same length: the backticks belong to the text
        table.insert(out, text:sub(index, index + open_len - 1))
        index = index + open_len
      else
        local content = text:sub(index + open_len, close_start - 1)
        if
          #content >= 2
          and content:sub(1, 1) == ' '
          and content:sub(-1) == ' '
          and content:match('%S')
        then
          content = content:sub(2, -2)
        end
        table.insert(codes, content)
        table.insert(out, CODE_OPEN .. #codes .. CODE_CLOSE)
        index = close_start + open_len
      end
    end
  end

  return table.concat(out), codes
end

--- Escape HTML and expand the inline markers the preview understands: code
--- spans first (see `extract_code_spans`), then `**bold**` and `*italic*`.
---
--- Code spans are lifted out before the escaping, so what the model put
--- inside one is shown verbatim instead of being expanded — `` `**bold**` ``
--- stays code. The escaping then runs before the two `gsub`s, so a `<script>`
--- in the model output can never reach the page as markup; they only
--- re-introduce the fixed tags built here.
--- @param text string
--- @return string
local function render_inline(text)
  local masked, codes = extract_code_spans(text)
  local escaped = escape_html(masked)
  escaped = escaped:gsub('%*%*([^*]+)%*%*', '<strong>%1</strong>')
  escaped = escaped:gsub('%*([^*]+)%*', '<em>%1</em>')
  escaped = escaped:gsub(CODE_OPEN .. '(%d+)' .. CODE_CLOSE, function(index)
    return '<code class="inline-code">'
      .. escape_html(codes[tonumber(index)])
      .. '</code>'
  end)
  return escaped
end

----------------------------------------------------------------------
-- Markdown tables
----------------------------------------------------------------------

--- Trim surrounding whitespace.
local function trim(text)
  return (text:gsub('^%s+', ''):gsub('%s+$', ''))
end

--- Split one table row into trimmed cell strings.
---
--- A `\|` escape stays inside the cell as a literal pipe, so a cell holding
--- `read_file | write_file` survives the split. Leading and trailing pipes
--- are optional, exactly like GFM.
--- @param line string
--- @return string[]
local function split_row(line)
  local text = trim(line)
  if text:sub(1, 1) == '|' then
    text = text:sub(2)
  end
  if text:sub(-1) == '|' and text:sub(-2, -2) ~= '\\' then
    text = text:sub(1, -2)
  end

  local cells = {}
  local buffer = {}
  local i = 1
  while i <= #text do
    local char = text:sub(i, i)
    if char == '\\' and text:sub(i + 1, i + 1) == '|' then
      table.insert(buffer, '|')
      i = i + 2
    elseif char == '|' then
      table.insert(cells, trim(table.concat(buffer)))
      buffer = {}
      i = i + 1
    else
      table.insert(buffer, char)
      i = i + 1
    end
  end
  table.insert(cells, trim(table.concat(buffer)))
  return cells
end

--- Parse a GFM delimiter row (`| --- | :-: | ---: |`).
---
--- Every cell has to be a dash run with optional colons, otherwise the line
--- is not a delimiter and the block above it is ordinary text.
--- @param line string
--- @return string[]|nil aligns one entry per cell: 'left'|'center'|'right'|false
local function parse_delimiter_row(line)
  if not line:find('|', 1, true) then
    return nil
  end
  local cells = split_row(line)
  if #cells == 0 then
    return nil
  end
  local aligns = {}
  for index, cell in ipairs(cells) do
    local left = cell:sub(1, 1) == ':'
    local right = cell:sub(-1) == ':'
    local core = cell:gsub('^:', ''):gsub(':$', '')
    if core == '' or not core:match('^%-+$') then
      return nil
    end
    if left and right then
      aligns[index] = 'center'
    elseif right then
      aligns[index] = 'right'
    elseif left then
      aligns[index] = 'left'
    else
      aligns[index] = false
    end
  end
  return aligns
end

--- Detect a table starting at `lines[index]`.
---
--- `---` alone (a horizontal rule) is not a table: both the header and the
--- delimiter have to contain a pipe, and the column counts have to agree.
--- @param lines string[]
--- @param index integer
--- @return string[]|nil header
--- @return string[]|nil aligns
--- @return table[]|nil rows
--- @return integer next_index line after the last body row
local function parse_table_at(lines, index)
  local header_line = lines[index]
  local delimiter_line = lines[index + 1]
  if not header_line or not delimiter_line then
    return nil
  end
  if not header_line:find('|', 1, true) then
    return nil
  end
  local aligns = parse_delimiter_row(delimiter_line)
  if not aligns then
    return nil
  end
  local header = split_row(header_line)
  if #header ~= #aligns then
    return nil
  end

  local rows = {}
  local cursor = index + 2
  while cursor <= #lines do
    local line = lines[cursor]
    if not line:find('|', 1, true) then
      break
    end
    local cells = split_row(line)
    -- A short row is padded and a long one truncated so every body row lines
    -- up with the header: a ragged row would silently shift the columns.
    while #cells < #header do
      table.insert(cells, '')
    end
    for column = #cells, #header + 1, -1 do
      table.remove(cells, column)
    end
    table.insert(rows, cells)
    cursor = cursor + 1
  end

  return header, aligns, rows, cursor
end

--- HTML `style` attribute for a column alignment, or '' for the default.
--- @param align string|false|nil
--- @return string
local function align_attr(align)
  if type(align) ~= 'string' then
    return ''
  end
  return string.format(' style="text-align: %s"', align)
end

--- Render a parsed table. The wrapper scrolls horizontally on its own, so a
--- wide table never stretches the message card (the same rule the code blocks
--- follow).
--- @param header string[]
--- @param aligns string[]|false[]
--- @param rows table[]
--- @return string
local function build_table_html(header, aligns, rows)
  local out = { '<div class="table-wrap"><table class="md-table">' }
  table.insert(out, '<thead><tr>')
  for index, cell in ipairs(header) do
    table.insert(
      out,
      string.format(
        '<th%s>%s</th>',
        align_attr(aligns[index]),
        render_inline(cell)
      )
    )
  end
  table.insert(out, '</tr></thead>')
  if #rows > 0 then
    table.insert(out, '<tbody>')
    for _, row in ipairs(rows) do
      table.insert(out, '<tr>')
      for index, cell in ipairs(row) do
        table.insert(
          out,
          string.format(
            '<td%s>%s</td>',
            align_attr(aligns[index]),
            render_inline(cell)
          )
        )
      end
      table.insert(out, '</tr>')
    end
    table.insert(out, '</tbody>')
  end
  table.insert(out, '</table></div>')
  return table.concat(out)
end

----------------------------------------------------------------------
-- Markdown headings
----------------------------------------------------------------------

--- Parse an ATX heading (`## Title`) into its level and its text.
---
--- One to six `#` followed by whitespace: `#######` is seven hashes and so is
--- not a heading, and neither is `#hashtag` (no space after the run) — exactly
--- like CommonMark. The optional closing run (`## Title ##`) is dropped, so
--- what reaches the browser is only the text.
--- @param line string|nil
--- @return integer|nil level 1..6
--- @return string|nil content
local function parse_heading(line)
  if not line then
    return nil
  end
  local hashes, rest = line:match('^(#+)%s+(.*)$')
  if not hashes then
    return nil
  end
  local level = #hashes
  if level > 6 then
    return nil
  end
  rest = rest:gsub('%s+#+%s*$', ''):gsub('^%s+', ''):gsub('%s+$', '')
  if rest == '' then
    -- an empty heading would swallow the line and show nothing at all, so it
    -- stays plain text instead
    return nil
  end
  return level, rest
end

--- Turn a parsed heading into its `<hN>` element.
--- @param level integer
--- @param content string
--- @return string
local function build_heading_html(level, content)
  return string.format('<h%d>%s</h%d>', level, render_inline(content), level)
end

--- Render a chunk of markdown prose: headings and tables where they exist,
--- inline markers everywhere else.
---
--- The message body keeps `white-space: pre-wrap`, so the plain runs are
--- emitted verbatim (newlines intact) and the heading / table markup replaces
--- the lines it consumed.
--- @param text string
--- @return string
local function render_markdown_text(text)
  if text == '' then
    return ''
  end
  local lines = vim.split(text, '\n', { plain = true })
  local out = {}
  local index = 1
  local text_start = 1

  while index <= #lines do
    -- A heading is checked first: an ATX line cannot be a table header (its
    -- column count never matches the delimiter row), and it is the cheaper
    -- test of the two.
    local level, heading_text = parse_heading(lines[index])
    local header, aligns, rows, next_index
    if not level then
      header, aligns, rows, next_index = parse_table_at(lines, index)
    end
    if level then
      if index > text_start then
        table.insert(
          out,
          render_inline(table.concat(lines, '\n', text_start, index - 1))
        )
      end
      table.insert(out, build_heading_html(level, heading_text))
      index = index + 1
      text_start = index
    elseif header then
      if index > text_start then
        table.insert(
          out,
          render_inline(table.concat(lines, '\n', text_start, index - 1))
        )
      end
      table.insert(out, build_table_html(header, aligns, rows))
      index = next_index
      text_start = next_index
    else
      index = index + 1
    end
  end

  if text_start <= #lines then
    table.insert(out, render_inline(table.concat(lines, '\n', text_start, #lines)))
  end

  return table.concat(out)
end

--- Convert message markdown to HTML: fenced code blocks, ATX headings, tables,
--- inline markers. Everything else stays escaped plain text (the container
--- keeps the newlines, so the original line breaks survive).
--- @param text string|nil
--- @return string
local function parse_markdown(text)
  if not text then
    return ''
  end

  local lines = vim.split(text, '\n', { plain = true })
  local result = {}
  local prose = {}

  local function flush_prose()
    if #prose > 0 then
      table.insert(result, render_markdown_text(table.concat(prose, '\n')))
      prose = {}
    end
  end

  local index = 1
  while index <= #lines do
    local line = lines[index]
    if line:match('^%s*```') then
      -- A fence only opens a code block when a matching fence closes it:
      -- an unterminated one is prose, exactly like the model wrote it.
      local closing = nil
      for cursor = index + 1, #lines do
        if lines[cursor]:match('^%s*```%s*$') then
          closing = cursor
          break
        end
      end
      if closing then
        flush_prose()
        local lang = line:match('^%s*```%s*(%S*)')
        if not lang or lang == '' then
          lang = 'plaintext'
        end
        local code = {}
        for cursor = index + 1, closing - 1 do
          table.insert(code, lines[cursor])
        end
        local code_text = table.concat(code, '\n')
        code_text = code_text:match('^(.-)%s*$') or code_text
        table.insert(
          result,
          string.format(
            '<pre><code class="language-%s">%s</code></pre>',
            lang,
            escape_html(code_text)
          )
        )
        index = closing + 1
      else
        for cursor = index, #lines do
          table.insert(prose, lines[cursor])
        end
        index = #lines + 1
      end
    else
      table.insert(prose, line)
      index = index + 1
    end
  end
  flush_prose()

  return table.concat(result, '')
end

-- Generate session header HTML
local function generate_header(session_data)
  return string.format(
    [[
    <div class="session-header">
      <h1>Chat Session</h1>
      <div class="session-meta">
        <div class="meta-item">
          <span class="meta-label">Session ID</span>
          <span class="meta-value">%s</span>
        </div>
        <div class="meta-item">
          <span class="meta-label">Provider</span>
          <span class="meta-value">%s</span>
        </div>
        <div class="meta-item">
          <span class="meta-label">Model</span>
          <span class="meta-value">%s</span>
        </div>
        <div class="meta-item">
          <span class="meta-label">Working Directory</span>
          <span class="meta-value">%s</span>
        </div>
        <div class="meta-item meta-item-full">
          <span class="meta-label">System Prompt</span>
          <span class="meta-value meta-value-scrollable">%s</span>
        </div>
      </div>
    </div>
  ]],
    escape_html(session_data.id or 'unknown'),
    escape_html(session_data.provider or 'unknown'),
    escape_html(session_data.model or 'unknown'),
    escape_html(session_data.cwd or ''),
    escape_html(session_data.prompt or '')
  )
end

-- Generate message HTML
local function generate_message(msg)
  local html = '<div class="message">'

  -- Message header
  local names = config.config.names or {}
  local role_emoji = msg.role == 'user' and '👤'
    or (msg.role == 'assistant' and '🤖' or '🔧')
  local role_class = 'role-' .. (msg.role or 'unknown')
  -- display name: use configured names for user/assistant, raw role otherwise
  local role_name = msg.role or 'unknown'
  if msg.role == 'user' then
    role_name = names.user or 'You'
  elseif msg.role == 'assistant' then
    role_name = names.bot or 'Bot'
  end

  html = html
    .. '<div class="message-header">'
    .. string.format(
      '<span class="timestamp">[%s]</span>',
      format_timestamp(msg.created or os.time())
    )
    .. string.format(
      '<span class="role-badge %s">%s %s</span>',
      role_class,
      role_emoji,
      escape_html(role_name)
    )
    .. '</div>'

  -- Reasoning content (thinking)
  if msg.reasoning_content and #msg.reasoning_content > 0 then
    html = html
      .. '<div class="reasoning-content">'
      .. escape_html(msg.reasoning_content)
      .. '</div>'
  end

  -- Tool calls
  if msg.tool_calls and #msg.tool_calls > 0 then
    html = html .. '<div class="tool-calls">'
    for _, tool_call in ipairs(msg.tool_calls) do
      if tool_call['function'] then
        html = html
          .. '<div class="tool-call">'
          .. string.format(
            '<div class="tool-call-header">Executing tool: <span class="tool-function-name">%s</span></div>',
            escape_html(tool_call['function'].name or 'unknown')
          )

        -- Parse and format arguments
        local args_str = tool_call['function'].arguments or ''
        local ok, args = pcall(vim.json.decode, args_str)
        if ok and args then
          local formatted =
            vim.inspect(args, { indent = '  ', newline = '\n' })
          html = html
            .. '<div class="tool-arguments">'
            .. escape_html(formatted)
            .. '</div>'
        else
          html = html
            .. '<div class="tool-arguments">'
            .. escape_html(args_str)
            .. '</div>'
        end
        html = html .. '</div>'
      end
    end
    html = html .. '</div>'
  end

  -- Tool result
  if msg.role == 'tool' then
    if msg.tool_call_state and msg.tool_call_state.error then
      html = html
        .. '<div class="tool-error">'
        .. '<div class="tool-error-header">Tool Error</div>'
        .. string.format(
          '<div>%s</div>',
          escape_html(msg.tool_call_state.error)
        )
        .. '</div>'
    else
      local tool_name = (msg.tool_call_state and msg.tool_call_state.name)
        or 'unknown'
      html = html
        .. '<div class="tool-result">'
        .. string.format(
          '<div class="tool-result-header">Tool execution complete: %s</div>',
          escape_html(tool_name)
        )
        .. string.format(
          '<div class="tool-result-content">%s</div>',
          escape_html(msg.content or '')
        )
        .. '</div>'
    end
  end

  -- Message content with code highlighting
  if msg.content and msg.role ~= 'tool' then
    html = html
      .. '<div class="message-content">'
      .. parse_markdown(msg.content)
      .. '</div>'
  end

  -- Image references: the share page shows which file was attached. The
  -- preview is a single self-contained HTML file, so the bytes (which the
  -- history does not carry anyway) are not embedded.
  if type(msg.images) == 'table' and #msg.images > 0 then
    html = html .. '<div class="message-images">'
    for _, image in ipairs(msg.images) do
      local path = type(image) == 'table' and image.path
        or (type(image) == 'string' and image or nil)
      if type(path) == 'string' and path ~= '' then
        html = html
          .. string.format(
            '<div class="message-image">[image: %s]</div>',
            escape_html(path)
          )
      end
    end
    html = html .. '</div>'
  end

  -- On complete message
  if msg.on_complete then
    html = html
      .. '<div class="on-complete"><div class="on-complete-header">Completed</div>'
    -- Usage block: normalized, so DeepSeek/Anthropic cache hits show up as
    -- well instead of only the OpenAI prompt_tokens_details shape.
    if type(msg.usage) == 'table' then
      local u = usage_util.normalize(msg.usage)
      html = html
        .. string.format(
          '<div class="usage-stats">Tokens: %d (%d↑/%d↓)</div>',
          u.total_tokens,
          u.prompt_tokens,
          u.completion_tokens
        )

      if u.cached_tokens > 0 then
        html = html
          .. string.format(
            '<div class="usage-stats cached">Cached: %d tokens (%d%%)</div>',
            u.cached_tokens,
            math.floor(usage_util.hit_ratio(msg.usage) * 100)
          )
      end
    end
    html = html .. '</div>'
  end

  -- Error message
  if msg.error then
    html = html
      .. '<div class="error-message">'
      .. string.format(
        '<div>[%s] ❌ : %s</div>',
        format_timestamp(msg.created or os.time()),
        escape_html(msg.error)
      )
      .. '</div>'
  end

  html = html .. '</div>'
  return html
end

----------------------------------------------------------------------
-- Paging
----------------------------------------------------------------------

--- Messages rendered on one page, or nil when paging is disabled.
---
--- `limit` comes from the request (`?limit=`), otherwise `preview.page_size`.
--- `0` (in either place) means "render the whole session", the behaviour
--- before paging existed and the same convention `result.page_size` uses.
--- @param limit number|nil
--- @return integer|nil size
local function page_size(limit)
  local size = tonumber(limit)
  if size == nil then
    local opts = config.config.preview or {}
    size = tonumber(opts.page_size)
    if size == nil then
      size = DEFAULT_PAGE_SIZE
    end
  end
  if size <= 0 then
    return nil
  end
  return math.floor(size)
end

--- Inclusive range of message indices a page covers.
---
--- `before` is the 1-based index of the oldest message already on screen: the
--- page ends right before it, so the caller can walk backwards one page at a
--- time. Without `before` the newest page is returned.
--- @param total integer
--- @param limit integer|nil
--- @param before integer|nil
--- @return integer first 1-based index of the first rendered message
--- @return integer last 1-based index of the last rendered message
local function page_range(total, limit, before)
  local last = total
  if before then
    last = math.min(total, before - 1)
  end
  if last < 1 then
    return 1, 0
  end
  local first = 1
  if limit and last > limit then
    first = last - limit + 1
  end
  return first, last
end

--- Concatenated message cards for the inclusive range [first, last].
--- @param messages table
--- @param first integer
--- @param last integer
--- @return string
local function render_messages(messages, first, last)
  local parts = {}
  for index = first, last do
    table.insert(parts, generate_message(messages[index]))
  end
  return table.concat(parts, '\n')
end

--- The "load earlier messages" control.
---
--- It carries the two numbers the client needs to ask for the previous page
--- (`data-before`) and to keep asking for pages of the same size
--- (`data-page-size`), so the request the browser sends mirrors the one that
--- produced this page.
--- @param first integer 1-based index of the oldest rendered message
--- @param limit integer|nil
--- @return string
local function earlier_button(first, limit)
  local hidden = first - 1
  return string.format(
    '<div class="earlier-bar">'
      .. '<button type="button" id="chat-load-earlier" data-before="%d" data-page-size="%d">'
      .. '↑ %d earlier message%s hidden · load them'
      .. '</button></div>',
    first,
    limit or 0,
    hidden,
    hidden == 1 and '' or 's'
  )
end

--- Render one page of messages as an HTML fragment, for the browser to
--- prepend when the reader asks for older history.
---
--- The response carries no page chrome (no `<html>`, no session header): the
--- client inserts the cards straight into the message list. `meta.first` is
--- the index the next request has to pass as `before`.
--- @param session_data table
--- @param opts? { before?: integer, limit?: integer }
--- @return string html
--- @return table meta { first, last, total }
function M.generate_fragment(session_data, opts)
  opts = opts or {}
  local messages = (session_data and session_data.messages) or {}
  local total = #messages
  local limit = page_size(opts.limit)
  local first, last = page_range(total, limit, tonumber(opts.before))

  return render_messages(messages, first, last), {
    first = first,
    last = last,
    total = total,
  }
end

-- Generate full HTML page
function M.generate_html(session_data, opts)
  opts = opts or {}
  local messages = (session_data and session_data.messages) or {}
  local total = #messages
  local limit = page_size(opts.limit)
  local first, last = page_range(total, limit, nil)

  local css = [[
    * {
      margin: 0;
      padding: 0;
      box-sizing: border-box;
    }

    html {
      max-width: 100%;
      -webkit-text-size-adjust: 100%;
      text-size-adjust: 100%;
    }

    body {
      font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif;
      background: #1a1a2e;
      color: #e0e0e0;
      /* fluid padding: keeps the chat area wide on phones, capped on desktop */
      padding: 16px;
      padding: clamp(10px, 3vw, 20px);
      line-height: 1.6;
      max-width: 100%;
      /* "break-word" is the fallback for browsers without "anywhere"; the
         latter wins where supported and does not inflate min-content width,
         so long unbroken tokens (URLs, request ids) cannot widen the page. */
      overflow-wrap: break-word;
      overflow-wrap: anywhere;
    }

    .container {
      width: 100%;
      max-width: 1200px;
      margin: 0 auto;
      min-width: 0;
    }

    /*
     * Every block inside a message must respect the width of the card it
     * lives in. Without "max-width: 100%" / "min-width: 0" a single long
     * line (API errors, tool output, thinking) can stretch the whole page
     * and leave the actual content squeezed into a corner on mobile.
     */
    .session-header,
    .session-meta,
    .meta-item,
    .meta-value,
    .meta-value-scrollable,
    .messages,
    .earlier-bar,
    .message,
    .message-content,
    .table-wrap,
    .reasoning-content,
    .tool-calls,
    .tool-call,
    .tool-arguments,
    .tool-result,
    .tool-result-content,
    .tool-error,
    .on-complete,
    .error-message {
      max-width: 100%;
      min-width: 0;
    }

    .session-header {
      background: #16213e;
      padding: 20px;
      border-radius: 8px;
      margin-bottom: 20px;
      border: 1px solid #0f3460;
    }

    .session-header h1 {
      font-size: 24px;
      margin-bottom: 15px;
      color: #e94560;
      overflow-wrap: break-word;
      overflow-wrap: anywhere;
    }

    .session-meta {
      display: grid;
      /* min(200px, 100%) keeps the track from forcing horizontal overflow
         when the viewport itself is narrower than the 200px minimum. */
      grid-template-columns: repeat(auto-fit, minmax(min(200px, 100%), 1fr));
      gap: 15px;
    }

    .meta-item {
      display: flex;
      flex-direction: column;
    }

    .meta-item-full {
      grid-column: 1 / -1;
    }

    .meta-label {
      font-size: 12px;
      color: #888;
      text-transform: uppercase;
      margin-bottom: 4px;
    }

    .meta-value {
      font-size: 16px;
      color: #e0e0e0;
      overflow-wrap: break-word;
      overflow-wrap: anywhere;
    }

    .meta-value-scrollable {
      max-height: 150px;
      overflow-y: auto;
      background: #1a1a2e;
      padding: 8px;
      border-radius: 4px;
      border: 1px solid #0f3460;
      white-space: pre-wrap;
      overflow-wrap: break-word;
      overflow-wrap: anywhere;
      font-family: 'Consolas', 'Monaco', monospace;
      font-size: 14px;
    }

    .messages {
      width: 100%;
      background: #16213e;
      border-radius: 8px;
      border: 1px solid #0f3460;
      overflow: hidden;
    }

    /* Paging control: sits above the message list since older pages are
       prepended, so the reader always finds it at the top. */
    .earlier-bar {
      padding: 12px 20px;
      border-bottom: 1px solid #0f3460;
    }

    .earlier-bar button {
      width: 100%;
      background: #0f3460;
      color: #e0e0e0;
      border: 1px solid #1f6feb;
      border-radius: 6px;
      padding: 10px 12px;
      font-family: inherit;
      font-size: 13px;
      cursor: pointer;
      overflow-wrap: break-word;
      overflow-wrap: anywhere;
    }

    .earlier-bar button:hover:enabled {
      background: #1f6feb;
      color: #ffffff;
    }

    .earlier-bar button:disabled {
      opacity: 0.6;
      cursor: default;
    }

    .message {
      padding: 15px 20px;
      border-bottom: 1px solid #0f3460;
    }

    .message:last-child {
      border-bottom: none;
    }

    .message-header {
      display: flex;
      flex-wrap: wrap;
      align-items: center;
      gap: 10px;
      margin-bottom: 10px;
      min-width: 0;
    }

    .timestamp {
      color: #888;
      font-size: 13px;
      font-family: 'Consolas', monospace;
      white-space: nowrap;
    }

    .role-badge {
      padding: 2px 8px;
      border-radius: 4px;
      font-size: 12px;
      font-weight: 600;
      max-width: 100%;
      min-width: 0;
      overflow-wrap: break-word;
      overflow-wrap: anywhere;
    }

    .role-user { background: #1f6feb; color: white; }
    .role-assistant { background: #28a745; color: white; }
    .role-tool { background: #f66a0a; color: white; }

    .message-content {
      margin-top: 10px;
      white-space: pre-wrap;
      overflow-wrap: break-word;
      overflow-wrap: anywhere;
    }

    /* Code block styles */
    .message-content pre {
      background: #0f3460;
      border: 1px solid #16213e;
      border-radius: 6px;
      padding: 16px;
      margin: 12px 0;
      max-width: 100%;
      overflow-x: auto;
      -webkit-overflow-scrolling: touch;
      position: relative;
    }

    .message-content pre code {
      font-family: 'Consolas', 'Monaco', 'Courier New', monospace;
      font-size: 14px;
      line-height: 1.5;
      display: block;
      /* code keeps its own horizontal scroll: it scrolls inside the card
         instead of stretching it */
      white-space: pre;
      overflow-wrap: normal;
    }

    /* Markdown tables. The wrapper scrolls so a wide table cannot stretch
       the card, and the table turns `white-space` back to normal: the
       message body keeps newlines, which would otherwise add a blank line
       between every table row. */
    .table-wrap {
      margin: 12px 0;
      max-width: 100%;
      overflow-x: auto;
      -webkit-overflow-scrolling: touch;
      border: 1px solid #0f3460;
      border-radius: 6px;
    }

    .message-content table.md-table {
      border-collapse: collapse;
      white-space: normal;
      width: 100%;
      font-size: 14px;
    }

    .message-content table.md-table th,
    .message-content table.md-table td {
      padding: 8px 12px;
      border-bottom: 1px solid #0f3460;
      border-right: 1px solid #0f3460;
      text-align: left;
      vertical-align: top;
      white-space: normal;
      /* cells hold prose: a long id breaks inside the cell instead of
         widening the table past the card */
      overflow-wrap: break-word;
      overflow-wrap: anywhere;
    }

    .message-content table.md-table th:last-child,
    .message-content table.md-table td:last-child {
      border-right: none;
    }

    .message-content table.md-table thead th {
      background: #0f3460;
      color: #4ecdc4;
      font-weight: 600;
    }

    .message-content table.md-table tbody tr:nth-child(even) {
      background: #1a1a2e;
    }

    .message-content table.md-table tbody tr:last-child td {
      border-bottom: none;
    }

    /* Inline code style */
    .message-content .inline-code {
      background: #0f3460;
      color: #4ecdc4;
      padding: 2px 6px;
      border-radius: 3px;
      font-family: 'Consolas', 'Monaco', 'Courier New', monospace;
      font-size: 0.9em;
      overflow-wrap: break-word;
      overflow-wrap: anywhere;
    }

    /* Bold and italic */
    .message-content strong {
      color: #e94560;
      font-weight: 600;
    }

    .message-content em {
      color: #f66a0a;
      font-style: italic;
    }

    /* Markdown headings. The card keeps `white-space: pre-wrap`, so
       `white-space: normal` has to be restored here: otherwise the wrap mode
       preserves the indentation of a wrapped heading line. The positive
       margins are what separate the heading from the prose around it. */
    .message-content h1,
    .message-content h2,
    .message-content h3,
    .message-content h4,
    .message-content h5,
    .message-content h6 {
      white-space: normal;
      color: #4ecdc4;
      font-weight: 600;
      line-height: 1.35;
      margin: 16px 0 8px;
      overflow-wrap: break-word;
      overflow-wrap: anywhere;
    }

    .message-content h1:first-child,
    .message-content h2:first-child,
    .message-content h3:first-child,
    .message-content h4:first-child,
    .message-content h5:first-child,
    .message-content h6:first-child {
      margin-top: 0;
    }

    .message-content h1 { font-size: 22px; }
    .message-content h2 { font-size: 19px; }
    .message-content h3 { font-size: 17px; }
    .message-content h4 { font-size: 15px; }
    .message-content h5 { font-size: 14px; }
    .message-content h6 { font-size: 13px; color: #888; }

    /* Mobile: the headings have to stay proportional to the smaller text. */
    @media (max-width: 640px) {
      .message-content h1 { font-size: 19px; }
      .message-content h2 { font-size: 17px; }
      .message-content h3 { font-size: 15px; }
    }

    .reasoning-content {
      background: #1a1a2e;
      padding: 12px;
      border-left: 3px solid #e94560;
      margin: 10px 0;
      border-radius: 4px;
      color: #b0b0b0;
      font-style: italic;
      white-space: pre-wrap;
      overflow-wrap: break-word;
      overflow-wrap: anywhere;
      max-height: 300px;
      overflow-y: auto;
    }

    .reasoning-content::before {
      content: '💭 Thinking:\A';
      color: #e94560;
      font-weight: bold;
      font-style: normal;
      display: block;
      margin-bottom: 8px;
    }

    .tool-calls {
      background: #0f3460;
      padding: 12px;
      border-radius: 4px;
      margin: 10px 0;
    }

    .tool-call {
      margin: 8px 0;
    }

    .tool-call-header {
      color: #f66a0a;
      font-weight: 600;
      margin-bottom: 5px;
      overflow-wrap: break-word;
      overflow-wrap: anywhere;
    }

    .tool-call-header::before {
      content: '🔧 ';
    }

    .tool-function-name {
      color: #e94560;
      font-family: 'Consolas', monospace;
      overflow-wrap: break-word;
      overflow-wrap: anywhere;
    }

    .tool-arguments {
      background: #1a1a2e;
      padding: 8px;
      border-radius: 4px;
      margin-top: 8px;
      font-family: 'Consolas', monospace;
      font-size: 13px;
      color: #4ecdc4;
      white-space: pre-wrap;
      overflow-wrap: break-word;
      overflow-wrap: anywhere;
      overflow-x: auto;
      max-height: 200px;
      overflow-y: auto;
    }

    .tool-result {
      margin-top: 8px;
    }

    .tool-result-header {
      color: #28a745;
      font-weight: 600;
      overflow-wrap: break-word;
      overflow-wrap: anywhere;
    }

    .tool-result-header::before {
      content: '✅ ';
    }

    .tool-result-content {
      background: #1a1a2e;
      padding: 8px;
      border-radius: 4px;
      margin-top: 8px;
      font-family: 'Consolas', monospace;
      font-size: 13px;
      color: #888;
      white-space: pre-wrap;
      overflow-wrap: break-word;
      overflow-wrap: anywhere;
      max-height: 300px;
      overflow-y: auto;
      border: 1px solid #0f3460;
    }

    .tool-error {
      background: #2d1b1b;
      border-left: 3px solid #e94560;
      padding: 12px;
      margin: 10px 0;
      border-radius: 4px;
      overflow-wrap: break-word;
      overflow-wrap: anywhere;
    }

    .tool-error-header {
      color: #e94560;
      font-weight: 600;
    }

    .tool-error-header::before {
      content: '❌ ';
    }

    .on-complete {
      background: #162447;
      padding: 12px;
      border-radius: 4px;
      margin-top: 10px;
      border: 1px solid #28a745;
      overflow-wrap: break-word;
      overflow-wrap: anywhere;
    }

    .on-complete-header {
      color: #28a745;
      font-weight: 600;
    }

    .on-complete-header::before {
      content: '✅ ';
    }

    .usage-stats {
      margin-top: 8px;
      color: #888;
      font-size: 13px;
      overflow-wrap: break-word;
      overflow-wrap: anywhere;
    }

    .usage-stats::before {
      content: '📊 ';
    }

    .usage-stats.cached {
      color: #4CAF50;
      margin-top: 4px;
    }

    .usage-stats.cached::before {
      content: '💾 ';
    }

    .error-message {
      background: #2d1b1b;
      color: #e94560;
      padding: 12px;
      border-radius: 4px;
      margin: 10px 0;
      /* API errors embed long unbroken ids (request ids, URLs); break them
         instead of pushing the card past the window edge. */
      overflow-wrap: break-word;
      overflow-wrap: anywhere;
    }

    img {
      max-width: 100%;
      height: auto;
    }

    /* Scrollbar styles */
    .meta-value-scrollable::-webkit-scrollbar,
    .tool-result-content::-webkit-scrollbar,
    .tool-arguments::-webkit-scrollbar,
    .reasoning-content::-webkit-scrollbar,
    .table-wrap::-webkit-scrollbar,
    .message-content pre::-webkit-scrollbar {
      width: 8px;
      height: 8px;
    }

    .meta-value-scrollable::-webkit-scrollbar-track,
    .tool-result-content::-webkit-scrollbar-track,
    .tool-arguments::-webkit-scrollbar-track,
    .reasoning-content::-webkit-scrollbar-track,
    .table-wrap::-webkit-scrollbar-track,
    .message-content pre::-webkit-scrollbar-track {
      background: #0f3460;
      border-radius: 4px;
    }

    .meta-value-scrollable::-webkit-scrollbar-thumb,
    .tool-result-content::-webkit-scrollbar-thumb,
    .tool-arguments::-webkit-scrollbar-thumb,
    .reasoning-content::-webkit-scrollbar-thumb,
    .table-wrap::-webkit-scrollbar-thumb,
    .message-content pre::-webkit-scrollbar-thumb {
      background: #e94560;
      border-radius: 4px;
    }

    .meta-value-scrollable::-webkit-scrollbar-thumb:hover,
    .tool-result-content::-webkit-scrollbar-thumb:hover,
    .tool-arguments::-webkit-scrollbar-thumb:hover,
    .reasoning-content::-webkit-scrollbar-thumb:hover,
    .table-wrap::-webkit-scrollbar-thumb:hover,
    .message-content pre::-webkit-scrollbar-thumb:hover {
      background: #ff6b8a;
    }

    /* Mobile: use the width that is actually available, drop fixed insets,
       and collapse the metadata grid so nothing is pushed off-screen. */
    @media (max-width: 640px) {
      body {
        padding: 10px;
      }

      .container {
        max-width: 100%;
      }

      .session-header {
        padding: 14px;
        border-radius: 6px;
        margin-bottom: 12px;
      }

      .session-header h1 {
        font-size: 20px;
        margin-bottom: 12px;
      }

      .session-meta {
        grid-template-columns: 1fr;
        gap: 10px;
      }

      .messages {
        border-radius: 6px;
      }

      .earlier-bar {
        padding: 10px 12px;
      }

      .message {
        padding: 12px;
      }

      .message-content pre {
        padding: 12px;
      }

      .role-badge,
      .timestamp {
        font-size: 12px;
      }

      .meta-value-scrollable,
      .reasoning-content,
      .tool-arguments,
      .tool-result-content {
        max-height: 220px;
      }
    }
  ]]

  local body_parts = {}
  if first > 1 then
    table.insert(body_parts, earlier_button(first, limit))
  end
  table.insert(
    body_parts,
    '<div class="message-list" id="chat-message-list">'
  )
  table.insert(body_parts, render_messages(messages, first, last))
  table.insert(body_parts, '</div>')

  local html = string.format(
    [[
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0, viewport-fit=cover">
  <title>Chat Session - %s</title>
  <link rel="stylesheet" href="https://cdnjs.cloudflare.com/ajax/libs/highlight.js/11.9.0/styles/atom-one-dark.min.css">
  <style>%s</style>
</head>
<body>
  <div class="container">
    %s
    <div class="messages" id="chat-messages" data-session="%s">
      %s
    </div>
  </div>
  <script src="https://cdnjs.cloudflare.com/ajax/libs/highlight.js/11.9.0/highlight.min.js"></script>
  <script>hljs.highlightAll();</script>
  <script>
    /* Older pages are fetched on demand: the page ships only the newest
       page, so a long session no longer renders thousands of cards. */
    (function () {
      var button = document.getElementById('chat-load-earlier');
      if (!button) return;
      var list = document.getElementById('chat-message-list');
      var container = document.getElementById('chat-messages');
      if (!list || !container) return;
      var sessionId = container.getAttribute('data-session') || '';
      button.addEventListener('click', function () {
        if (button.disabled) return;
        var before = parseInt(button.getAttribute('data-before'), 10) || 0;
        var limit = parseInt(button.getAttribute('data-page-size'), 10) || 0;
        var label = button.textContent;
        button.disabled = true;
        button.textContent = '\u2191 Loading earlier messages\u2026';
        var url = '/session?id=' + encodeURIComponent(sessionId)
          + '&before=' + before;
        if (limit > 0) url += '&limit=' + limit;
        fetch(url)
          .then(function (res) {
            if (!res.ok) throw new Error('HTTP ' + res.status);
            var next = res.headers.get('X-Preview-Before');
            return res.text().then(function (html) {
              return { html: html, next: next };
            });
          })
          .then(function (result) {
            var holder = document.createElement('div');
            holder.innerHTML = result.html;
            var fragment = document.createDocumentFragment();
            while (holder.firstChild) {
              fragment.appendChild(holder.firstChild);
            }
            list.insertBefore(fragment, list.firstChild);
            var nextBefore = parseInt(result.next, 10);
            if (!nextBefore || nextBefore <= 1) {
              button.parentNode.removeChild(button);
              return;
            }
            var hidden = nextBefore - 1;
            button.setAttribute('data-before', String(nextBefore));
            button.textContent = '\u2191 ' + hidden + ' earlier message'
              + (hidden === 1 ? '' : 's') + ' hidden \u00b7 load them';
            button.disabled = false;
          })
          .catch(function (err) {
            button.disabled = false;
            button.textContent = label;
            alert('Failed to load earlier messages: ' + err.message);
          });
      });
    })();
  </script>
</body>
</html>
  ]],
    escape_html(session_data.id or 'unknown'),
    css,
    generate_header(session_data),
    escape_html(session_data.id or 'unknown'),
    table.concat(body_parts, '\n')
  )

  return html
end

return M

