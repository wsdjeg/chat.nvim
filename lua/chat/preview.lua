-- lua/chat/preview.lua
local M = {}

local config = require('chat.config')
local usage_util = require('chat.usage')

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

-- Parse markdown code blocks and convert to HTML
local function parse_markdown_code_blocks(text)
  if not text then
    return ''
  end

  local result = {}
  local pos = 1
  local len = #text

  while pos <= len do
    -- Find opening code fence: ```language
    local start_fence = text:find('```', pos)

    if not start_fence then
      -- No more code blocks, escape and add remaining text
      local remaining = text:sub(pos)
      local escaped = escape_html(remaining)
      -- Parse inline markdown (bold, italic, inline code)
      escaped = escaped:gsub('%*%*([^*]+)%*%*', '<strong>%1</strong>')
      escaped = escaped:gsub('%*([^*]+)%*', '<em>%1</em>')
      escaped =
        escaped:gsub('`([^`]+)`', '<code class="inline-code">%1</code>')
      table.insert(result, escaped)
      break
    end

    -- Check if this is on its own line (start of a code block)
    local before_fence = text:sub(pos, start_fence - 1)
    if start_fence > pos then
      local last_char = before_fence:sub(-1)
      if last_char ~= '\n' and last_char ~= '' then
        -- Not a code block start, treat as inline code marker or regular text
        -- Add text including the ```
        local escaped = escape_html(text:sub(pos, start_fence + 2))
        -- Check for inline code
        escaped =
          escaped:gsub('`([^`]+)`', '<code class="inline-code">%1</code>')
        table.insert(result, escaped)
        pos = start_fence + 3
        goto continue
      end
    end

    -- Add text before code block (with markdown parsing)
    if start_fence > pos then
      local before = text:sub(pos, start_fence - 1)
      local escaped = escape_html(before)
      -- Parse inline markdown
      escaped = escaped:gsub('%*%*([^*]+)%*%*', '<strong>%1</strong>')
      escaped = escaped:gsub('%*([^*]+)%*', '<em>%1</em>')
      escaped =
        escaped:gsub('`([^`]+)`', '<code class="inline-code">%1</code>')
      table.insert(result, escaped)
    end

    -- Extract language identifier
    local after_fence = text:sub(start_fence + 3)
    local lang_end = after_fence:find('\n')
    local lang = ''
    local code_start = 1

    if lang_end then
      lang = after_fence:sub(1, lang_end - 1):match('^%s*(%S*)')
      if not lang then
        lang = ''
      end
      code_start = lang_end + 1
    end

    -- Find closing fence: ``` must be on its own line
    local code_and_rest = after_fence:sub(code_start)
    local end_fence = nil
    local search_pos = 1

    while search_pos <= #code_and_rest do
      local possible_end = code_and_rest:find('```', search_pos)
      if not possible_end then
        break
      end

      -- Check if ``` is on its own line
      local before_match = code_and_rest:sub(1, possible_end - 1)
      local last_newline = before_match:match('\n([^\n]*)$') or before_match

      -- Check character after ```
      local after_match = code_and_rest:sub(possible_end + 3)
      local next_char = after_match:sub(1, 1)

      -- Valid end fence: preceded by newline (or at start), followed by newline or end of string
      if
        (
          possible_end == 1
          or code_and_rest:sub(possible_end - 1, possible_end - 1) == '\n'
        )
        and (next_char == '\n' or next_char == '' or next_char == nil)
      then
        end_fence = possible_end
        break
      end

      search_pos = possible_end + 1
    end

    if end_fence then
      -- Extract and escape code content
      local code = code_and_rest:sub(1, end_fence - 1)
      -- Trim trailing newlines
      code = code:match('^(.-)%s*$') or code
      lang = lang ~= '' and lang or 'plaintext'

      -- Escape code content for HTML
      local escaped_code = escape_html(code)

      -- Build code block HTML
      table.insert(
        result,
        string.format(
          '<pre><code class="language-%s">%s</code></pre>',
          lang,
          escaped_code
        )
      )

      -- Move position after closing fence
      pos = start_fence + 3 + code_start - 1 + end_fence + 2
    else
      -- No closing fence found, treat as regular text
      local remaining = text:sub(pos)
      local escaped = escape_html(remaining)
      table.insert(result, escaped)
      break
    end

    ::continue::
  end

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
      .. parse_markdown_code_blocks(msg.content)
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

-- Generate full HTML page
function M.generate_html(session_data)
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
    .message,
    .message-content,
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
    .message-content pre::-webkit-scrollbar {
      width: 8px;
      height: 8px;
    }

    .meta-value-scrollable::-webkit-scrollbar-track,
    .tool-result-content::-webkit-scrollbar-track,
    .tool-arguments::-webkit-scrollbar-track,
    .reasoning-content::-webkit-scrollbar-track,
    .message-content pre::-webkit-scrollbar-track {
      background: #0f3460;
      border-radius: 4px;
    }

    .meta-value-scrollable::-webkit-scrollbar-thumb,
    .tool-result-content::-webkit-scrollbar-thumb,
    .tool-arguments::-webkit-scrollbar-thumb,
    .reasoning-content::-webkit-scrollbar-thumb,
    .message-content pre::-webkit-scrollbar-thumb {
      background: #e94560;
      border-radius: 4px;
    }

    .meta-value-scrollable::-webkit-scrollbar-thumb:hover,
    .tool-result-content::-webkit-scrollbar-thumb:hover,
    .tool-arguments::-webkit-scrollbar-thumb:hover,
    .reasoning-content::-webkit-scrollbar-thumb:hover,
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
    <div class="messages">
      %s
    </div>
  </div>
  <script src="https://cdnjs.cloudflare.com/ajax/libs/highlight.js/11.9.0/highlight.min.js"></script>
  <script>hljs.highlightAll();</script>
</body>
</html>
  ]],
    escape_html(session_data.id or 'unknown'),
    css,
    generate_header(session_data),
    table.concat(
      vim.tbl_map(generate_message, session_data.messages or {}),
      '\n'
    )
  )

  return html
end

return M

