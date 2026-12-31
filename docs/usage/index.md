---
layout: default
title: Usage
nav_order: 4
has_children: false
---

<!-- prettier-ignore-start -->
# Usage
{: .no_toc }
## Table of contents
{: .no_toc }
<!-- prettier-ignore-end -->

<!-- prettier-ignore -->
- content
{:toc}

---

chat.nvim provides several commands to manage your AI conversations. The main command is `:Chat`, which opens the chat window. You can also navigate between sessions using the following commands.

## Basic Commands

| Command               | Description                                         |
| --------------------- | --------------------------------------------------- |
| `:Chat`               | Open the chat window with the current session       |
| `:Chat new`           | Start a new chat session                            |
| `:Chat prev`          | Switch to the previous chat session                 |
| `:Chat next`          | Switch to the next chat session                     |
| `:Chat delete`        | Delete current session and create new empty session |
| `:Chat clear`         | Clear all messages in current session               |
| `:Chat cd <dir>`      | Change current session cwd, open chat window        |
| `:Chat save <path>`   | Save current session to specified file path         |
| `:Chat load <path>`   | Load session from file path or URL                  |
| `:Chat share`         | Share current session via pastebin                  |
| `:Chat preview`       | Open HTML preview of current session in browser     |
| `:Chat bridge <platform>` | Bind current session to external platform        |
| `:Chat bridge <platform> <chat_id>` | Bind current session to one conversation of that platform (Lark / Discord / Telegram) |
| `:Chat unbridge [platform...]` | Unbind integrations (no argument unbinds all) |
| `:Chat weixin login`  | Sign in to personal WeChat by scanning a QR code    |
| `:Chat weixin status` | Show WeChat login, polling state and credential file |
| `:Chat weixin logout` | Log out and clear stored WeChat credentials         |

---

## MCP Commands

Manage MCP (Model Context Protocol) servers with the following commands:

### Stop MCP servers

```vim
:Chat mcp stop
```

Stops all running MCP servers and cleans up resources.

### Start MCP servers

```vim
:Chat mcp start
```

Starts all configured MCP servers. Note: Servers are automatically started when opening the chat window.

### Restart MCP servers

```vim
:Chat mcp restart
```

Restarts all MCP servers (stops and starts with a delay for cleanup).

{: .info }

> - MCP servers are automatically started when you open the chat window (`:Chat`)
> - MCP servers are automatically stopped when you exit Neovim
> - Use these commands for manual control if needed (e.g., after changing configuration)

---

## Parallel Sessions

chat.nvim supports running multiple chat sessions simultaneously, with each session operating independently:

- **Independent Model Selection**: Each session can use a different AI model (e.g., Session A with DeepSeek, Session B with GitHub AI)
- **Separate Contexts**: Sessions maintain their own conversation history, working directory, and settings
- **Quick Switching**: Use `:Chat prev` and `:Chat next` to navigate between active sessions
- **Isolated Workflows**: Perfect for comparing model responses or working on multiple projects simultaneously

### Workflow Example

1. Start a session with DeepSeek: `:Chat new` (then select DeepSeek model)
2. Switch to GitHub AI for a different task: `:Chat new` (select GitHub model)
3. Toggle between sessions: `:Chat prev` / `:Chat next`
4. Each session preserves its unique context and conversation flow

---

## Examples

### 1. Start a new conversation

```vim
:Chat new
```

This creates a fresh session and opens the chat window.

### 2. Resume a previous conversation

```vim
:Chat prev
```

Cycles backward through your saved sessions.

### 3. Switch to the next conversation

```vim
:Chat next
```

Cycles forward through your saved sessions.

### 4. Open or force to the chat window

```vim
:Chat
```

This command will not change current sessions.

### 5. Delete current session

```vim
:Chat delete
```

Cycles to next session or create a new session if current session is latest one.

### 6. Change the working directory of current session

```vim
:Chat cd ../picker.nvim/
```

If the current session is in progress, the working directory will not be changed, and a warning message will be printed.

### 7. Clear messages in current session

```vim
:Chat clear
```

If the current session is in progress, a warning message will be printed, and current session will not be cleared. This command also will forced to chat window.

### 8. Work with multiple parallel sessions

```vim
" Start first session with DeepSeek
:Chat new
" Select DeepSeek as provider and choose a model

" Start second session with GitHub AI
:Chat new
" Select GitHub as provider and choose a model

" Switch between sessions
:Chat prev  " Go to first session
:Chat next  " Go to second session
```

This enables simultaneous conversations with different AI assistants for different tasks.

### 9. Save current session to a file

```vim
:Chat save ~/sessions/my-session.json
```

Saves the current session to a JSON file for backup or sharing.

### 10. Load session from file

```vim
:Chat load ~/sessions/my-session.json
```

Loads a previously saved session from a JSON file.

### 11. Load session from URL

```vim
:Chat load https://paste.rs/xxxxx
```

Loads a session from a URL (e.g., from paste.rs).

### 12. Share current session

```vim
:Chat share
```

Uploads the current session to paste.rs and copies the URL to clipboard. This allows easy sharing of conversations with others.

### 13. Preview current session in browser

```vim
:Chat preview
```

Opens an HTML preview of the current session in your default browser. The preview includes session metadata, messages, tool calls, and token usage statistics. You can also use `<C-o>` in the picker's chat source to open previews.

Message bodies are rendered from markdown: fenced code blocks, ATX headings
(`#` to `######`), GFM tables with their column alignment, and the inline
`**bold**`, `*italic*` and `` `code` `` markers. Everything else stays escaped
plain text with the line breaks the model wrote, and a markdown construct
nested in a fenced code block stays code.

Inline code spans pair by backtick run length, so a double-backtick span that
holds a backtick sample renders as one span instead of spilling the sample out
as stray backticks, and `**bold**` / `*italic*` inside a span stay literal.

The generated page is responsive, so it can be read on a phone as well as on a
desktop browser:

- every message component (content, thinking, tool arguments, tool results,
  errors, usage stats) is constrained to the width of its parent card, so a
  single message can never push the page wider than the viewport
- long unbroken strings - API request IDs, URLs, file paths, base64 blobs -
  wrap inside the card instead of running past its right edge
- code blocks keep their formatting and scroll horizontally *inside* the card
  rather than stretching it
- markdown tables are rendered as real `<table>` elements with their column
  alignment, and scroll horizontally inside the card the same way code blocks
  do
- below `640px` the padding shrinks and the session metadata grid collapses to
  a single column, so the full screen width is used instead of leaving a wide
  empty margin on the right

**Paging:** the page starts with the newest `preview.page_size` messages
(default `20`). When older history remains a control appears at the top of the
message list:

```
↑ 812 earlier messages hidden · load them
```

Pressing it fetches the previous page and prepends it, so a long session opens
instantly instead of rendering thousands of cards at once. Set
`preview.page_size = 0` to render the whole session in one document. See
[HTML Preview Paging](../configuration.md#html-preview-paging) for the details.

{: .info }

> All sessions are automatically saved and can be resumed later. For more advanced session management, see the [Picker Integration](#picker-integration) section below.

---

## Key Bindings

{: .warning }

### Input Window Key Bindings

The following key bindings are available in the **Input** window:

| Mode     | Key Binding  | Description                             |
| -------- | ------------ | --------------------------------------- |
| `Normal` | `<Enter>`    | Send message                            |
| `Normal` | `q`          | Close chat window                       |
| `Normal` | `<Tab>`      | Switch between input and result windows |
| `Normal` | `Ctrl-C`     | Cancel current request                  |
| `Normal` | `Ctrl-N`     | Open new session                        |
| `Normal` | `Ctrl-D`     | Delete current session                  |
| `Normal` | `r`          | Retry last cancelled request            |
| `Normal` | `alt-h`      | Previous chat session                   |
| `Normal` | `alt-l`      | Next chat session                       |
| `Normal` | `<Leader>fr` | Run `:Picker chat`                      |
| `Normal` | `<Leader>fp` | Run `:Picker chat_provider`             |
| `Normal` | `<Leader>fm` | Run `:Picker chat_model`                |
| `Normal` | `<Leader>fx` | Run `:Picker chat_trash`                |
| `Normal` | `<M-t>`      | Rename current session title            |
| `Normal` | `<M-b>`      | Jump result window cursor to last line  |

### Result Window Key Bindings

The following key bindings are available in the **Result** window:

| Mode     | Key Binding  | Description                                                        |
| -------- | ------------ | ------------------------------------------------------------------ |
| `Normal` | `q`          | Close chat window                                                  |
| `Normal` | `dd`         | Delete message at cursor position                                  |
| `Normal` | `<Enter>`    | Load the previous page — only on the `↑` hint line at the top       |
| `Normal` | `<Tab>`      | Switch between input and result windows                            |
| `Normal` | `<Leader>fr` | Run `:Picker chat`                                                 |

### Result Window Paging

The result window renders the newest 50 messages of a session. When older
messages exist, the first line shows a faint hint:

```
↑ Earlier messages hidden · press <Enter> here to load up to 50 more
```

Move onto that line and press `<Enter>` to load the previous page; the hint
stays on line 1 and the cursor is parked on it, so you can keep pressing
`<Enter>` to walk further back. `<Enter>` on any other line does nothing.

The page size is configurable through `result.page_size`; `0` renders the whole
session and disables paging. See
[Result Window Paging](../configuration/#result-window-paging) for details.

### Markdown Rendering

The result window uses `markdown` filetype, enabling syntax highlighting and [RenderMarkdown](https://github.com/MeanderingProgrammer/render-markdown.nvim) integration for rich rendering of AI responses including headings, code blocks, tables, and lists.

### Session Title

Each session has a title displayed in the title bar of the **result** window. Press `<M-t>` in the input window to rename the current session title.

The input window title instead shows the session context, one pill per field, joined by the floating window's own top border: `<provider>`, `<model>`, `<reasoning effort>`, `<cwd>`, `<integration> · <integration>...` and — for providers that publish one — the account meters, either the subscription windows `<5h> · <7d> · <1m>` or the account balance `¥110.00`.

Pills that hold several values join them with a middle dot (`·`), never with a pipe: ` | ` is the separator between pills, so a pipe inside one pill would blur the boundary when the title is read as plain text.

Provider, model and reasoning effort are deliberately **separate badges** rather than one `provider | model` pill: they are three independent switches, so a model change repaints only its own pill and the reasoning level gets a badge of its own instead of being squeezed out.

The provider pill reads the provider's `display_name` when its module declares one, and the module name otherwise. Every built-in provider declares one — `openai` reads as `OpenAI`, `opencode_go` as `OpenCode Go`, `aliyuncs_coding_plan_anthropic` as `Bailian Coding Plan (Anthropic)` — so the pill never shows a module name you did not write yourself. The display name is decoration only: a session still stores the module name, `api_key` is keyed by it, and the quota snapshot is fetched under it — so a provider can be renamed in the UI without touching what you configured or type.

Blank pills are skipped, so a session without a reasoning effort, without a cwd or without integrations shows fewer pills. The session title is intentionally omitted there because both windows are stacked vertically, so repeating it would only waste horizontal space.

### Quota Meters

A provider can publish its account state over HTTP, and whatever it publishes is shown as the **last** pill of the input window title. Two kinds of meter exist, and a provider may declare one, the other, or both:

- **Usage windows** — the share of a rolling allowance already spent. Three providers declare one today: **OpenCode Go**, **MiniMax M Plan** and **BigModel Coding Plan**.

  ```
  ╭ OpenCode Go ╮──╭ glm-5.3 ╮──╭ ~/project ╮──╭ 5h 30% · 7d 50% · 1m 62% ╮
  ```

  `5h` is the rolling five-hour window, `7d` the weekly one and `1m` the
  monthly ceiling the two short slices sit inside, each reported as the share
  of that window's own allowance already used. Which windows a provider sends
  varies: OpenCode Go publishes all three, MiniMax M Plan and BigModel Coding
  Plan the two short ones, and a window missing from the answer simply drops
  out of the pill.

- **Account balance** — what is left to spend, which is what a pay-as-you-go key has instead of a window. **DeepSeek** declares one (`GET https://api.deepseek.com/user/balance`).

  ```
  ╭ DeepSeek ╮──╭ deepseek-v4-pro ╮──╭ ~/project ╮──╭ ¥110.00 ╮
  ```

  The amount is printed exactly as the endpoint wrote it — `"110.00"` keeps its trailing zeros — with the currency glyph (`¥`, `$`, `€`, `£`) or the ISO code (`HKD 55.00`) for a currency without one. An account whose calls are refused (`is_available: false`, DeepSeek's 402 state) still shows its amount; the flag travels as its own field so a client can colour it instead of parsing text.

- **Each provider is read in its own shape.** OpenCode Go answers one meter
  per limit (`GET https://opencode.ai/inference/go/v1/usage`, a numeric
  `percent` per meter); MiniMax M Plan answers one entry per quota pool
  (`GET https://api.minimax.cn/backend/account/token_plan/remains_percent`,
  where the percent arrives as the string `"8%"`); BigModel Coding Plan
  answers one entry per allowance pool
  (`GET https://open.bigmodel.cn/api/monitor/usage/quota/limit`), where the
  windows are told apart by `type` + `unit` + `number` rather than by key
  name. Because the shapes are unrelated, each provider carries its own
  reader instead of sharing one field layout.
- **The declaration lives in the provider module.** A provider declaring usage
  windows exports an `M.usage` table carrying its `url` plus either `meters`
  (one entry per meter found under `payload.usage[<key>].percent`) or a
  `parse(payload)` returning `{ label, percent }` entries; a provider
  declaring a balance exports an `M.balance` table carrying its `url` and a
  `parse(payload)` returning `{ available, currency, total, granted,
  topped_up }`. `chat.quota` keeps only the snapshot rhythm — TTL, one
  request at a time, repaint on arrival — and discovers providers by those
  fields, so adding a provider touches no shared file and no provider list has
  to be kept in sync. Declaring both is legitimate and gets two independent
  caches; the windows win the pill then, because they are what actually stops
  a request while the balance is only what is left to pay with. A module
  without either field contributes no pill, and a `parse` that raises yields
  no pill instead of an error in the title builder. `Authorization: Bearer
  <key>` is the default header; a provider whose endpoint wants something else
  declares `headers(api_key)`, as `bigmodel_coding_plan` does because its
  monitor route answers a `Bearer` prefix with `401`.
- **MiniMax reports two windows per pool.** The `general` pool is the text
  pool this plugin spends, so it wins over the video pool that appears in the
  same `model_remains` list. A window whose status is `3` (not applicable — a
  Scale plan has no 5-hour window) is dropped from the pill rather than shown
  as `0%`, and a non-zero `base_resp.status_code` (an invalid key, or one
  without permission) counts as a failed fetch so the last known numbers stay.
- **BigModel reports one entry per allowance pool.** The two prompt pools are
  a `TOKENS_LIMIT` with `unit` 3 / `number` 5 (five-hour) and `unit` 6 /
  `number` 1 (weekly), matched on those fields rather than on their position
  in `limits`, so an account that is not sent a weekly pool gets a one-window
  pill instead of a borrowed number. The `TIME_LIMIT` entry in the same list
  is the monthly MCP / tool allowance — not a token window — and stays out.
  This route takes the raw api key in `Authorization`, and a `success: false`
  body (how "not a coding plan" answers, on HTTP 200) counts as a failed
  fetch so the previous numbers stay.
- **Three windows on OpenCode Go.** The 5-hour window is 20% and the weekly
  one 50% of a single monthly allowance, so the ceiling is what a long stretch
  of work eventually hits and is shown next to the two slices (`1m`). The
  endpoint names the windows after their length under `usage`, so a limit
  missing from the answer drops out of the pill instead of being filled in
  from a neighbour. MiniMax publishes no monthly window at all, and the
  BigModel `TIME_LIMIT` entry is an MCP / tool allowance rather than a token
  window, so both providers report the two short slices only.
- **A pay-as-you-go key has no window to report.** The `minimax` provider
  bills the account balance, so only `minimax_m_plan` has a meter; the same
  endpoint answers `1016` / `1003` for a pay-as-you-go key and no pill
  appears. The same split applies on BigModel: only `bigmodel_coding_plan`
  declares a meter, and a standard `bigmodel` key has no coding plan for the
  monitor route to report. Neither key class declares a balance, so both stay
  without a pill; DeepSeek is the one that does.
- **The numbers are a snapshot.** They are fetched in the background when the
  title is painted, and again after every finished request (a reply has just
  spent quota, so its meters are stale by definition). A snapshot is reused
  for a minute, so a provider / model / cwd switch does not spawn a new
  request each time.
- **Fetching never blocks the editor.** The request runs asynchronously; the
  pill is simply absent until the first answer arrives, and a provider
  declaring neither kind of meter contributes no pill at all rather than an
  empty badge.
- **One failed fetch does not hide the numbers.** The last known value stays
  on screen, and the next attempt is a minute away.
- **The key is only read, never spent.** The first configured api key is used
  without advancing the rotation cursor, so displaying the account state
  cannot change which key the next real request picks.

Providers declaring neither a `usage` nor a `balance` endpoint are unaffected:
no request is made, and the title ends at the integration pill.

---

## Picker Integration

chat.nvim provides built-in picker sources for seamless integration with [picker.nvim](https://github.com/wsdjeg/picker.nvim). These sources allow you to quickly access and manage your chat sessions, providers, and models.

{: .info }

> The `chat` picker source displays all your active sessions, allowing quick switching between parallel conversations with different models.

### Available Sources

#### 1. `chat` - Session History

Search through your chat history sessions:

- Displays the **project name** (cwd tail) and the **first message** of each session
- Quickly resume previous conversations
- Quickly locate sessions by project
- Supports filtering and session management

**Keyboard Shortcuts:**

- `<CR>` (Enter): Open selected session
- `<C-d>`: Delete selected session (moved to the trash)
- `<C-t>`: Open the session cache JSON in a new tab
- `<C-o>`: Open HTML preview in browser

{: .info }

> The preview pane shows only the newest page of the conversation — the same
> `result.page_size` messages the result window renders — and a first line
> reports how many earlier messages were skipped. The preview buffer is rebuilt
> on every cursor move, so formatting the whole history there would repeat work
> for a pane that has no paging keys. Open the session to read the rest.

#### 2. `chat_provider` - Provider Switcher

Switch between different AI providers:

- Dynamically change between supported providers (DeepSeek, OpenAI, etc.)
- Real-time switching without restarting Neovim

#### 3. `chat_model` - Model Selector

Select available models for the current provider:

- Lists all compatible models for your selected provider
- Intelligent filtering based on provider capabilities

#### 4. `chat_trash` - Restore or Purge Deleted Sessions

Every entry here is already deleted, so the actions are the last two stops: put
the session back, or remove the file for good.

- Displays the **deletion time** and the **session title** (or the first
  message when the session has no title)
- Previews the full conversation before you decide
- Open with `<Leader>fx` in the input window, or run `:Picker chat_trash`

**Keyboard Shortcuts:**

- `<CR>` (Enter): Restore selected session and open it
- `<C-r>`: Restore selected session and open it
- `<C-d>`: Permanently delete selected session (asks for confirmation)
- `<C-t>`: Open the trash JSON file in a new tab

Purging keeps the picker open and refreshes the list, so a cleanup pass can
remove several files without reopening it. Restoring closes the picker: the
session is being opened instead.

See [Session Trash](#session-trash) for what the trash does and does not
protect.

#### 5. `chat_container` - Chats and Poll Health

One row per platform chat (a *container*: a Lark group or p2p chat, a Discord
channel or DM, a Telegram group or private chat):

```
[lark] [group] oc_xxxxxxxx · main
[lark] [p2p]   ou_xxxxxxxx
[telegram] [group] team
[lark] [group] oc_deadbeef  FAILED · bot is not in the chat
[discord] [group] #general  failing ×3 · retry in 24s
```

- Shows the platform, the chat type, and the chat id (or its title / peer when
  the platform knows one)
- Marks the **main** chat, which `:Chat bridge <platform>` addresses and which
  cannot be dropped
- Shows poll health per chat: healthy rows carry no marker, `FAILED` marks a
  permanent error, `failing ×N` counts a transient one

**Keyboard Shortcuts:**

- `<CR>` (Enter): Open the session bound to that chat
- `<C-d>`: Drop the container — stop polling it and forget its cursor

Dropping keeps the picker open and refreshes the list, so several dead chats can
be cleaned up in one pass. The bound session is **not** deleted: it is your
history, and only `<C-d>` in the `chat` source (or `:Chat delete`) removes it.
The main chat is refused — change `integrations.<platform>.chat_id` instead.

Only platforms that publish a container list appear here, and only platforms
that implement removal accept `<C-d>`; the rest answer with a notice instead.
See [Lark poll health](../integrations/lark.md#poll-health-and-dropping-a-dead-chat)
for what makes a failure permanent.

---

## Skills (Slash Commands)

chat.nvim includes a built-in skill system that lets you type `/name [args]` in the prompt window to invoke commands without sending a message to the LLM. This is useful for quick actions like switching models, clearing sessions, or changing the working directory.

### Built-in Skills

| Skill             | Description                                          |
| ----------------- | ---------------------------------------------------- |
| `/clear`          | Clear all messages in current session                |
| `/new`            | Create a new session                                 |
| `/delete`         | Delete current session (moved to the trash, see [Session Trash](#session-trash)) |
| `/trash`          | List deleted sessions that can still be restored     |
| `/restore [id]`   | Restore a deleted session (shows selection UI if no id given) |
| `/model [name]`   | Switch model (shows selection UI if no name given)   |
| `/provider [name]`| Switch provider (shows selection UI if no name given); an unknown name is rejected |
| `/reasoning [level]` | Set reasoning effort (`low`, `medium`, `high`, or `off`); shown as its own pill in the input window title |
| `/cwd <path>`     | Change working directory                             |
| `/pin`            | Toggle pin status of current session                 |
| `/title [text]`   | Set session title (shows input UI if no text given)  |
| `/session-allow [session-id]` | Allow another session to read this one and send messages into it; the grant is confirmed by a notice line, and with no argument (or `status`) the current whitelist is appended as a notice listing, one `- title (id)` entry per line |
| `/image <path> [caption]` | Send a local image to the model (see [Images](#images)) |
| `/retry`          | Retry last request                                   |
| `/restart`        | Restart Neovim via `:restart` (Neovim 0.12+); refused only while a request is in flight |
| `/toggle-force-push` | Toggle force push protection for current session |
| `/nvim-messages`  | Capture `:messages` output and ask the LLM to fix errors |
| `/setup-nvim-plugin-test` | Scaffold a Neovim plugin test system for the current project |
| `/help`           | Show all available skills                            |

{: .info }
> `/toggle-force-push`, `/nvim-messages` and `/setup-nvim-plugin-test` are bundled runtime skills that ship with chat.nvim itself (see [Runtime Skills](#runtime-skills-file-based-auto-load)).

### Usage

Type the skill name directly in the prompt window:

```
/model gpt-4o
/provider openai
/cwd /tmp
/clear
/help
```

When no arguments are provided for `/model` and `/provider`, a selection UI (`vim.ui.select`) is shown. Similarly, `/title` without arguments uses `vim.ui.input` for interactive input.

`/provider <name>` switches the session and then tries to adopt the new provider's first available model. Some providers resolve their model list asynchronously (the first call only starts a background fetch), so the model may not be known yet: the receipt then names the model that is still in use, and `/model` lets you pick one explicitly. An unknown provider name is rejected instead of being written into the session.

`/reasoning <level>` stores the reasoning effort in the session and shows it as its own pill in the input window title. Only the portable levels (`low`, `medium`, `high`) are accepted; `off`, `none` or `default` clear it and remove the pill. The value is stored verbatim and each provider translates — or ignores — it when building the request body, so the pill describes intent, not a guarantee that the provider honours it. New sessions start at the config default, which is `high`.

Sessions saved before this field existed have no reasoning effort stored. Loading such a session fills it in from the current config default (and rewrites the cache file once), so every loaded session reports a level. A session that explicitly cleared the level keeps `''` — only a genuinely absent field is backfilled.

### Images

Attach a local picture to a turn with `/image`:

```
/image screenshots/err.png What does this error mean?
/image "my shot.png"          # quoted path, no caption
/image status                 # show the current limits
```

The caption becomes the user message text; it may be empty when the picture is the whole message. The reference is resolved against the session's `cwd` and must pass the same `allowed_path` gate as `read_file` — remote URLs are rejected (download the file first with `@fetch_web`). The extension picks the media type (no byte sniffing); anything outside `image.media_types` is refused.

The session history stores only the reference (`{ path, media_type }`), never base64 bytes: the file is read and encoded when a request body is built. That keeps the cache file and the provider prefix fingerprint small, at the cost of re-reading the file for every request that still carries the message. Rendering shows a `[image: path]` line.

A message may carry several images (`image.max_per_message`, default 4) and a single file may not exceed `image.max_bytes` (default 5 MB). Attaching checks the reference strictly, so an unreadable, oversized or disallowed file is refused with a readable error instead of being recorded.

History is re-checked on every request, but it never fails the turn: a reference whose file has since been deleted (or resized, moved or re-typed out of `image.media_types`) becomes an `[image unavailable: ...]` line in the message text, so the session keeps working instead of repeating the same error on every turn. The reference stays in the history. See [Image Input Configuration](../configuration/#image-input-configuration) for the options.

The same works over the API: `POST /` takes an `images` array (see [`POST /`](../api/http/#post-)), and [`GET /messages`](../api/http/#get-messages) returns the references.

### Completion

The prompt buffer sets `'completefunc'`, so insert-mode `CTRL-X CTRL-U` completes skill names, with each skill's description shown in the popup menu:

```
/cle        " suggests /clear, /cleanup
```

Skills can also complete their own arguments by defining the optional `complete(args)` field of the `ChatSkill` table. When a skill has it, `CTRL-X CTRL-U` after `/name ` suggests the values it returns, filtered by the typed prefix:

```
/model gp   " suggests gpt-4o, gpt-4o-mini
```

Completion only happens at a token that starts with `/` or in the arguments of a skill that provides `complete`; anywhere else `CTRL-X CTRL-U` cancels and leaves the buffer untouched.

### Custom Skills

You can register your own skills via configuration or Lua API:

#### Via Configuration

```lua
require('chat').setup({
  skills = {
    {
      name = 'greet',
      description = 'Say hello',
      handler = function(args, ctx)
        return 'Hello, ' .. (args or 'world') .. '!'
      end,
    },
  },
})
```

#### Via Lua API

```lua
require('chat').register_skill({
  name = 'greet',
  description = 'Say hello',
  handler = function(args, ctx)
    return 'Hello, ' .. (args or 'world') .. '!'
  end,
})

-- Unregister a skill
require('chat').unregister_skill('greet')
```

#### Runtime Skills (File-based Auto-load)

The easiest way to add custom skills: create a `.lua` file in the `lua/chat/skills/` directory. chat.nvim automatically discovers and loads these files on startup.

**How it works:**

1. Place a `.lua` file under `lua/chat/skills/` (in your Neovim runtimepath)
2. The file name (without `.lua`) becomes the module name, but the skill name is determined by the `name` field in the returned table
3. The file must `return` a table matching the `ChatSkill` structure
4. On `init()`, chat.nvim scans `lua/chat/skills/*.lua` and registers each one

**File structure:**

```
lua/chat/skills/
├── my-skill.lua           # /my-skill
├── setup-nvim-plugin-test.lua  # /setup-nvim-plugin-test
└── README.md              # Skipped (not a .lua file)
```

**Minimal example** — `lua/chat/skills/greet.lua`:

```lua
-- lua/chat/skills/greet.lua
-- /greet [name] - Say hello

return {
  name = 'greet',
  description = 'Say hello',
  handler = function(args, ctx)
    return 'Hello, ' .. (args or 'world') .. '!'
  end,
}
```

After creating the file, restart Neovim (or run `:Chat` which triggers init). Type `/greet Nova` in the prompt window to use it.

**Advanced example** — inject a user message and trigger LLM request:

```lua
-- lua/chat/skills/setup-nvim-plugin-test.lua
-- /setup-nvim-plugin-test - Scaffold a Neovim plugin test system

return {
  name = 'setup-nvim-plugin-test',
  description = 'Set up Neovim plugin test system',
  handler = function(_, _)
    local lines = {
      '请为当前项目搭建 Neovim 插件测试系统。',
      '',
      '参考 wsdjeg/chat.nvim 的测试基础设施：',
      '1. fetch AGENTS.md from GitHub raw URL',
      '2. Read current project structure',
      '3. Generate test files following the spec',
    }

    -- Return a ChatSkillResult table instead of a plain string
    return {
      content = table.concat(lines, '\n'),
      role = 'user',       -- Inject as a user message
      request = true,       -- Trigger LLM request after injecting
    }
  end,
}
```

**Rules:**

- The file **must** return a table with `name` (string) and `handler` (function) fields
- `description` is optional but recommended (shown in `/help`)
- If a file fails to load, an error is logged and other skills continue loading
- Files named `README.*` are skipped (documentation only)
- Runtime skills are loaded **after** built-in skills, so built-in names take precedence

### Skill Handler API

Each skill handler receives two arguments:

| Parameter | Type   | Description                                    |
| --------- | ------ | ---------------------------------------------- |
| `args`    | string | Arguments passed after the skill name (trimmed)|
| `ctx`     | table  | Context containing `ctx.session` (session ID)  |

The handler can return:

| Return type        | Description                                              |
| ------------------ | -------------------------------------------------------- |
| **string**         | Output text displayed to the user                        |
| **nil**            | No output (silent execution)                             |
| **ChatSkillResult**| A table to inject a message and optionally trigger LLM   |

{: .warning }
> **Receipts never enter the message list.** A state-type skill (`/model`,
> `/cwd`, `/pin`, `/title`, `/retry`, `/restart`, `/toggle-force-push`) reports
> through `require('chat.skills').notify(ctx, text)`, which **always returns
> nil**:
>
> - **local prompt** → a transient popup (`log.notify`), and only when the
>   session is the one the chat window is showing. A popup about a background
>   session would describe state you cannot see.
> - **remote (HTTP / IM / scheduler)** → silence. A desktop popup is invisible
>   to a remote caller, and appending an assistant message would pollute the
>   LLM history, be forwarded to bridged IM platforms and could never be
>   removed again. The outcome comes from the HTTP status of the typed
>   endpoint instead (`PUT /session/:id/title` → 204 on success, 4xx on
>   failure).
>
> - **Content-type** (`/help`, error texts, injected prompts) → `return` the
>   string or `ChatSkillResult`; this *is* appended and forwarded.
> - **State-type** → `return skills.notify(ctx, ...)`, which appends nothing
>   for every origin.
> - **Notice-type** (`/session-allow`: the whitelist listing and the grant
>   confirmation) →
>   `require('chat.sessions.notices').append(ctx.session, text)`. The answer
>   itself is the information the user asked for, so it becomes a `notice`
>   record: stored in the history, rendered in the result window, returned by
>   `GET /messages` and `@get_history` (`kind = "notice"`), and never sent to
>   the model because it carries no `role`. A popup receipt would be gone as
>   soon as it scrolled away.

Both remote branches that need a Neovim UI (`vim.ui.select`, `vim.ui.input`)
are silent rather than replying with a usage string: the caller cannot answer
a desktop prompt, and a usage string would end up in the message list.

`/restart` is the one exception to the origin checks. Whether it was typed in
the prompt window or sent from Feishu, Nova or a scheduled task, it always
schedules `:restart`; the only guard is an in-flight request, since a restart
mid-stream would silently discard the answer. The receipt is still popup-only,
so a remote caller never gets text appended to the session.

**ChatSkillResult fields:**

| Field      | Type      | Description                                              |
| ---------- | --------- | -------------------------------------------------------- |
| `content`  | string    | Message content to append to the session                 |
| `role`     | string?   | Message role: `"user"` or `"assistant"` (default: `"assistant"`) |
| `request`  | boolean?  | If `true`, trigger LLM request after appending (default: `false`) |

{: .info }
> Skills are intercepted before being sent to the LLM. If the input doesn't start with `/`, it's treated as a normal message. Unknown `/name` commands will show a warning.

---

## Session Management

### Automatic Saving

All sessions are automatically saved to:

```
stdpath('data')/chat.nvim/sessions/
```

### Session Trash

Deleting a session is a **soft delete** by default (`sessions.trash` defaults
to `true`): the cache file moves to `sessions-trash/` next to the active
directory instead of being removed.

```
stdpath('data')/chat.nvim/
├── sessions/          # active sessions
└── sessions-trash/    # deleted sessions, restorable
```

Every delete path goes through the same code — `/delete`, `:Chat delete`, the
picker's `<C-d>` and `DELETE /session/{id}` — so all of them are reversible.

| Task | How |
| --- | --- |
| List deleted sessions | `/trash` (latest 10, with deletion time and title) |
| Restore a session | `/restore <id>`, or `/restore` with no argument for a selection UI |
| Browse and preview | `<leader>fx` → `Picker chat_trash`; `<CR>` or `<C-r>` restores |
| Purge for good | `Picker chat_trash` → `<C-d>` (asks for confirmation) |
| Inspect the raw JSON | `Picker chat_trash` → `<C-t>` |
| From a script or remote client | HTTP: `GET /trash`, `POST /trash/{target}/restore`, `DELETE /trash/{target}` — see [HTTP API](../api/http/#get-trash) |

The restored session keeps its original id, and the request history, usage
counters and `cwd` come back with it. `sessions.delete()` still cleans up the
session's memories, scheduled tasks and bridged integrations — the trash
protects the conversation file only, not those other subsystems.

Nothing in the trash is ever purged automatically. Set `sessions.trash = false`
in your config to restore the old hard-delete behaviour; see
[Session Trash](../configuration/#session-trash) for the full option.

### Session Files

Each session is stored as a JSON file with the following structure:

```json
{
  "id": "2024-01-15-10-30-00",
  "provider": "deepseek",
  "model": "deepseek-v4-flash",
  "cwd": "/path/to/project",
  "prompt": "You are a helpful assistant...",
  "title": "",
  "pin": false,
  "messages": [
    {
      "role": "user",
      "content": "Hello!",
      "created": 1705300200
    },
    {
      "role": "assistant",
      "content": "Hi! How can I help you?",
      "created": 1705300205,
      "usage": {
        "total_tokens": 30,
        "prompt_tokens": 10,
        "completion_tokens": 20
      }
    }
  ],
  "usage": {
    "total_tokens": 30,
    "prompt_tokens": 10,
    "completion_tokens": 20,
    "cached_tokens": 0
  }
}
```

**Field Reference:**

| Field                     | Type    | Description                                          |
| ------------------------- | ------- | ---------------------------------------------------- |
| `id`                      | string  | Session ID (timestamp format: `YYYY-MM-DD-HH-MM-SS`) |
| `provider`                | string  | AI provider name                                     |
| `model`                   | string  | Model name                                           |
| `cwd`                     | string  | Session working directory                            |
| `prompt`                  | string  | System prompt for this session                       |
| `title`                   | string  | Session title (shown in window title bar)            |
| `pin`                     | boolean | Whether the session is pinned                        |
| `allowed_sessions`        | array   | Session IDs allowed to access this session (empty by default; granted with `/session-allow <id>`) |
| `messages`                | array   | Array of message objects                             |
| `messages[].role`         | string  | Message role (`user`, `assistant`, `tool`)           |
| `messages[].content`      | string  | Message content                                      |
| `messages[].created`      | integer | Unix timestamp (seconds)                             |
| `messages[].usage`        | object  | Raw provider usage payload (assistant messages only, optional); cache hits may appear under provider-specific fields (e.g., `prompt_tokens_details.cached_tokens` / `prompt_cache_hit_tokens` / `cache_read_input_tokens`) |
| `usage`                   | object  | Cumulative token usage for the session (`total_tokens`, `prompt_tokens`, `completion_tokens`, `cached_tokens`) |
| `last_user_message_time`  | integer | Unix timestamp of last user message (optional)       |

### Session Access

A session can be reached by other sessions only when its own
`allowed_sessions` whitelist lists the caller. The whitelist is **empty by
default**, so a fresh session is invisible to — and unreachable by — every
other session until it opts in.

| Task | How |
| --- | --- |
| Grant access to another session | `/session-allow <session-id>` inside the session being accessed |
| Show the current whitelist | `/session-allow` with no argument (or `/session-allow status`) |
| List the sessions that allow this one | `@get_accessible_sessions` |
| Send a message into one of them | `@send_message_to_session session_id="..." content="..."` |
| Read the reply from one of them | `@get_session_reply session_id="..." [wait_seconds=...]` |

The whitelist belongs to the session being accessed: `/session-allow <id>`
edits the current session's list, never the other session's, and a caller
cannot grant itself access. Self-access is refused, and the current session
never appears in the accessible list.

`/session-allow` with no argument (or `status`) appends the listing to the
session as a **notice** record — a UI-only message with no `role`, one entry
per line:

```text
Allowed sessions:
- Fix the API refactor (2026-07-17-07-49-19)
- 聊天会话 (2026-07-18-09-12-30)
```

The session title leads each line and the id follows in parentheses (bare id
for an untitled session), because a bare id is a timestamp that says nothing
about which session it is. The listing stays readable in the result window and
through `GET /messages` / `@get_history` (`kind = "notice"`), while
`get_request_messages` skips it, so the model never sees the whitelist and the
turn is not billed for it.

Granting an id answers the same way — a notice record reading
`Session allowed: Fix the API refactor (2026-07-17-07-49-19)` (or
`Session already allowed: ...` when the id was listed already) — so the
confirmation sits next to the listing it changed instead of vanishing with a
popup. Refusals (self-access, unknown session) remain transient receipts.

`@send_message_to_session` checks the **target** session's whitelist before
queueing the message, so a session that has not opted in refuses the message.
Queued messages travel through `chat.queue`, so a busy target defers them
until its running request finishes, and a message starting with `/` is
dispatched as a slash skill in the target session. Its JSON result carries the
target's `message_count` at queue time; pass that as `after_index` to
`@get_session_reply` to read the answer to that message.

`@get_session_reply` reads the target's final assistant reply (the last
`assistant` message with non-empty content, skipping bookkeeping, user and
tool lines). With `wait_seconds` it runs as an asynchronous tool and returns
as soon as the target is idle — no streaming request, no pending async tool,
no armed retry, empty queue — or the timeout expires; `/stop` cancels the
wait.

### Session Commands

| Command             | Description                       |
| ------------------- | --------------------------------- |
| `:Chat save <path>` | Save session to custom location   |
| `:Chat load <path>` | Load session from file or URL     |
| `:Chat share`       | Upload session to paste.rs        |
| `:Chat preview`     | Open HTML preview in browser      |
| `:Chat delete`      | Delete current session            |
| `:Chat clear`       | Clear messages in current session |

---

## Window Management

### Floating Window

chat.nvim uses a floating window interface with:

- **Dual-window layout**: Separate input and result windows
- **Configurable dimensions**: Adjust width and height via configuration
- **Border styles**: Support for all Neovim border styles
- **Auto-scroll**: Intelligent scrolling behavior

### Window Dimensions

Configure window size in your setup:

```lua
require('chat').setup({
  width = 0.8,   -- 80% of screen width
  height = 0.8,  -- 80% of screen height
  border = 'rounded',
})
```

### Border Options

Supports all Neovim border styles:

- `"none"` - No border
- `"single"` - Single line border
- `"double"` - Double line border
- `"rounded"` - Rounded corners (default)
- `"solid"` - Solid border
- `"shadow"` - Shadow effect

---

## Streaming Responses

### Real-time Streaming

chat.nvim supports streaming responses from AI providers:

- **Real-time display**: See responses as they're generated
- **Cancellation support**: Press `Ctrl-C` to cancel ongoing requests
- **Retry mechanism**: Press `r` to retry the last cancelled request
- **Auto-retry on network errors**: When LLM requests fail due to connection errors, timeouts, a free API rate limit (429 "requests too frequent") or a reasoning-only reply (a turn that streamed thinking but no content and no tool call — nothing reached the history, so the identical request is sent again), the system automatically retries up to 3 times (configurable via `retry` option). Error messages with retry status (e.g., `Auto-retry 1/3 (2 remaining).`, `Auto-retry 1/3 in 2s.` for a rate limit, or `Empty response: reasoning content only (no content, no tool call).` plus the hint) are appended to the session. When all retries are exhausted, the message includes `Press r to retry manually.` During retry delay, `Ctrl-C` can cancel the pending retry. Rate-limit retries double their wait per attempt (capped at 60 seconds) and are skipped when output already streamed — re-sending would duplicate it — or when the error is quota exhaustion / a server error (5xx), which do not clear on their own: those rotate to the next api key when several are configured, otherwise the error is shown. A truncated reply (`finish_reason == "length"`) keeps its auto-continuation path, and a tool-call round continues normally — neither counts as reasoning-only.
- **Failed requests are visible**: when a request cannot start at all — most commonly because the session's provider has no `api_key` — the reason is appended to the session as an error message (`No API key configured for provider '...'`). The chat window, `GET /messages` and the IM integrations all show it, and SSE subscribers receive a `done` frame carrying the same reason, so the session never stays `in_progress`. Fix the configuration, then press `r` to retry.

### Token Usage Tracking

Real-time token consumption is displayed after each completed response:

```
✅ Completed • Tokens: 225 (150↑/75↓)
```

When the provider reports prompt cache hits, a cache hit ratio is appended:

```
✅ Completed • Tokens: 225 (150↑/75↓) 💾 66%
```

Cache hits are read from provider-specific fields (`prompt_tokens_details.cached_tokens` for OpenAI-compatible APIs, `prompt_cache_hit_tokens` for DeepSeek, `cache_read_input_tokens` for Anthropic, `prompt_tokens_details.cached_tokens` for DashScope, and plain `cached_tokens` for generic payloads).

{: .info }

> Token counts are displayed in the result window after each response, helping you monitor API usage. `cached_tokens` in the session's cumulative `usage` object is the sum of cache hits across all responses.

---

## Tips and Tricks

### 1. Quick Session Switching

Use keyboard shortcuts for fast navigation:

- `alt-h` - Previous session
- `alt-l` - Next session
- `<Leader>fr` - Open session picker

### 2. Working with Multiple Projects

Use `:Chat cd` to change the working directory for each session:

```vim
:Chat cd ~/projects/project-a
" Work on project A...

:Chat new
:Chat cd ~/projects/project-b
" Work on project B...
```

### 3. Sharing Sessions

Share your conversations with others:

```vim
:Chat share
" URL copied to clipboard: https://paste.rs/xxxxx
```

### 4. Preview Sessions in Browser

Generate beautiful HTML previews:

```vim
:Chat preview
" Opens browser with formatted conversation
```

### 5. Session Backup

Save important sessions to files:

```vim
:Chat save ~/backups/important-session.json
```

---

Learn how to use chat.nvim's advanced features for enhanced productivity.

## Overview

chat.nvim provides powerful features beyond basic chatting:

- **Memory System**: Three-tier memory for context retention
- **MCP Protocol**: Extended tool capabilities via external servers
- **Tools**: 52 built-in tools for file operations, Git, web search, etc.
- **Skills**: Slash commands for quick actions without LLM round-trips

---

## Features
### Memory System

chat.nvim implements a sophisticated three-tier memory system:

- **Working Memory** ⚡ - Session-scoped, highest priority
- **Daily Memory** 📅 - Temporary, auto-expires after 7-30 days
- **Long-term Memory** 💾 - Permanent knowledge storage

Learn more: [Memory System](../memory/)

### MCP (Model Context Protocol)

Native MCP support for extended tool capabilities:

- Connect to MCP servers via stdio or HTTP
- Automatically discover MCP tools
- Seamlessly integrate with built-in tools

Learn more: [MCP](../mcp/)

### Built-in Tools

52 built-in tools for various operations:

- File: `read_file`, `write_file`, `find_files`, `search_text`
- Git: `git_add`, `git_commit`, `git_diff`, `git_log`, etc.
- Web: `fetch_web`, `web_search`
- Memory: `extract_memory`, `recall_memory`
- Planning: `plan`, `schedule_task`
- User: `user_profile`
- Discovery: `find_tool` (look up tools by keyword, lazy loading)
- Session: `get_history`, `get_accessible_sessions`, `send_message_to_session`, `get_session_reply`

Tools are lazy-loaded by default: only essential tools are sent with each request, all other tools are discovered via `find_tool` (see [Tools](../tools/)). Tool activation resets at the end of each turn (text-only response).

## Next Steps

- [Providers](../providers/) - Configure AI providers
- [Tools](../tools/) - Explore available tools
- [Memory System](../memory/) - Learn about the memory system
- [API Documentation](../api/http/) - HTTP API integration

