---
layout: default
title: Configuration
nav_order: 3
has_children: false
---

<!-- prettier-ignore-start -->
# Configuration
{: .no_toc }
## Table of contents
{: .no_toc }
<!-- prettier-ignore-end -->

<!-- prettier-ignore -->
- content
{:toc}

---

chat.nvim provides flexible configuration options through the `require('chat').setup()` function. All configurations have sensible defaults.

## Basic Options

| Option            | Type               | Default                                                         | Description                                                                |
| ----------------- | ------------------ | --------------------------------------------------------------- | -------------------------------------------------------------------------- |
| `width`           | number             | `0.8`                                                           | Chat window width (percentage of screen width, 0.0-1.0)                    |
| `height`          | number             | `0.8`                                                           | Chat window height (percentage of screen height, 0.0-1.0)                  |
| `auto_scroll`     | boolean            | `true`                                                          | Controls automatic scrolling behavior of the result window                 |
| `result.page_size`| number             | `50`                                                            | Messages rendered per page in the result window; `0` renders the whole session and disables paging. Older messages load one page at a time via `<Enter>` on the hint line (see [Result Window Paging](#result-window-paging)) |
| `preview.page_size`| number            | `20`                                                            | Messages in the first page of the HTML preview; older messages are fetched on demand when the reader asks for them. `0` renders the whole session in one document (see [HTML Preview Paging](#html-preview-paging)) |
| `border`          | string             | `'rounded'`                                                     | Window border style, supports all Neovim border options                    |
| `provider`        | string             | `'deepseek'`                                                    | Default AI provider                                                        |
| `model`           | string             | `'deepseek-v4-flash'`                                          | Default AI model                                                           |
| `reasoning_effort`| string             | `'high'`                                                        | Reasoning effort copied into new sessions (`''` = provider default). Stored verbatim and rendered as its own pill in the input window title; change it per session with `/reasoning`. Each provider decides what to do with it: `volcengine_coding_plan`, `volcengine`, `bigmodel_coding_plan`, `deepseek` and `minimax` forward it as `reasoning_effort`, `openai` forwards it only for reasoning models (`o`-series / `gpt-5`, where the field exists), others ignore it for now |
| `strftime`        | string             | `'%m-%d %H:%M:%S'`                                              | Time display format                                                        |
| `names`            | table              | `{bot = 'Bot', user = 'You'}`                                   | Display names for the AI and user, shown before the colon in the chat window and on role badges in the HTML preview |
| `icons`            | table              | see [Icons](#icons)                                             | Glyphs of the terminal UI (role badges, tool / status lines, cache pill). Must be single characters |
| `render_markdown` | boolean            | `true`                                                          | Enable RenderMarkdown plugin for result buffer (requires render-markdown.nvim) |
| `system_prompt`   | string or function | `''`                                                            | Default system prompt, can be a string or a function that returns a string |
| `storage_dir`     | string             | `stdpath('data') .. '/chat.nvim/'`                             | Base storage directory for all persistent data (sessions, plans, scheduler, etc.) |
| `highlights`      | table              | `{title = 'ChatNvimTitle', title_badge = 'ChatNvimTitleBadge', placeholder = 'ChatNvimPlaceholder', result_hint = 'ChatNvimResultHint'}` | Highlight groups for title text, decorative badges, the prompt placeholder (see [Prompt Placeholder](#prompt-placeholder)) and the paging hint line (see [Result Window Paging](#result-window-paging)) |
| `winhighlight`    | string             | `'NormalFloat:Normal,FloatBorder:WinSeparator'`                | Window highlight configuration for floating windows                         |
| `token_cooldown` | number             | `30`                                                           | Seconds an api key is skipped after a rate-limit (429) or server (5xx) error |
| `quota_cooldown` | number             | `3600`                                                         | Seconds an api key is skipped after a quota-exhaustion error (e.g. coding-plan limits) |
| `usage_stats`    | table              | `{ enable = true, hourly_days = 7, daily_days = 365 }`         | Per provider/model request & token accounting (see [Usage Statistics](#usage-statistics)) |

### Example

```lua
require('chat').setup({
  width = 0.8,
  height = 0.8,
  auto_scroll = true,
  border = 'rounded',
  provider = 'deepseek',
  model = 'deepseek-v4-flash',
  strftime = '%Y-%m-%d %H:%M',
  names = { bot = 'Nova', user = 'You' },
})
```

---

## Icons

Every glyph the terminal UI draws can be replaced through `icons`. Only the
floating windows are affected: the HTML preview and the text a tool returns keep
their own symbols.

| Key       | Default | Where it shows up                                        |
| --------- | ------- | -------------------------------------------------------- |
| `bot`     | `🤖`    | Prefix of assistant lines, e.g. `🤖 Bot:`                 |
| `user`    | `👤`    | Prefix of user lines, e.g. `👤 You:`                      |
| `tool`    | `🔧`    | Running tool call: `🔧 Executing tool: read_file`          |
| `success` | `✅`    | `✅ Tool execution complete: ...` and `✅ Completed`      |
| `error`   | `❌`    | Failed tool call and error lines                          |
| `notice`  | `🔁`    | UI-only notice lines (api key rotation, `/session-allow` listing and grant confirmation) |
| `cache`   | `💾`    | Prompt cache ratio (`💾 45%`) in the footer and title pill |

Each value must be a **single displayed character** (1–2 cells wide). A trailing
variation selector is not counted, so `❤️` is accepted as one character.
Non-strings, control characters and multi-character strings such as `'[B]'` are
rejected: the entry falls back to its default and the problem is written to the
runtime log, so a typo degrades one glyph instead of breaking the whole table.
Unknown keys are logged and ignored.

Setting a key to `''` disables that glyph. The icon and its padding disappear
together, so a disabled `cache` leaves
`✅ Completed • Tokens: 225 (150↑/75↓) 45%` and a disabled `user` leaves
`[08-01 12:00:00] You: hi` with no leading space.

```lua
require('chat').setup({
  icons = {
    bot = '>',   -- plain ASCII instead of emoji
    user = '$',
    tool = '~',
    success = '+',
    error = '!',
    notice = '*',
    cache = '', -- draw no cache glyph at all
  },
})
```

The indentation of continuation lines (multi-line tool errors, notices) is
computed with `nvim_strwidth()` from the prefix actually built, so it follows
whatever glyph you install instead of assuming a fixed width.

Icons also feed the highlight pattern of the message prefix (`matchadd` on
`^[time] <icon>`). An icon containing a regex metacharacter (`]`, `^`, `\`, `*`,
`.`, `~`, `$`, `[`) is escaped before being joined into the pattern — a
character class cannot be used for that, because it needs byte-wise members and
breaks on exactly those glyphs.

---

## Prompt Placeholder

When the input window is empty, chat.nvim renders a placeholder (`输入消息...`)
as virtual text. It lives in its own extmark namespace, so it never leaks into
`get_content()` and is invisible to the buffer lines.

Only two highlight groups are involved:

| Editor state                      | Highlight group                                  |
| --------------------------------- | ------------------------------------------------ |
| Insert mode                       | `Comment`                                        |
| Normal mode, `cursorline` enabled | `highlights.placeholder` (default `ChatNvimPlaceholder`) |
| Normal mode, `cursorline` unset   | `Comment`                                        |

Insert mode always uses `Comment` because `CursorLine` is not drawn there. In
Normal mode the placeholder switches to the configured group only when the
prompt window has `cursorline` enabled — that group derives its foreground from
`Comment` and its background from `CursorLine`, so the placeholder blends into
the cursor line instead of punching a hole into it.

```lua
require('chat').setup({
  highlights = {
    -- Customize the cursorline-aware placeholder group
    placeholder = 'MyPlaceholder',
  },
})

-- Fully override the colors (chat.nvim only sets them when the group is empty)
vim.api.nvim_set_hl(0, 'MyPlaceholder', { fg = '#7a7a7a', bg = '#2b2b2b' })
```

The group is (re)applied on `ColorScheme`, and the placeholder is re-rendered on
`TextChanged`, `TextChangedI`, `TextChangedP`, `ModeChanged`, `InsertEnter`,
`InsertLeave`, `BufEnter`, `WinEnter` and `OptionSet`.

---

## Result Window Paging

A long session used to be rendered in full on every redraw, so opening a
conversation with hundreds of messages formatted all of them at once. The result
window now renders **one page at a time**, newest first. Only the last
`result.page_size` messages are drawn; when older messages remain, the first
line of the buffer becomes a faint hint:

```
↑ Earlier messages hidden · press <Enter> here to load up to 50 more
```

Move the cursor onto that line and press `<Enter>` to load the previous page.
The hint stays at the top of the buffer and the cursor is parked on it, so
holding `<Enter>` keeps walking further back one page at a time. `<Enter>`
anywhere else in the buffer is a no-op — paging never scrolls content out from
under the reader. Once every message is rendered the hint disappears and line 1
is a real message again.

```lua
require('chat').setup({
  result = {
    -- Messages rendered per page (default: 50)
    page_size = 50,
    -- page_size = 0 renders the whole session and disables paging
  },
})
```

| Option             | Type   | Default | Description                                                          |
| ------------------ | ------ | ------- | -------------------------------------------------------------------- |
| `result.page_size` | number | `50`    | Messages rendered per page. `0` disables paging (whole session drawn) |

**Notes:**

- **Streaming appends are unaffected.** New messages are appended to the buffer
  as before; the loaded page count only decides how much *history* is drawn, so a
  long response never collapses the window back to a single page.
- **`dd` still deletes the right message.** The line-to-message mapping is keyed
  by absolute session index, not by position inside the rendered page, so
  deleting a message from a partially loaded window removes the message under
  the cursor rather than the *N*-th message of the session.
- **The hint line is chrome.** It is highlighted as
  `highlights.result_hint` (default `ChatNvimResultHint`, derived from `Comment`
  with italics), is not part of the conversation, and `dd` on it does nothing.
- **Picker previews share this setting.** The preview panes of the `chat`,
  `chat_integrations`, `chat_container` and `chat_trash` sources render only the
  newest `page_size` messages, with a first line reporting how many were skipped.
  The preview buffer is rebuilt on every cursor move and has no paging keys, so
  formatting the entire history there would repeat work for a pane the reader can
  not scroll further back through. Set `page_size = 0` to render everything in
  the preview as well.
- **Switching or reopening resets paging.** `:Chat next` / `:Chat prev` and a
  closed-then-reopened window start at the newest page again; "load more" belongs
  to the conversation it was used in, not to the window.

---

## HTML Preview Paging

`GET /session` used to format the whole history into one HTML document, so a
session with thousands of messages produced a page the browser could barely
open. The preview now starts with **one page** — the newest
`preview.page_size` messages — and offers a control at the top for the rest:

```
↑ 812 earlier messages hidden · load them
```

Pressing it asks the server for the page that precedes the one already on
screen (`GET /session?id=<id>&before=<index>`) and prepends the answer, so the
reader walks backwards through the conversation one page at a time without
reloading the document. Once the first message is on screen the control
disappears.

```lua
require('chat').setup({
  preview = {
    -- Messages in the first page (default: 20)
    page_size = 20,
    -- page_size = 0 renders the whole session in one document
  },
})
```

| Option              | Type   | Default | Description                                                          |
| ------------------- | ------ | ------- | -------------------------------------------------------------------- |
| `preview.page_size` | number | `20`    | Messages in the first page. `0` disables paging (whole session drawn) |

**Notes:**

- **A page is never split.** The `limit` is applied after the cursor, so the
  newest page and every older page contain whole messages with their headers,
  tool calls and usage footers.
- **The response says where to continue.** An older-page request answers with a
  bare HTML fragment (no `<html>`, no session header) and an `X-Preview-Before`
  header carrying the index the next request has to pass as `before`; a value of
  `1` (or less) means the beginning of the session has been reached.
- **A webpage is not required to page.** `?limit=0` (or `preview.page_size = 0`)
  returns the whole session, and `?limit=<n>` overrides the page size for a
  single request — useful for a client that wants to read a specific amount.
- **Tables and code blocks scroll inside the card.** Markdown tables are turned
  into `<table class="md-table">` inside a `.table-wrap` box with its own
  horizontal scroll, the same rule code blocks follow, so a wide table can never
  stretch the message card past the viewport.
- **Nothing to load means no control.** When the session fits in one page the
  button is not emitted at all.

---

## Storage Paths

All persistent data (sessions, plans, scheduler, memory, user profiles) is stored under `storage_dir`. Sub-module storage paths are automatically derived from `storage_dir` unless explicitly overridden:

| Module         | Config Key           | Derived Path                           | Description                        |
| -------------- | -------------------- | -------------------------------------- | ---------------------------------- |
| Sessions       | —                    | `storage_dir .. 'sessions/'`           | Chat session JSON files            |
| Session Trash  | `sessions.trash`     | `storage_dir .. 'sessions-trash/'`     | Soft-deleted session JSON files    |
| Plans          | —                    | `storage_dir .. 'plans.json'`          | Task plan JSON file                |
| Scheduler      | —                    | `storage_dir .. 'scheduled_tasks.json'` | Scheduled task JSON file           |
| Memory         | `memory.storage_dir` | `storage_dir .. 'memory/'`             | Three-tier memory database         |
| User Profiles  | `user.storage_dir`   | `storage_dir .. 'users/'`              | User profile markdown files        |

The session trash is a sibling of `sessions/`, never inside it: the loader globs
`sessions/*.json`, so a nested directory would be re-read as an active session.
Nothing else in the tree is affected — see
[Session Trash](#session-trash) for what is and is not protected.

To override a specific module's storage path, set its `storage_dir` to a custom value:

```lua
require('chat').setup({
  -- Change the base directory for everything
  storage_dir = '/my/custom/path/',

  -- Or override individual modules
  memory = {
    storage_dir = '/separate/memory/path/',
  },
})
```

{: .info }

> If `memory.storage_dir` or `user.storage_dir` is `nil` (the default), they are automatically derived from `storage_dir`. You only need to set them if you want to use a different location for that specific module.

---

## Session Trash

Deleting a session (`/delete`, `:Chat delete`, the picker, or
`DELETE /session/{id}`) is a **soft delete** by default: the cache file is
moved from `sessions/` into `sessions-trash/` instead of being unlinked, so an
accidental delete can be undone.

| Option            | Type    | Default | Description                                                     |
| ----------------- | ------- | ------- | --------------------------------------------------------------- |
| `sessions.trash`  | boolean | `true`  | Move deleted sessions into the trash instead of deleting them   |

```lua
require('chat').setup({
  sessions = {
    -- Set false to restore the old hard-delete behaviour.
    trash = false,
  },
})
```

The trashed payload is the full session JSON plus a `deleted_at` timestamp, so
the listing can be sorted by deletion time and previewed before restoring.

**Restoring:**

| Way | How |
| --- | --- |
| Skill | `/trash` lists deleted sessions, `/restore <id>` restores one and opens it |
| Picker | `<leader>fx` → `Picker chat_trash`; `<CR>` / `<C-r>` restores, `<C-d>` purges for good, `<C-t>` opens the raw JSON |
| HTTP | `GET /trash` lists them, `POST /trash/{target}/restore` restores, `DELETE /trash/{target}` purges — see [HTTP API](./api/http/#get-trash) |
| Manual | Move the file from `sessions-trash/` back into `sessions/` and remove the `deleted_at` field |

`/restore` keeps the original session id, so it refuses (instead of
overwriting) when a live session with that id exists again. A session that is
deleted twice leaves a `~N` suffixed snapshot in the trash
(`2026-02-14-10-30-00~1.json`); both snapshots restore under the same id.

{: .info }

> The trash only protects the **conversation itself** (the `sessions/*.json`
> file). Deleting a session still cleans up its memories, scheduled tasks and
> bridged integrations — those belong to other subsystems and are not
> restorable. Nothing in the trash is ever purged automatically; use
> `Picker chat_trash` with `<C-d>` to remove files for good.

---

## Tool Loading Configuration

Control which tools are sent with each request:

| Option            | Type     | Default                                                                     | Description                                                |
| ----------------- | -------- | --------------------------------------------------------------------------- | ---------------------------------------------------------- |
| `tools.lazy`      | boolean  | `true`                                                                      | Send only essential + activated tools instead of all tools |
| `tools.essential` | string[] | `{ 'read_file', 'list_directory', 'search_text', 'find_files', 'get_time' }` | Tools always included in requests when lazy mode is on   |
| `tools.get_history.default_max_bytes` | number | `32768` | Byte budget for `get_history` when the caller omits `max_bytes` |
| `tools.get_history.max_bytes_limit`   | number | `204800` | Ceiling for an explicit `max_bytes` in `get_history`           |

### Example

```lua
require('chat').setup({
  tools = {
    lazy = true, -- set false to send all tools with every request
    essential = { 'read_file', 'list_directory', 'search_text', 'find_files', 'get_time' },
    get_history = {
      -- The get_history tool result is capped by BYTES rather than by
      -- message count: one tool result in the history (read_file,
      -- fetch_web, git_diff) can be hundreds of KB. Raise the ceiling on
      -- a large-context model so a whole tool result fits in one call.
      default_max_bytes = 32768,
      max_bytes_limit = 204800,
    },
  },
})
```

### Notes

{: .info }
> - With lazy loading the `find_tool` tool is always included; it lets the AI model discover other tools by keyword and activate them for the current turn
> - Activation resets when the turn ends (text-only response, no tool calls), so each turn starts from the essential toolset
> - Tools already called in the still-open turn are automatically re-included (self-healing after an abort or restart mid tool-call loop)
> - The tools array has a deterministic, per-turn frozen order (`tools.essential` → lazily loaded tools → `find_tool` last). Lazily loaded tools are placed on first appearance — tools called in the turn first (call order), then tools activated via `find_tool` (activation order) — and keep that slot until the turn ends. It sits right after the system prompt in every request body, so a stable order keeps the provider's prompt cache valid; calling an already-placed tool or re-activating it never reshuffles the array, and only a genuinely new tool appends one entry

---

## HTTP Server Configuration

Configure the built-in HTTP server for receiving external messages:

| Option         | Type   | Default            | Description                                                                 |
| -------------- | ------ | ------------------ | --------------------------------------------------------------------------- |
| `http.host`    | string | `'127.0.0.1'`      | Host address for the HTTP server                                            |
| `http.port`    | number | `7777`             | Port number for the HTTP server                                             |
| `http.api_key` | string | `''`               | API key for authenticating incoming requests (must be non-empty to enable server) |

### Example

```lua
http = {
  host = '127.0.0.1',
  port = 7777,
  api_key = 'your-secret-api-key-here', -- Set to empty string to disable HTTP server
}
```

### Notes

{: .warning }

> - The HTTP server is automatically started when `http.api_key` is not empty
> - Incoming requests must include the API key in the `X-API-Key` header
> - Messages are queued and processed when the chat window is not busy

---

## SSE Streaming Configuration

`GET /stream` and `GET /sessions/{id}/stream` publish chat.nvim's own state: the
assistant output of `in_progress` sessions that has not been appended to the
session history yet. A remote client subscribes once instead of polling while a
reply streams. See [HTTP API](./api/http/#get-stream) for the wire format.

| Option                    | Type    | Default | Description                                                              |
| ------------------------- | ------- | ------- | ------------------------------------------------------------------------ |
| `http.sse.enable`         | boolean | `true`  | Set `false` to answer `503` and never stream                             |
| `http.sse.keepalive`      | number  | `15000` | Interval of `: keep-alive` comments in milliseconds; `0` disables them   |
| `http.sse.max_subscribers`| number  | `32`    | Hard cap on concurrent subscribers; each holds an open socket            |

```lua
http = {
  api_key = 'your-secret-key',
  sse = {
    enable = true,
    keepalive = 15000,     -- ms between keep-alive comments
    max_subscribers = 32,  -- concurrent open streams
  },
}
```

### Notes

{: .warning }

> - Keep-alive is the only way to notice a subscriber that vanished while idle: the HTTP layer stops reading once a request is handled, so a periodic write is what surfaces a dead socket
> - Each subscriber holds one open TCP connection; raising `max_subscribers` raises the file descriptor usage of the Neovim process
> - `chat.nvim` drops a subscriber when a write fails, so a crashed client cannot occupy a slot forever

---

## API Key Configuration

Configure API keys for the AI providers you plan to use:

```lua
api_key = {
  deepseek = 'sk-xxxxxxxxxxxx',        -- DeepSeek AI
  github = 'github_pat_xxxxxxxx',      -- GitHub AI
  moonshot = 'sk-xxxxxxxxxxxx',        -- Moonshot AI
  openrouter = 'sk-or-xxxxxxxx',       -- OpenRouter
  qwen = 'qwen-xxxxxxxx',              -- Alibaba Qwen (DashScope)
  aliyuncs = 'sk-xxxxxxxxxxxx',        -- Alibaba Cloud (Bailian)
  aliyuncs_coding_plan = 'sk-xxxxxxxxxxxx',  -- Alibaba Cloud Coding Plan (also used by aliyuncs_coding_plan_anthropic)
  siliconflow = 'xxxxxxxx-xxxx-xxxx',  -- SiliconFlow
  tencent = 'xxxxxxxx-xxxx-xxxx',      -- Tencent Hunyuan
  baidu = 'xxxxxxxx-xxxx-xxxx',        -- Baidu Qianfan
  bigmodel = 'xxxxxxxx-xxxx-xxxx',     -- BigModel AI (Zhipu)
  bigmodel_coding_plan = 'xxxxxxxx-xxxx-xxxx',  -- BigModel Coding Plan (GLM Coding Plan)
  volcengine = 'xxxxxxxx-xxxx-xxxx',   -- Volcengine AI (Doubao)
  volcengine_coding_plan = 'uuid-xxxxxxxx',  -- Volcengine Coding Plan (or a list of keys)
  xiaomi = 'xxxxxxxx-xxxx-xxxx',       -- Xiaomi MiMo
  xiaomi_token_plan = 'xxxxxxxx-xxxx-xxxx', -- Xiaomi Token Plan
  openai = 'sk-xxxxxxxxxxxx',          -- OpenAI
  anthropic = 'sk-ant-xxxxxxxxxxxx',   -- Anthropic Claude
  gemini = 'AIxxxxxxxxxxxxxxxxxxxx',   -- Google Gemini
  longcat = 'lc-xxxxxxxxxxxx',         -- LongCat AI
  cherryin = 'sk-xxxxxxxxxxxx',        -- CherryIN AI
  yuanjing = 'xxxxxxxx-xxxx-xxxx',     -- Yuanjing AI
  opencode = 'oc_sk_xxxxxxxxxxxx',     -- OpenCode Console (pay-as-you-go)
  opencode_go = 'oc_sk_xxxxxxxxxxxx',  -- OpenCode Go (subscription)
  minimax = 'xxxxxxxx-xxxx-xxxx',      -- MiniMax (pay-as-you-go key)
  minimax_m_plan = 'xxxxxxxx-xxxx-xxxx', -- MiniMax M Plan (subscription key)
}
```

{: .highlight }

> Only configure keys for providers you plan to use; others can be omitted.

{: .warning }

> A request whose provider has no key never starts. That failure is not
> silent: an error message is appended to the session history (`No API key
> configured for provider '<name>'...`), so the chat window, `GET /messages`
> and the IM integrations all show what happened, and SSE subscribers get a
> `done` frame carrying the same reason. Set the key, then press `r` to retry.

### Multiple API Keys per Provider (Rotation)

Each provider key accepts a single string (default) **or a list of strings**. With a list, requests are rotated round-robin across the keys. A key that fails with a rate limit (429), quota exhaustion or a server error (5xx) is put on cooldown and skipped automatically until it recovers:

```lua
api_key = {
  volcengine_coding_plan = {           -- multiple keys: rotated automatically
    'uuid-of-account-1',
    'uuid-of-account-2',
    'uuid-of-account-3',
  },
  deepseek = 'sk-xxxxxxxxxxxx',        -- single key keeps the old behavior
}
```

| Option           | Type   | Default | Description                                                                     |
| ---------------- | ------ | ------- | ------------------------------------------------------------------------------- |
| `token_cooldown` | number | `30`    | Seconds a key is skipped after a rate-limit (429) or server (5xx) error          |
| `quota_cooldown` | number | `3600`  | Seconds a key is skipped after a quota-exhaustion error (e.g. "已用完5小时总额度") |

{: .info }

> - Quota-exhaustion errors (e.g. volcengine "已用完5小时总额度", Gemini `RESOURCE_EXHAUSTED`) cool a key for `quota_cooldown` because the quota window itself is long; plain rate limits only cool for `token_cooldown`
> - Rotation state is in-memory only; restarting Neovim resets it
> - When every key is cooling down, the key that recovers soonest is retried so the API error stays visible instead of failing silently

---

## File Access Control

Control which file paths tools can access for security:

```lua
-- Option 1: Disable all file access (default)
allowed_path = ''

-- Option 2: Allow a single directory
allowed_path = '/home/user/projects'

-- Option 3: Allow multiple directories
allowed_path = {
  vim.fn.getcwd(),               -- Current working directory
  vim.fn.expand('~/.config/nvim'), -- Neovim config directory
  '/etc',                        -- System configuration files
}
```

### Session Workspace Isolation

`allowed_path` is the outer boundary: the tree a session may be granted. A
session does not get all of it, though. When a session is created its
working directory is checked against that tree, and if it sits inside one of
the configured roots — or is one of them — the session's own allowed
directories are narrowed to exactly that one directory. The result is stored
in the session cache file as `allowed_paths`, an array:

```json
{
  "id": "2026-02-14-10-30-00",
  "cwd": "/home/user/projects/chat.nvim",
  "allowed_paths": ["/home/user/projects/chat.nvim"]
}
```

A session whose cwd is outside the configured tree gets an empty
`allowed_paths` and may touch nothing.

That list is what the file tools enforce: `read_file`, `write_file` and every
other tool check the path against the session they run for
(`is_allowed_path(path, ctx.session)`), not against the configured tree. A
session sitting in `<cwd_root>/lark-a` therefore reaches that subtree only —
neither its sibling `<cwd_root>/lark-b` nor the shared root above it — and a
session created in `/wsdjeg/abc` while the config allows `/wsdjeg/foo` carries
an empty list and may touch nothing.

The configured tree still decides what a session may be *granted*: a recorded
list wins over the tree, so widening `allowed_path` later does not widen a
session that already has one. An empty list is re-derived from the session's
cwd against the tree as it stands now, which is what keeps a workspace
registered at runtime (an IM p2p directory) reachable after
`add_allowed_path()`; a cwd outside the tree derives to nothing again. Only a
session with no list and no cwd at all (config validation, startup) is answered
from the tree alone. The snapshot lives in the cache file, so a session
reopened next week keeps the directory it was created with.

`/cwd` and `PUT /session/:id/cwd` move the jail with the directory: the roots
are recomputed for the new path. A directory outside the tree clears them again.

On top of that, the private workspace an IM integration creates for a direct
message (`<cwd_root>/lark-<chat_id>`, `<cwd_root>/telegram-<chat_id>`,
`<cwd_root>/discord-<channel_id>`) is subtracted for every other session, so a
session whose own list happens to be an ancestor of a neighbour's workspace
still cannot address it. Recursive searches hide such workspaces too:
`search_text`, `find_files` and `list_directory` do not descend into a
neighbour's directory.

### Security Recommendations

{: .warning }

> - Empty string disables all file access
> - Recommended to set to your current project directory for security
> - Only allow directories you trust tools to read/write
> - Each IM private workspace is reachable only by the session that owns it

---

## Context Window Configuration

Configure automatic context truncation to manage token usage:

```lua
context = {
  enable = true,           -- Enable/disable context truncation
  trigger_threshold = 50,  -- Number of messages to trigger truncation
  keep_recent = 10,        -- Keep recent N messages (not included in truncation search)
  slide_step = 0,          -- Advance the cutoff only once every N messages (cache-friendly)
}
```

`enable = false` bypasses the whole path and sends the full history. Otherwise
truncation keeps every system message plus the newest turns (the cutoff is
pulled back to the nearest `user` message, so a request never starts mid-turn)
and prunes any tool_call/tool_result pair that the cut would have separated.
The dropped messages stay in the session history: `get_history` reads them
back, and a `[Context Window Notice]` appended as the very last request message
says how many are missing and which calls fetch them:

```text
[Context Window Notice]
Showing the latest 82 of 700 messages; the earlier 618 were truncated.
Continue backwards with `get_history`: a negative offset counts from the newest message.
- get_history(offset=-102, limit=20) — the 20 messages just before this window
- get_history(offset=-122, limit=20) — the 20 before those
```

`82 + 618 = 700` because the counts share one coordinate space, and the offsets
count back from the newest message: `-102` resolves to message `599`, i.e. the
20 messages ending right where the current window begins at `619`. See
[Reading across the truncation boundary](./tools/get_history.md#reading-across-the-truncation-boundary)
for the full arithmetic.

### Notes

- When conversation exceeds `trigger_threshold` messages, older messages may be summarized or removed
- The `keep_recent` parameter ensures recent context is preserved
- Helps prevent token limit errors during long conversations
- After truncation, the `[Context Window Notice]` is appended as the very last request message. Its counts change on every request, so at the tail it only invalidates the suffix of the prompt cache: every message the previous request sent stays byte-identical. Flows that inspect the last request message (auto-continue, tool-result resend, retry) strip the trailing notice first via `context.strip_trailing_notice`
- The notice keeps all of its numbers in one coordinate space: the total counts conversation messages only (system messages excluded, matching what `get_history` can return), and the shown/hidden split is measured in that same set - so `Showing the latest 96 of 588 messages; the earlier 492 were truncated` always adds up. Paging is advertised with **negative** `get_history` offsets, which count back from the newest message: the first example lands immediately before the current window and each next page continues from there, instead of walking from the oldest message
- `slide_step > 1` batches the cutoff: it only advances once every `slide_step` messages, so the front of the kept window stays byte-identical while history grows and the provider's prompt cache keeps matching across requests instead of breaking on every message (the probe logs that as `reason=messages`). The window then oscillates between `keep_recent` and `keep_recent + slide_step` messages, and the first truncation can happen a bit later than `trigger_threshold`. `0` (default) and `1` keep the legacy behavior of sliding the cutoff on every message

---

## Prefix Cache Probe

Providers bill cached prompt tokens at a fraction of the normal price, but
only while the request prefix stays byte-identical: system prompt + tools +
the messages already sent. The probe fingerprints every request and reports
the first position where it diverges from the previous request of the same
session.

```lua
cache = {
  probe = true, -- log where consecutive requests stop sharing a prefix
}
```

Every request is compared against the previous one and logged as one of:

| Reason      | Meaning                                                          |
| ----------- | ---------------------------------------------------------------- |
| `append`    | the previous prefix is intact, only new messages were added      |
| `system`    | the leading system block changed                                 |
| `tools`     | the tools array changed (order or membership)                    |
| `messages`  | an already-sent message was rewritten, or the window moved       |
| `truncated` | the request got shorter than the previous one (windowing)        |

`append` is the healthy case for an ongoing turn; the others mean
everything after the reported index has to be re-prefilled.

Frequent `messages` breaks at the very front of the history are the classic
symptom of the sliding truncation window: the cutoff moves on every request,
so each request starts at a new message. Setting
`context.slide_step > 1` batches the window movement and restores cache
hits (see [Context Window Configuration](#context-window-configuration)).

While truncation is active, a `messages` break at the very end of the
request (right where the previous request ended) is expected and healthy:
that position holds the previous request's context notice, and only the
suffix after the break is re-prefilled.

### Reading the counters

```lua
local stats = require('chat.sessions').cache_stats(session_id)
-- stats.requests / stats.appends / stats.breaks
-- stats.breaks_per_request   cache invalidations per request
-- stats.prompt_tokens / stats.cached_tokens / stats.hit_ratio
-- stats.last_reason / stats.last_break_index
```

`hit_ratio` uses the provider-reported cache numbers
(`prompt_tokens_details.cached_tokens`, `cache_read_input_tokens`,
`prompt_cache_hit_tokens`) and stays `0` for providers that report none.
Set `cache.probe = false` to disable all probe bookkeeping.

### Where the numbers show up

Every surface reads usage through `chat.usage`, so the same payload is
interpreted identically no matter which provider sent it:

- completed-message footer in the result window:
  `✅ Completed • Tokens: 12.3K (10.0K↑/2.3K↓) 💾 45%`
- HTML preview (`GET /session?id=<session_id>` on the HTTP server): a
  `Cached: N tokens (P%)` line under the token count
- `cache_stats(session_id)` (see above)

The `💾` / `Cached:` part is omitted when the provider reports no cache
numbers, and `total_tokens` falls back to `prompt_tokens + completion_tokens`
when the payload omits it.

Plugin authors can reuse the same normalization:

```lua
local usage = require('chat.usage')

usage.normalize(msg.usage)
-- { total_tokens, prompt_tokens, completion_tokens, cached_tokens }
usage.cached_tokens(msg.usage) -- cache field of any supported provider
usage.hit_ratio(msg.usage)     -- cached / prompt, 0..1
usage.sum(messages)            -- totals for a whole history
usage.summary(msg.usage)       -- "12.3K tokens · 45% cached"
```

---

## Usage Statistics

Every finished request is counted once per provider/model, with tokens
normalized through `chat.usage` (so provider-specific cache fields
accumulate identically). Statistics are persisted to
`{storage_dir}/usage_stats.json` in three layers with the same record
shape (`requests`, `total_tokens`, `prompt_tokens`, `completion_tokens`,
`cached_tokens`):

| Layer    | Bucket key       | Retention (default) | Purpose                              |
| -------- | ---------------- | ------------------- | ------------------------------------ |
| `total`  | —                | never dropped       | all-time per provider/model totals   |
| `hourly` | `YYYY-MM-DDTHH`  | `hourly_days` = 7   | short windows ("last 5 hours")       |
| `daily`  | `YYYY-MM-DD`     | `daily_days` = 365  | longer windows ("last week / month") |

```lua
usage_stats = {
  enable = true,      -- set false to stop recording
  hourly_days = 7,    -- hourly buckets older than this are dropped
  daily_days = 365,   -- daily buckets older than this are dropped
}
```

### Querying

```lua
local stats = require('chat.usage_stats')

stats.total()                 -- all-time [provider][model] = record
stats.range(os.time() - 5 * 3600)   -- last 5 hours (merges hourly buckets)
stats.range(os.time() - 7 * 86400)  -- last week (merges daily buckets)
stats.range(os.time() - 30 * 86400) -- last month (merges daily buckets)
stats.reset()                 -- clear everything
```

`range(since)` picks the layer automatically: spans under 48 hours merge
hourly buckets, longer spans merge daily buckets. The bucket containing
the window start is included whole, so a window may overshoot by at
most one bucket. Bucket keys are fixed-width ISO strings, so
lexicographic order is chronological and retention/vacuum is a plain
string comparison — expired buckets are dropped lazily on the next
`record()`.

Accounting happens in `sessions.on_complete` (the same funnel that
writes the usage footer message), so tool-call rounds and
auto-continuation chains each count as one request, and failed
requests (no usage reported) are not counted.

---

## Memory System Configuration

chat.nvim implements a sophisticated three-tier memory system inspired by cognitive psychology.

### Memory Architecture

1. **Working Memory** ⚡ - High-priority, session-scoped memory for current tasks and decisions
2. **Daily Memory** 📅 - Temporary memory for daily tasks and short-term goals (auto-expires)
3. **Long-term Memory** 💾 - Permanent knowledge storage for facts, preferences, and skills

### Configuration Example

```lua
memory = {
  enable = true,  -- Global memory system switch

  -- Long-term memory: Permanent knowledge (never expires)
  long_term = {
    enable = true,
    max_memories = 500,           -- Maximum memories to store
    retrieval_limit = 3,          -- Maximum memories to retrieve per query
    similarity_threshold = 0.3,   -- Text similarity threshold (0-1)
  },

  -- Daily memory: Temporary tasks and goals (auto-expires)
  daily = {
    enable = true,
    retention_days = 7,           -- Days before auto-deletion (snapshotted per memory)
    max_memories = 100,           -- Maximum daily memories
    similarity_threshold = 0.4,
    priority_weight = 1.5,        -- Ranking multiplier (applied once)
  },

  -- Working memory: Current session focus (highest priority)
  working = {
    enable = true,
    max_memories = 20,            -- Maximum working memories per session
    priority_weight = 2.0,        -- Ranking multiplier (applied once)
  },

  -- Storage location (optional, defaults to storage_dir .. 'memory/')
  -- storage_dir = '/custom/memory/path/',
}
```

{: .info }

> `memory.storage_dir` defaults to `nil`, which means it is automatically derived from the top-level `storage_dir` (i.e., `storage_dir .. 'memory/'`). Only set this if you want to use a different location. See [Storage Paths](#storage-paths) for details.

### Memory Type Characteristics

| Type      | Lifetime     | Priority | Use Case                                   |
| --------- | ------------ | -------- | ------------------------------------------ |
| Working   | Session only | Highest  | Current tasks, decisions, active context   |
| Daily     | 7-30 days    | Medium   | Short-term goals, today's tasks, reminders |
| Long-term | Permanent    | Normal   | Facts, preferences, skills, knowledge      |

### Auto-Detection

The `@extract_memory` tool automatically detects memory type based on keywords:

- **Working Memory**: "当前/正在/current", "任务/task", "决策/decision", "问题/issue"
- **Daily Memory**: "今天/明天/today/tomorrow", "待办/todo", "临时/temporary"
- **Long-term Memory**: Other persistent information

---

## User Profile Configuration

chat.nvim supports user profiles (人物画像) for personalized AI assistance. Profiles store user preferences, skills, and background information as markdown files.

```lua
require('chat').setup({
  user = {
    enable = true,        -- Enable user profile system
    id = '',              -- User ID (auto-detected from system username if empty)
    -- storage_dir = '/custom/users/path/',  -- Optional, defaults to storage_dir .. 'users/'
  },
})
```

| Option             | Type    | Default                                  | Description                                         |
| ------------------ | ------- | ---------------------------------------- | --------------------------------------------------- |
| `user.enable`      | boolean | `true`                                   | Enable/disable user profile system                  |
| `user.id`          | string  | `''`                                     | User ID (auto-detected from system username if empty) |
| `user.storage_dir` | string  | `nil` (derived from `storage_dir`)       | Storage directory for user profile markdown files   |

{: .info }

> `user.storage_dir` defaults to `nil`, which means it is automatically derived from the top-level `storage_dir` (i.e., `storage_dir .. 'users/'`). Only set this if you want to use a different location. See [Storage Paths](#storage-paths) for details.

When enabled, the AI assistant can use the `@user_profile` tool to read, update, and manage user profiles, providing personalized and context-aware responses.

---

## Skills Configuration

chat.nvim includes a skill (slash command) system that lets you type `/name [args]` in the prompt window to invoke commands without sending to the LLM. You can register custom skills via configuration:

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

Each skill spec contains:

| Field          | Type    | Description                                              |
| -------------- | ------- | -------------------------------------------------------- |
| `name`         | string  | Unique identifier (used as `/name`)                      |
| `description`  | string  | Short description shown in `/help`                       |
| `handler`      | function | `function(args: string, ctx: table): string|ChatSkillResult|nil` |
| `complete`     | function | Optional completion function `(args) -> string[]`        |

You can also register skills at runtime via `require('chat').register_skill(spec)` and unregister with `require('chat').unregister_skill(name)`.

See [Usage > Skills](./usage/#skills-slash-commands) for the list of built-in skills.

---

## Auto-Retry Configuration

chat.nvim automatically retries LLM requests that fail due to connection errors, timeouts, or a free API rate limit — and replies that came back with reasoning content only. This helps maintain stable conversations even with intermittent network issues and with providers that throttle bursts of requests.

```lua
retry = {
  max_retries = 3,       -- Maximum retry attempts per request (default: 3)
  retry_delay = 2000,    -- Delay between retries in milliseconds (default: 2000 = 2 seconds)
}
```

### How It Works

- When an LLM request fails with a retryable error, an error message is appended to the session with a retry hint — `Auto-retry 1/3 (2 remaining).` for a connection failure, `Auto-retry 1/3 in 2s.` for a rate limit, and `Empty response: reasoning content only (no content, no tool call).` followed by `Auto-retry 1/3 (2 remaining).` for a reasoning-only reply
- The system then automatically schedules a retry after the configured delay
- Retry count is per-session and reset on each new user message
- During the retry delay period, `is_in_progress()` returns `true`, preventing new messages from being sent
- The user can cancel a pending retry with `Ctrl-C`
- On successful response, the retry count is immediately reset
- When all auto-retries are exhausted, the error message includes `Press r to retry manually.`

### Reasoning-only replies are retried too

Some reasoning models stream their whole thinking block and then stop without ever producing an answer: no content, no tool call. Nothing usable reached the history, so the identical request is sent again — the same way a connection failure is retried, on the same `max_retries` budget and with the same reset after a normal reply. The reasoning-only output is not committed to the session, because a content-less assistant message would leave the turn with nothing to read.

A truncated reply (`finish_reason == "length"`) keeps its own [auto-continuation](#auto-continuation-configuration) path, and a tool-call round continues normally — neither is treated as a reasoning-only reply.

### Rate-limit retries wait longer

A provider rate limit (429, "requests too frequent") means the server asked us to slow down, so the wait starts at `retry_delay` and **doubles** per attempt, capped at 60 seconds:

| Attempt | Wait (`retry_delay = 2000`) |
| ------- | --------------------------- |
| 1       | 2s                          |
| 2       | 4s                          |
| 3       | 8s                          |

Two cases never take this path:

- **Output already streamed** — the retried request re-sends the same messages, which would duplicate what is already on screen, so the error is shown instead
- **Quota exhaustion or a server error (5xx)** — neither clears on its own. With multiple keys configured, these put the used key on cooldown and the next key is rotated in; otherwise the error is shown

### Retryable Error Codes

The following curl exit codes are considered retryable:

| Code | Description                  |
| ---- | ---------------------------- |
| 6    | Couldn't resolve host        |
| 7    | Failed to connect to host    |
| 28   | Operation timeout            |
| 35   | SSL/TLS handshake failure    |
| 52   | Empty reply from server      |
| 56   | Failure with receiving data  |
| 92   | HTTP/2 stream error          |

{: .warning }

> Other HTTP errors (e.g., 400, 401, 500) are **not** retried, as they are not going to succeed a moment later. The exception is a free rate limit (429), which is retried as described above; a 429 that means quota exhaustion, or any 5xx, is handled by api-key rotation when multiple keys are configured (see [Multiple API Keys per Provider](#multiple-api-keys-per-provider-rotation)).

---

## Auto-Continuation Configuration

When a response is truncated because it hit the model's `max_tokens` limit (finish reason `length`), chat.nvim can automatically continue it instead of losing the tail.

```lua
continuation = {
  enable = true,           -- Enable automatic continuation (default: true)
  max_continuations = 3,   -- Max continuation requests per response (default: 3)
}
```

### How It Works

- The truncated output is kept as an assistant message and the request is re-sent **directly** (no synthetic user message), so the model resumes from where it stopped.
- Fragments from repeated continuations are merged into a single assistant message (required by Anthropic's strict user/assistant role alternation).
- The continuation budget is per-session and resets on a completed response or a new user message.
- When the budget is exhausted, an `Auto-continue limit reached (N).` notice is appended and the truncated content stays in the history so you can continue manually.

---

## Image Input Configuration

Session history stores only a *reference* per image (`path` + `media_type`); the file is read and base64-encoded when a request body is built. That keeps the session cache file and the prefix fingerprint small, at the cost of re-reading the file on every request that still carries the message.

```lua
image = {
  enable = true,                       -- Set false to reject image input
  max_bytes = 5 * 1024 * 1024,         -- Largest single image (default: 5 MB)
  max_per_message = 4,                 -- Most images one message may carry
  media_types = {                      -- Extension -> media type whitelist
    png = 'image/png',
    jpg = 'image/jpeg',
    jpeg = 'image/jpeg',
    webp = 'image/webp',
    gif = 'image/gif',
  },
}
```

### Notes

- Images are attached with [`/image <path> [caption]`](./usage/#skills-slash-commands) or the `images` field of [`POST /`](./api/http/#post-). A message may carry a picture with no caption.
- Every path goes through the same `allowed_path` gate as `read_file`; `.git` and anything outside the session's roots is refused. Remote URLs are rejected — download the file first (`@fetch_web`) and reference it.
- The extension decides the media type (no byte sniffing). An extension missing from `media_types` is refused with a readable error.
- Attaching a picture (`/image`, `POST /`) checks the reference strictly: exceeding `max_bytes`, an unreadable file or a disallowed path is refused with a readable error and nothing is recorded.
- History is re-checked on every request, but it never fails the turn: a reference whose file has since been deleted, grown past `max_bytes`, moved out of the session roots or dropped out of `image.media_types` becomes an `[image unavailable: ...]` line in the message text and the rest of the turn is still sent. The reference stays in the history, so restoring the file makes the picture load again.
- The history keeps references only, so `GET /messages` returns `{ path, media_type }` and never base64 bytes. A client that wants the pixels asks [`GET /session/{id}/file?path=...`](./api/http/#get-sessionidfile), which serves the same upload area through the same path gate and the same `max_bytes` ceiling.

---

## Speech Recognition Configuration

`POST /asr` turns an uploaded audio clip into text. The client only records; recognition happens here, in an engine named by `asr.engine`. Engines live as flat files under `lua/chat/asr/<name>.lua` — the file name **is** the `asr.engine` value, the same convention as `lua/chat/providers/`.

| Engine | Needs | Notes |
| --- | --- | --- |
| `deepseek` (default) | `api_key.deepseek` (the same key the chat provider uses) and `curl` | Uploads to DeepSeek's `v1/tools/asr`; the service detects the language itself. At most 8 MiB and 120 s per request |
| `whisper_cpp` | the local `whisper-cli` binary and a ggml model file | Runs offline; language taken from `?language=` / `asr.language` |
| `qwen` | `api_key.qwen` (else `api_key.aliyuncs`) and `curl` | Calls DashScope's OpenAI-compatible `chat/completions` with `qwen3-asr-flash`; the audio travels as a `data:` URI. At most 5 minutes and 10 MB Base64 per request |
| `baidu` | `api_key.baidu` and `curl` | Posts to `vop.baidu.com/server_api`; 16 kHz or 8 kHz, 16-bit mono, at most 60 s per request |
| `tencent` | `asr.engines.tencent.secret_id` / `secret_key` (a CAM key pair) and `curl` | Calls `SentenceRecognition` with a TC3-HMAC-SHA256 signature; at most 3 MB and 60 s per request |

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `asr.engine` | string | `'deepseek'` | Engine name, i.e. the file name under `lua/chat/asr/`. Empty means no engine: `POST /asr` answers `503` with the reason |
| `asr.language` | string | `''` | Language handed to the engine when the request carries no `?language=`. Empty leaves the choice to the engine |
| `asr.model` | string | `''` | Model for the configured engine: a ggml `.bin` path for `whisper_cpp`, a model id for `qwen`. Empty means the engine's own default |
| `asr.max_bytes` | number | `26214400` (25 MB) | Largest audio accepted; an upload above it answers `413` |
| `asr.timeout` | number | `120` | Seconds one transcription may run before the engine is stopped |
| `asr.engines` | table | `{}` | Per-engine overrides, e.g. `{ whisper_cpp = { bin = 'whisper-cli' } }` |

Keys an engine reads inside `asr.engines.<name>` (nothing else is consulted):

| Key | Engine | Default | Description |
| --- | --- | --- | --- |
| `api_key` | `qwen`, `baidu` | — | Overrides the provider key the engine would otherwise reuse (`api_key.<name>`, and for `qwen` also `api_key.aliyuncs`). Used as-is, so it takes no part in the shared multi-key rotation and cooldown. `deepseek` has no such key: it always reads `api_key.deepseek` through the token table |
| `bin` | `whisper_cpp` | `'whisper-cli'` | Executable name or path |
| `model` | `qwen`, `whisper_cpp` | `asr.model` | Model id for `qwen`, ggml model path for `whisper_cpp`; wins over `asr.model` |
| `url` | `qwen`, `baidu` | the service's endpoint | Replaces the endpoint outright (a proxy or a gateway) |
| `dev_pid` | `baidu` | per language (Mandarin 1537) | Fixes the recognition model id instead of the per-language mapping |
| `secret_id`, `secret_key` | `tencent` | — | CAM key pair; this engine uses no single bearer key |
| `region` | `tencent` | `'ap-guangzhou'` | Tencent Cloud region |
| `engine_type` | `tencent` | `'16k_zh'` | `EngSerViceType`; wins over the per-language mapping |

```lua
asr = {
  engine = 'whisper_cpp',
  language = 'zh',                                -- default when ?language= is absent
  model = '~/.cache/whisper/ggml-base.bin',
  max_bytes = 25 * 1024 * 1024,                   -- audio ceiling (413 above it)
  timeout = 120,                                  -- seconds per transcription
  engines = {
    whisper_cpp = { bin = 'whisper-cli' },        -- executable name or path
  },
}
```

### Notes

{: .warning }

> - `deepseek` is the default engine, so `POST /asr` works out of the box once `api_key.deepseek` and `curl` are there. Set `asr.engine = ''` to configure no engine: `POST /asr` then answers `503` naming the setting to fix — the message is meant to be shown to the user as-is
> - `whisper_cpp` shells out to the local `whisper-cli` binary; `available()` checks that the executable is in `PATH` and the model file is readable, and a missing one turns into a `503` with that reason
> - `qwen` calls the OpenAI-compatible DashScope endpoint with `qwen3-asr-flash` and sends the audio as a `data:` URI; `available()` reports a missing `api_key.qwen` (or `api_key.aliyuncs`) or `curl`. The key is shared with the Qwen and Bailian chat providers, so rotation and cooldown apply. At most 5 minutes and 10 MB Base64 per request, both checked before sending
> - `baidu` posts to `https://vop.baidu.com/server_api` with the audio Base64-encoded in `speech` and `api_key.baidu` as a bearer key; `available()` reports a missing key or `curl`. Only 16 kHz or 8 kHz, 16-bit mono audio and at most 60 s per request are accepted — the container is checked before sending
> - `tencent` calls `SentenceRecognition` on `asr.tencentcloudapi.com`. It needs a CAM SecretId/SecretKey pair under `asr.engines.tencent.secret_id` / `secret_key` (this engine uses no single bearer key), a `region` (default `ap-guangzhou`) and an `engine_type` (default `16k_zh`); each call carries a TC3-HMAC-SHA256 signature built from that pair. At most 3 MB and 60 s per request
> - An engine that reuses a provider key shares its multi-key rotation and cooldown with the matching chat provider: a rate limit or quota error cools that key down and the next request rotates to another one
> - `deepseek` uploads the audio to `POST https://api.deepseek.com/v1/tools/asr` as `multipart/form-data` with `curl`. It reuses `api_key.deepseek`, so multi-key rotation and cooldown are shared with the DeepSeek chat provider; `available()` reports a missing key or `curl` as the `503` reason
> - `deepseek` caps a request at 8 MiB and 120 s. Both are checked before anything is sent — the byte count from the file size, the duration from the WAV header — so an oversized recording is refused with the limit named instead of the service's bare `400`/`413`
> - DeepSeek detects the language from the audio and takes no language parameter, so for that engine `?language=` / `asr.language` only labels the answer; the transcript itself is never translated
> - The bundled engines run a fixed argv built from config. No request parameter selects a command, and `?path=` is only a file name hint — nothing from the request ever becomes a program name (see [Security Considerations](./api/http/#security-considerations)). The one exception is the engine choice: `POST /asr?engine=<name>` and the per-session `asr_engine` attribute are matched against `chat.asr.list()` — the engines already installed — and used as a table key only, so a request can pick which recognizer answers without ever naming a program or a path
> - Audio must be a WAV file (16 kHz / mono / 16-bit PCM is the canonical 44-byte header). The RIFF/WAVE container is parsed before the engine runs, so a body that is not a WAV answers `400` without writing a temp file
> - `duration_ms` comes from the WAV header, not from the engine: it is the length of the audio, not the time recognition took
> - `asr.engine` picks the default engine. A client may override it per request with `POST /asr?engine=<name>` or per session with `PUT /session/{id}/asr`; `GET /asr` lists the installed engines with their availability, and the `engine_override` capability flag tells a client that `?engine=` is honoured. `asr.model` stays server-side and is never exposed
> - See [HTTP API — GET /asr](./api/http/#get-asr), [HTTP API — POST /asr](./api/http/#post-asr) and [HTTP API — PUT /session/{id}/asr](./api/http/#put-sessionidasr) for the request/response contract and status codes

---

## system_prompt Usage Examples

Here are different ways to use the `system_prompt` option:

### String (simple)

```lua
system_prompt = 'You are a helpful programming assistant.',
```

### Function loading from file

```lua
system_prompt = function()
  local path = vim.fn.expand('~/.config/nvim/AGENTS.md')
  if vim.fn.filereadable(path) == 1 then
    return table.concat(vim.fn.readfile(path), '\n')
  end
  return 'Default system prompt'
end
```

### Function with project-specific prompts

```lua
system_prompt = function()
  local cwd = vim.fn.getcwd()
  if string.find(cwd, 'chat%.nvim') then
    return 'You are a specialized assistant for chat.nvim plugin development.'
  elseif string.find(cwd, 'picker%.nvim') then
    return 'You are a specialized assistant for picker.nvim plugin development.'
  end
  return 'You are a general programming assistant.'
end
```

### Function with time-based prompts

```lua
system_prompt = function()
  local hour = tonumber(os.date("%H"))
  local day = os.date("%A")
  return string.format('Good %s! Today is %s. I am your AI assistant.',
    hour < 12 and 'morning' or 'afternoon' or 'evening',
    day)
end
```

---

## Complete Configuration Example

```lua
require('chat').setup({
  -- Window settings
  width = 0.8,
  height = 0.8,
  auto_scroll = true,
  border = 'rounded',

  -- Paging: messages per page in the result window and in the HTML preview
  -- (0 renders the whole session instead)
  result = {
    page_size = 50,
  },
  preview = {
    page_size = 20,
  },

  -- AI provider settings
  provider = 'deepseek',
  model = 'deepseek-v4-flash',
  api_key = {
    deepseek = 'sk-xxxxxxxxxxxx',
    github = 'github_pat_xxxxxxxx',
  },

  -- Multi-key rotation cooldowns (seconds)
  token_cooldown = 30,
  quota_cooldown = 3600,

  -- HTTP server configuration
  http = {
    host = '127.0.0.1',
    port = 7777,
    api_key = 'your-secret-key-here',
  },

  -- File access control
  allowed_path = {
    vim.fn.getcwd(),
    vim.fn.expand('~/.config/nvim'),
  },

  -- Base storage directory for all persistent data
  -- Sub-modules (memory, user, plans, scheduler) auto-derive from this
  storage_dir = vim.fn.stdpath('data') .. '/chat.nvim/',

  -- Time format
  strftime = '%Y-%m-%d %H:%M',

  -- Display names for the AI and user, used in the chat window
  -- and on role badges in the HTML preview
  names = {
    bot = 'Bot',
    user = 'You',
  },

  -- Glyphs of the terminal UI. One displayed character each, or '' to hide it.
  icons = {
    bot = '🤖',     -- prefix of assistant lines
    user = '👤',    -- prefix of user lines
    tool = '🔧',    -- running tool call
    success = '✅', -- tool done / turn completed
    error = '❌',   -- failed tool call or message
    notice = '🔁',  -- UI-only notice line
    cache = '💾',   -- prompt cache ratio
  },

  -- System prompt
  system_prompt = function()
    local path = vim.fn.expand('./AGENTS.md')
    if vim.fn.filereadable(path) == 1 then
      return table.concat(vim.fn.readfile(path), '\n')
    end
    return 'You are a helpful programming assistant.'
  end,

  -- Context truncation (cache-friendly window batching)
  context = {
    enable = true,
    trigger_threshold = 50,
    keep_recent = 10,
    slide_step = 40, -- window front only moves every 40 messages
  },

  -- Memory system
  memory = {
    enable = true,
    long_term = {
      max_memories = 500,
      retrieval_limit = 3,
    },
    daily = {
      retention_days = 7,
      max_memories = 100,
      priority_weight = 1.5,
    },
    working = {
      max_memories = 20,
      priority_weight = 2.0,
    },
    -- storage_dir omitted: auto-derived from storage_dir .. 'memory/'
  },

  -- Auto-retry on connection errors, timeouts, free rate limits and
  -- reasoning-only replies
  retry = {
    max_retries = 3,
    retry_delay = 2000,
  },

  -- Auto-continuation for responses truncated by max_tokens
  continuation = {
    enable = true,
    max_continuations = 3,
  },

  -- Prefix cache observability
  cache = {
    probe = true,
  },

  -- User profile system (人物画像)
  user = {
    enable = true,
    id = '',
    -- storage_dir omitted: auto-derived from storage_dir .. 'users/'
  },

  -- Custom skills (slash commands)
  skills = {
    {
      name = 'greet',
      description = 'Say hello',
      handler = function(args, ctx)
        return 'Hello, ' .. (args or 'world') .. '!'
      end,
    },
  },

  -- Multimodal image input
  image = {
    enable = true,
    max_bytes = 5 * 1024 * 1024,
    max_per_message = 4,
  },

  -- Speech recognition for POST /asr (DeepSeek engine by default)
  asr = {
    engine = 'whisper_cpp',                       -- lua/chat/asr/<name>.lua
    language = 'zh',                              -- default when ?language= is absent
    model = '~/.cache/whisper/ggml-base.bin',
    max_bytes = 25 * 1024 * 1024,                 -- audio ceiling (413 above it)
    timeout = 120,                                -- seconds per transcription
    engines = {
      whisper_cpp = { bin = 'whisper-cli' },
    },
  },

  -- MCP servers (optional)
  mcp = {
    open_webSearch = {
      command = 'npx',
      args = { '-y', 'open-websearch@latest' },
    },
  },

  -- IM integrations (optional)
  integrations = {
    discord = {
      token = 'YOUR_DISCORD_BOT_TOKEN',
      channel_id = 'YOUR_CHANNEL_ID',
      -- Optional: more guild channels (each gets its own cursor + session)
      channel_ids = { 'ANOTHER_CHANNEL_ID' },
      -- Optional: register every text channel of this guild on connect
      guild_id = 'YOUR_GUILD_ID',
      -- Optional: private (DM) chats, one session + workspace per peer
      p2p = {
        enable = true,
        -- Omit `allow` to serve every DM channel the bot can see.
        allow = { 'USER_ID_ALLOWED_TO_DM' },
        -- Defaults to the first entry of `allowed_path`.
        cwd_root = '/path/to/projects',
      },
    },
  },
})
```

---

## Configuration Notes

{: .info }

> 1. **Path Security**: `allowed_path` restricts which file paths tools can access. Empty string disables all file access. Recommended to set to your current project directory for security. Each session is narrowed to its own working directory and enforces that list (see [Session Workspace Isolation](#session-workspace-isolation)).
> 2. **API Keys**: Only configure keys for providers you plan to use. Providers can be switched at runtime via the picker. Each key can be a single string or a list of strings; lists are rotated round-robin and failing keys are put on cooldown automatically (see [Multiple API Keys per Provider](#multiple-api-keys-per-provider-rotation)).
> 3. **Memory System**: Enabled by default, automatically extracts facts and preferences from conversations. Can be disabled with `memory.enable = false`.
> 4. **HTTP Server**: Configure `http.api_key` to enable the HTTP server. The server binds to localhost by default for security.
> 5. **Dynamic Updates**: Some configurations (like provider and model) can be changed dynamically at runtime via the picker.
> 6. **Automatic Scrolling**: The `auto_scroll` option controls whether the result window automatically scrolls to show new content. When enabled (default), it only scrolls if the cursor was already at the bottom, preventing interruptions when reviewing history.
> 7. **system_prompt Function Support**: The `system_prompt` option can be either a string or a function that returns a string. When a function is provided, it is called each time a new session is created, allowing for dynamic prompts based on time, project context, or external files. The function should handle errors gracefully and return a string value.
> 8. **RenderMarkdown**: The `render_markdown` option enables/disables the [RenderMarkdown](https://github.com/MeanderingProgrammer/render-markdown.nvim) plugin for the result buffer. Defaults to `true`. Set to `false` if you prefer plain markdown syntax highlighting without rich rendering.
> 9. **Auto-Retry**: The `retry` option configures automatic retry of LLM requests on connection errors, timeouts, free API rate limits (429) and reasoning-only replies (a turn that streamed thinking but no content and no tool call — nothing reached the history, so the identical request is sent again). When a retryable error occurs, an error message with retry status is appended to the session (e.g., `Auto-retry 1/3 (2 remaining).`, `Auto-retry 1/3 in 2s.` for a rate limit, or `Empty response: reasoning content only (no content, no tool call).` plus the hint). When all retries are exhausted, the message includes `Press r to retry manually.` Retries are per-session and reset on each new user message. Rate-limit retries double their wait per attempt (capped at 60s) and are skipped when output already streamed or the error is quota exhaustion / 5xx. Other HTTP errors (400, 401, 500, etc.) are not retried.
> 10. **Storage Paths**: All persistent data is stored under `storage_dir` (defaults to `stdpath('data')/chat.nvim/`). Sub-module directories (`memory.storage_dir`, `user.storage_dir`, plans, scheduler) are automatically derived from `storage_dir` unless explicitly overridden. See [Storage Paths](#storage-paths) for the full derivation table.
> 11. **User Profiles**: The `user` option configures the user profile system (人物画像). When enabled, the AI can use `@user_profile` to read and update user profiles for personalized assistance. Profiles are stored as markdown files under `user.storage_dir` (auto-derived from `storage_dir` if not set).
> 12. **Skills**: The `skills` option allows registering custom slash commands. Type `/name [args]` in the prompt window to invoke a skill without sending to the LLM. Built-in skills include `/clear`, `/new`, `/delete`, `/trash`, `/restore`, `/model`, `/provider`, `/cwd`, `/pin`, `/title`, `/retry`, `/restart`, and `/help`. See [Usage > Skills](./usage/#skills-slash-commands) for details.
> 13. **Auto-Continuation**: The `continuation` option configures automatic continuation of responses truncated by `max_tokens` (finish reason `length`). The truncated content is kept as an assistant message and the request is re-sent directly (no synthetic user message) until the response completes or the budget is exhausted.
> 14. **Context Truncation**: The `context` option configures automatic context truncation. `trigger_threshold` starts truncation, `keep_recent` protects the newest messages, and `slide_step > 1` batches the cutoff so the window front stays byte-identical between steps, keeping the provider's prompt cache valid (the cache probe logs sliding-window breaks as `reason=messages`).

---

---

## Next Steps

- [Usage Guide](./usage/) - Learn how to use chat.nvim
- [Providers](./providers/) - Configure AI providers
- [Tools](./tools/) - Explore available tools

