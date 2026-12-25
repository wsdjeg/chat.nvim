---
layout: default
title: Tools
nav_order: 5
has_children: true
---

<!-- prettier-ignore-start -->
# Tools
{: .no_toc }
## Table of contents
{: .no_toc }
<!-- prettier-ignore-end -->

<!-- prettier-ignore -->
- content
{:toc}

---

chat.nvim supports tool call functionality, allowing the AI assistant to interact with your filesystem, manage memories, and perform other operations during conversations. Tools are invoked using the `@tool_name` syntax directly in your messages.

---

## Lazy Tool Loading

By default, chat.nvim uses lazy tool loading to save prompt tokens: only the essential tools (`tools.essential`) plus the `find_tool` discovery tool are sent with each request. `find_tool` embeds a catalog of all available tools; the AI model looks up any other tool by name or keyword and receives a one-line confirmation (e.g. `Enabled tool "git_log".`), and the enabled tool's full description and parameter schema appear in the tools list of the next request.

`find_tool` accepts either a single `query` string or an array of strings, so several tools can be enabled in one call: `@find_tool query=["git_add", "git_commit"]`. Matching goes exact name → substring (name or introduction) → fuzzy subsequence abbreviation (`gcm` → `git_commit`), with the fuzzy step only used as a fallback so it never overrides an exact or substring hit.

Tool activation is turn-scoped: when the model replies with plain text (no tool calls), the turn is complete and activated tools are cleared, so the next turn starts fresh from the essential toolset. Tools already called in the still-open turn are automatically re-included in requests (self-healing after an abort or restart mid tool-call loop).

A typical turn looks like this:

```
1. You send a message; the request carries the essential toolset + find_tool.
2. The model looks up a tool it needs: @find_tool query="git commit".
3. git_commit is activated for this turn and becomes callable in the next response.
4. The model keeps calling tools (@git_add, @git_commit, ...); tools already used
   in this turn are re-included automatically.
5. The model replies with plain text (no tool call); the turn ends and activation
   is cleared.
```

```lua
require('chat').setup({
  tools = {
    lazy = true, -- default; set false to send all tools with every request
    essential = { 'read_file', 'list_directory', 'search_text', 'find_files', 'get_time' },
  },
})
```

See [find_tool](./find_tool.md) for details.

---

## MCP Tools

MCP (Model Context Protocol) tools are automatically discovered and integrated when MCP servers are configured. These tools follow the naming pattern `mcp_<server>_<tool>` and work seamlessly with built-in tools.

### Example MCP Tools

- `mcp_open_webSearch_search` - Web search via MCP server
- `mcp_open_webSearch_fetchGithubReadme` - Fetch GitHub README via MCP
- `mcp_open_webSearch_fetchCsdnArticle` - Fetch CSDN article via MCP

MCP tools are automatically available when their servers are configured in the `mcp` section of your setup configuration. See [MCP Configuration](../mcp/) for details.

---

## Available Tools

Here is a list of 52 built-in tools:

| Tool                                         | Description                                                        |
| -------------------------------------------- | ------------------------------------------------------------------ |
| [read_file](./read_file.md)                  | Reads the content of a file                                        |
| [write_file](./write_file.md)                | Write, modify, or delete file content (str_replace, chmod)        |
| [copy_file](./copy_file.md)                  | Copy a file or directory (recursive)                               |
| [create_directory](./create_directory.md)    | Create a directory (including parent directories)                  |
| [delete_directory](./delete_directory.md)    | Delete a directory (recursive)                                    |
| [file_info](./file_info.md)                  | Get file or directory metadata                                     |
| [list_directory](./list_directory.md)        | List directory contents with file metadata                         |
| [move_file](./move_file.md)                  | Move or rename a file/directory                                    |
| [find_files](./find_files.md)                | Finds files in the current working directory                       |
| [search_text](./search_text.md)              | Advanced text search using ripgrep                                 |
| [find_tool](./find_tool.md)                  | Search and discover tools by name/keyword/fuzzy abbreviation (lazy loading) |
| [extract_memory](./extract_memory.md)        | Extract memories from conversation text                            |
| [recall_memory](./recall_memory.md)          | Retrieve relevant information from memory system                   |
| [set_prompt](./set_prompt.md)                | Set system prompt from file                                        |
| [fetch_web](./fetch_web.md)                  | Fetch content from web URLs                                        |
| [web_search](./web_search.md)                | Search the web using multiple engines                              |
| [mastodon](./mastodon.md)                    | Read-only Mastodon access: fetch toots/threads, search, timelines  |
| [get_time](./get_time.md)                    | Get current time and date information                              |
| [get_weather](./get_weather.md)              | Get weather data from Meizu weather API                            |
| [lsp_diagnostics](./lsp_diagnostics.md)      | Get LSP diagnostics for a file                                     |
| [officecli](./officecli.md)                  | View office documents (Excel .xlsx)                                |
| [ffmpeg](./ffmpeg.md)                        | Convert images to WebP format using ffmpeg                         |
| [make](./make.md)                            | Run make targets                                                   |
| [git_add](./git_add.md)                      | Stage file changes for commit                                      |
| [git_branch](./git_branch.md)                | Manage git branches                                                |
| [git_checkout](./git_checkout.md)            | Switch branches or restore files                                   |
| [git_commit](./git_commit.md)                | Create a git commit                                                |
| [git_config](./git_config.md)                | Get, set, or list git configuration                                |
| [git_diff](./git_diff.md)                    | Run git diff to compare changes                                    |
| [git_fetch](./git_fetch.md)                  | Fetch changes from remote repository                               |
| [git_log](./git_log.md)                      | Show commit logs with filters                                      |
| [git_merge](./git_merge.md)                  | Merge branches                                                     |
| [git_pull](./git_pull.md)                    | Pull changes from remote and merge                                 |
| [git_push](./git_push.md)                    | Push commits to remote repository                                  |
| [git_rebase](./git_rebase.md)                | Rebase current branch onto another branch                         |
| [git_remote](./git_remote.md)                | Manage remote repositories                                         |
| [git_reset](./git_reset.md)                  | Reset current HEAD to specified state                              |
| [git_show](./git_show.md)                    | Show detailed changes of a specific commit                         |
| [git_stash](./git_stash.md)                  | Stash changes in git repository                                    |
| [git_status](./git_status.md)                | Show the working tree status                                       |
| [git_tag](./git_tag.md)                      | Manage git tags                                                    |
| [get_history](./get_history.md)              | Get conversation history messages (with search)                   |
| [plan](./plan.md)                            | Multi-step task plans: create steps, run them one by one, review  |
| [user_profile](./user_profile.md)            | Manage user profiles (人物画像) for personalized assistance        |
| [schedule_task](./schedule_task.md)          | Schedule tasks to be executed at a future time (with skip_if_busy)|
| [send_email](./send_email.md)                | Send an email via the system `mail` command                        |
| [bitable](./bitable.md)                      | Read and write Feishu/Lark Bitable (多维表格) records              |
| [lark_sheets](./lark_sheets.md)              | Read and write Feishu/Lark Sheets (电子表格) cell values           |
| [lark_docx](./lark_docx.md)                  | Read and write Feishu/Lark Docs (云文档) as markdown                |
| [get_accessible_sessions](./get_accessible_sessions.md) | List other sessions that allow this session to access them       |
| [send_message_to_session](./send_message_to_session.md) | Send a message to another session whose whitelist allows this one |
| [get_session_reply](./get_session_reply.md)  | Read another session's final assistant reply (optionally waiting)  |

---

## Third-party Tools

### zettelkasten_create
Create new zettelkasten notes, provided by [zettelkasten.nvim](https://github.com/wsdjeg/zettelkasten.nvim).

#### Usage

```
@zettelkasten_create <parameters>
```

#### Parameters

| Parameter | Type   | Description                        |
| --------- | ------ | ---------------------------------- |
| `title`   | string | The title of zettelkasten note     |
| `content` | string | The note body of zettelkasten      |
| `tags`    | array  | Optional tags for the note (max 3) |

---

### zettelkasten_get

Retrieve zettelkasten notes by tags, provided by [zettelkasten.nvim](https://github.com/wsdjeg/zettelkasten.nvim).

#### Usage

```
@zettelkasten_get <tags>
```

#### Parameters

| Parameter | Type  | Description                                         |
| --------- | ----- | --------------------------------------------------- |
| `tags`    | array | Tags to search for (e.g., `["programming", "vim"]`) |

---

## How to Use Tools

### 1. Direct invocation

Include the tool call directly in your message:

```
Can you review this code? @read_file ./my_script.lua
```

### 2. Multiple tools

Combine multiple tools in a single message:

```
Compare these two configs: @read_file ./config1.json @read_file ./config2.json
```

### 3. Natural integration

The tool calls can be embedded naturally within your questions:

```
What's wrong with this function? @read_file ./utils.lua
```

### 4. Memory management

Use memory tools for context-aware conversations:

```
Based on what we discussed earlier about Vim: @recall_memory query="vim"
```

The AI assistant will process the tool calls, execute the specified operations, and incorporate their results into its response.

---

## Custom Tools

chat.nvim supports both synchronous and **asynchronous** custom tools. Users can create `lua/chat/tools/<tool_name>.lua` file in their Neovim runtime path.

This module should provide at least two functions: `scheme()` and `<tool_name>` function. The `scheme()` function returns a table describing the tool's schema (name, description, parameters). The `<tool_name>` function is the actual implementation that will be called when the tool is invoked.

### Argument Normalization

Before your handler is invoked, decoded arguments are normalized against the tool's own `scheme()` (`tools.normalize_arguments`), fixing common model mistakes at the entry point:

- **boolean params**: `"true"` / `"false"` strings are converted to real booleans, numeric `0` / `1` to `false` / `true`. Without this, `"false"` is truthy in Lua and flips flag semantics (`git_push force="false"` would trigger `--force`).
- **number / integer params**: numeric strings are converted to numbers (`"10"` → `10`). Comparisons and `string.format('%d', ...)` raise on strings.
- **array params**: a bare string is wrapped into a single-element table (`"*.lua"` → `{ "*.lua" }`), and items are coerced toward the declared `items` type (`{ "1", "2" }` → `{ 1, 2 }` for integer arrays).
- **JSON null**: values decoding to `vim.NIL` (which is truthy in Lua) are dropped, so `if action.x then` checks work as expected.

Values that cannot be converted are passed through untouched — your own validation should still reject them with a clear error message. Properties declared with `anyOf` (multiple types) and unknown properties are never coerced.

Handlers can therefore assume: a declared `boolean` param arrives as a real boolean, a declared `number`/`integer` as a number, and a declared `array` as a table.

### Tool Call Display (`M.info`)

A tool module can export `info(arguments, ctx)` to control the line the chat
buffer shows after `🔧 Executing tool: `. It returns a string; the first line
lands right after the prefix and every following line is indented to align
under it.

Prose arguments — a commit message with a body — read badly inline: the whole
message becomes one enormous header line. `chat.tool_display.format_message()`
handles that case for you:

```lua
local tool_display = require('chat.tool_display')

function M.info(action, ctx)
  local ok, args = pcall(vim.json.decode, action)
  if ok then
    local parts = { 'git_commit' }
    if args.amend then
      table.insert(parts, 'amend=true')
    end
    -- `message` last: a multi-line value renders as a `>` block, and
    -- anything appended after it would land on the block's last line.
    if args.message then
      table.insert(parts, tool_display.format_message(args.message))
    end
    return table.concat(parts, ' ')
  end
  return 'git_commit'
end
```

A single-line value stays inline (`message="fix: crash on start"`); a
multi-line value keeps only the key on the header and returns the body as a
`>` blockquote below it:

```
[20:34:22] 🤖 Bot: 🔧 Executing tool: git_commit amend=true message=
> refactor(客户): 统一口径
>
> - 第一条
> - 第二条
```

Lines starting with `>` are drawn flush left by the formatter, so the body
reads like text instead of being pushed to the right margin. Trailing blank
lines are trimmed, and an empty message line becomes a bare `>` so paragraph
breaks survive.

Keep a block-producing parameter **last** in the parts list — anything appended
after it joins the block's final line.

### Synchronous Tool Example

Here is an example for a synchronous `get_weather` tool:

```lua
local M = {}

function M.get_weather(action)
  if not action.city or action.city == '' then
    return { error = 'City name is required for weather information.' }
  end

  -- ... synchronous implementation ...

  return { content = 'Weather in ...' }
end

function M.scheme()
  return {
    type = 'function',
    ['function'] = {
      name = 'get_weather',
      description = 'Get weather information for a specific city.',
      parameters = {
        type = 'object',
        properties = {
          city = {
            type = 'string',
            description = 'City name',
          },
          unit = {
            type = 'string',
            description = 'Temperature unit (celsius or fahrenheit)',
            enum = { 'celsius', 'fahrenheit' },
          },
        },
        required = { 'city' },
      },
    },
  }
end

return M
```

### Asynchronous Tool Example

For long-running operations, you can create asynchronous tools using `job.nvim`:

```lua
local M = {}
local job = require('job')

function M.fetch_data(action, ctx)
  if not action.url or action.url == '' then
    return { error = 'URL is required.' }
  end

  local stdout = {}
  local stderr = {}

  local jobid = job.start({
    'curl',
    '-s',
    action.url,
  }, {
    on_stdout = function(_, data)
      for _, v in ipairs(data) do
        table.insert(stdout, v)
      end
    end,
    on_stderr = function(_, data)
      for _, v in ipairs(data) do
        table.insert(stderr, v)
      end
    end,
    on_exit = function(id, code, signal)
      if code == 0 and signal == 0 then
        ctx.callback({
          content = table.concat(stdout, '\n'),
          jobid = id,
        })
      else
        ctx.callback({
          error = 'Failed to fetch data: ' .. table.concat(stderr, '\n'),
          jobid = id,
        })
      end
    end,
  })

  if jobid > 0 then
    return { jobid = jobid }
  else
    return { error = 'Failed to start job' }
  end
end

function M.scheme()
  return {
    type = 'function',
    ['function'] = {
      name = 'fetch_data',
      description = 'Fetch data from a URL asynchronously.',
      parameters = {
        type = 'object',
        properties = {
          url = {
            type = 'string',
            description = 'URL to fetch data from',
          },
        },
        required = { 'url' },
      },
    },
  }
end

return M
```

### Key Points for Asynchronous Tools

{: .info }

> 1. Accept a second `ctx` parameter containing `{ cwd, session, callback }`
> 2. Return `{ jobid = <number> }` when starting async operation
> 3. Call `ctx.callback({ content = "..." })` or `ctx.callback({ error = "..." })` when done
> 4. The callback must include `jobid` in the result to match the async tracking
> 5. chat.nvim will wait for all async tools to complete before sending results to AI

---

## Next Steps

- [Memory System](../memory/) - Learn about the memory system
- [HTTP API](../api/http/) - HTTP API integration
- [IM Integration](../integrations/) - Instant messaging integrations

