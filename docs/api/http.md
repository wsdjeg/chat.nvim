---
layout: default
title: HTTP API
parent: API
nav_order: 1
---

<!-- prettier-ignore-start -->
# HTTP API
{: .no_toc }
## Table of contents
{: .no_toc }
<!-- prettier-ignore-end -->

<!-- prettier-ignore -->
- content
{:toc}

---

chat.nvim includes a built-in HTTP server built on libuv TCP, allowing external applications to interact with chat sessions. This enables integration with CLI tools, CI/CD pipelines, web applications, and more.

---

## Enabling the HTTP Server

The HTTP server is automatically started when `http.api_key` is set to a non-empty value:

```lua
require('chat').setup({
  -- ... other configuration
  http = {
    host = '127.0.0.1',  -- Default: '127.0.0.1'
    port = 7777,          -- Default: 7777
    api_key = 'your-secret-key',  -- Required to enable server
  },
})
```

**Base URL**: `http://{host}:{port}`

**Authentication**: All requests except `GET /session` (HTML preview) require the `X-API-Key` header.

---

## Headless Mode

Run chat.nvim as a backend service without opening any UI windows. Call `require('chat').start()` after `setup()` — it starts the message queue, the HTTP server (when `http.api_key` is set), IM integrations, and MCP servers, but never opens the floating chat windows:

```lua
require('chat').setup({
  api_key = 'your-provider-api-key',
  http = {
    host = '127.0.0.1',
    port = 7777,
    api_key = 'your-secret-key',  -- Required to enable server
  },
})

require('chat').start()
```

Unlike `require('chat').open()`, `start()`:

- Does **not** create a session — in headless mode, sessions are created on demand via `POST /session/new`
- Accepts an optional options table: `require('chat').start({ cwd = '/path/to/project' })` changes the cwd of the current session, if one exists (ignored while a request is in progress)
- Returns the current session ID if one was restored, otherwise `nil`
- Requires a non-empty `api_key` (the provider key); otherwise it warns and returns without starting any services

Keep the headless Neovim process alive so the server keeps running:

```bash
nvim --headless -c "luafile server.lua"
```

---

## Endpoints Overview

| Endpoint | Method | Description |
|---|---|---|
| `/` | POST | Push a message to a session's message queue |
| `/sessions` | GET | List all sessions with details |
| `/sessions/{id}` | GET | Get a single session's details |
| `/sessions/{id}/raw` | GET | Get a session's raw cache JSON |
| `/providers` | GET | List all available providers and their models |
| `/skills` | GET | List all registered skills (slash commands) |
| `/messages` | GET | Get messages for a session |
| `/session/{id}/search` | GET | Search a session's messages (returns match count and indices) |
| `/logs` | GET | Get runtime log lines (supports `after`, `before`, `level`, `name`, `tail`) |
| `/logs` | DELETE | Clear the runtime log |
| `/usage-stats` | GET | Get per provider/model request & token statistics (supports `since`, `hours`, `days` windows) |
| `/usage-stats` | DELETE | Clear all usage statistics |
| `/quota` | GET | Get the account meters snapshot per provider — usage windows or balance (supports `provider`, `refresh`) |
| `/trash` | GET | List soft-deleted sessions that can still be restored |
| `/trash/{target}/restore` | POST | Restore a deleted session |
| `/trash/{target}` | DELETE | Permanently purge a deleted session |
| `/session/new` | POST | Create a new session |
| `/session/{id}` | DELETE | Delete a session |
| `/session/{id}/stop` | POST | Stop generation |
| `/session/{id}/clear` | POST | Clear all messages in a session |
| `/session/{id}/retry` | POST | Retry the last message |
| `/session/{id}/messages/{index}` | DELETE | Delete a specific message |
| `/session/{id}/provider` | PUT | Set the provider for a session (auto-selects the first available model when `model` is omitted) |
| `/session/{id}/model` | PUT | Set the model for a session |
| `/session/{id}/reasoning` | PUT | Set the reasoning effort for a session (clears with `null`) |
| `/session/{id}/asr` | GET | Get the ASR engine of a session |
| `/session/{id}/asr` | PUT | Set the ASR engine for a session (clears with `null`) |
| `/session/{id}/cwd` | PUT | Set the working directory for a session |
| `/session/{id}/upload-dir` | GET | Get the upload directory for a session |
| `/session/{id}/upload-dir` | PUT | Set the upload directory for a session |
| `/session/{id}/pin` | PUT | Set the pin status for a session |
| `/session/{id}/title` | PUT | Set the title for a session |
| `/session/{id}/upload` | POST | Upload a file to the session's upload directory (or cwd) |
| `/session/{id}/file` | GET | Download a file previously uploaded to a session |
| `/asr` | GET | List the installed ASR engines with their availability |
| `/asr` | POST | Transcribe raw WAV audio (speech recognition), optional `?engine=` |
| `/session/{id}/bridge` | GET | List all bridged integrations for a session |
| `/session/{id}/bridge/{platform}` | PUT | Bridge an integration to a session |
| `/session/{id}/bridge/{platform}` | DELETE | Unbridge a specific integration from a session |
| `/session/{id}/bridge` | DELETE | Unbridge all integrations from a session |
| `/stream` | GET | SSE stream of chat.nvim's in-progress replies |
| `/sessions/{id}/stream` | GET | SSE stream scoped to one session |
| `/session` | GET | Get HTML preview of a session (no auth required) |
| `/weixin/login/status` | GET | Poll WeChat login status (auto-starts login flow) |
| `/weixin/credentials` | DELETE | Logout WeChat (stop polling, clear all credentials) |
| `/lark/login/status` | GET | Poll Lark user authorization status (auto-starts the flow) |
| `/lark/login/code` | POST | Submit the Lark authorization code from the redirect |
| `/lark/credentials` | DELETE | Forget the stored Lark user authorization |

---

## Endpoint Details

### POST `/`

Push a message to a session's message queue. The message will be delivered once the session is idle.

**Request Body:**

```json
{
  "session": "2024-01-15-10-30-00",
  "content": "What does this error mean?",
  "images": [ { "path": "screenshots/err.png" } ]
}
```

**Parameters:**

| Parameter | Type | Required | Description |
|---|---|---|---|
| `session` | string | Yes | Target session ID |
| `content` | string | No* | Message content (may be empty when `images` is set) |
| `images` | array | No | Local image references to attach (see below) |

\* At least one of `content` (non-empty) or `images` must be present.

**Image references:** each entry is `{ "path": "relative/or/absolute.png" }` or a bare path string. Upload the file first with [`POST /session/{id}/upload`](#post-sessionidupload), then reference its relative path — the plugin only reads local files (remote URLs are rejected) and checks `allowed_path` plus `image.max_bytes`.

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 204 | Success - message queued |
| 400 | Invalid JSON body, missing required fields, or unusable image reference |
| 401 | Invalid or missing API key |
| 403 | Image path outside `allowed_path` (or inside `.git`) |
| 413 | Image exceeds `image.max_bytes` |

**Example:**

```bash
# Plain text message
curl -X POST http://127.0.0.1:7777/ \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d '{"session": "2024-01-15-10-30-00", "content": "What is the weather today?"}'

# Upload a screenshot, then send it as a turn
curl -X POST "http://127.0.0.1:7777/session/2024-01-15-10-30-00/upload?path=screenshots/err.png" \
  -H "X-API-Key: your-secret-key" \
  --data-binary @err.png

curl -X POST http://127.0.0.1:7777/ \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d '{"session": "2024-01-15-10-30-00", "content": "What does this error mean?", "images": [{"path": "screenshots/err.png"}]}'
```

---

### GET `/sessions`

Get a list of all sessions with details.

**Response (200 OK):**

```json
[
  {
    "id": "2024-01-15-10-30-00",
    "title": "Help me write a Lua plugin...",
    "cwd": "/home/user/project",
    "provider": "openai",
    "model": "gpt-4o",
    "reasoning_effort": "high",
    "asr_engine": "",
    "pin": false,
    "in_progress": false,
    "message_count": 5,
    "last_message": {
      "role": "assistant",
      "content": "I'd be happy to help you write a Lua plugin for Neovim. Let's start by...",
      "created": 1705315800
    },
    "usage": {
      "total_tokens": 12345,
      "prompt_tokens": 10000,
      "completion_tokens": 2345,
      "cached_tokens": 4000
    },
    "cleared_at": null
  }
]
```

**Response Fields:**

| Field | Type | Description |
|---|---|---|
| `id` | string | Session ID (format: `YYYY-MM-DD-HH-MM-SS`) |
| `title` | string | Session title (auto-extracted from first user message, max 50 chars) |
| `cwd` | string | Session working directory |
| `provider` | string | Provider name |
| `model` | string | Model name |
| `reasoning_effort` | string | Reasoning effort level (`''` = provider default); change it with `PUT /session/{id}/reasoning` |
| `asr_engine` | string | ASR engine of this session (`''` = follow `asr.engine`); change it with `PUT /session/{id}/asr` |
| `pin` | boolean | Whether the session is pinned |
| `in_progress` | boolean | Whether generation is in progress |
| `message_count` | number | Total number of messages |
| `last_message` | object\|null | Last message object (null if no messages) |
| `usage` | object | Cumulative token usage for the session (see below) |
| `cleared_at` | number\|null | Unix timestamp when session was last cleared (null if never cleared) |

**`last_message` Object:**

| Field | Type | Description |
|---|---|---|
| `role` | string | Message role (`user` / `assistant`) |
| `content` | string | Message content (truncated to 100 chars) |
| `created` | number | Unix timestamp of message creation |

**`usage` Object:**

| Field | Type | Description |
|---|---|---|
| `total_tokens` | number | Total tokens used (prompt + completion, all requests summed) |
| `prompt_tokens` | number | Total prompt tokens used |
| `completion_tokens` | number | Total completion tokens used |
| `cached_tokens` | number | Prompt tokens served from the provider prefix cache (provider-specific fields are normalized: OpenAI/DashScope `prompt_tokens_details.cached_tokens`, DeepSeek `prompt_cache_hit_tokens`, Anthropic `cache_read_input_tokens`) |

**Example:**

```bash
curl -H "X-API-Key: your-secret-key" http://127.0.0.1:7777/sessions
```

---

### GET `/sessions/{id}`

Get details for a single session.

**Path Parameters:**

| Parameter | Description |
|---|---|
| `id` | Session ID |

**Response (200 OK):**

Same format as a single element in the `GET /sessions` response.

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 200 | Success |
| 404 | Session not found |

**Example:**

```bash
curl -H "X-API-Key: your-secret-key" http://127.0.0.1:7777/sessions/2024-01-15-10-30-00
```

---

### GET `/sessions/{id}/raw`

Get the raw cache JSON content for a session. Includes all messages, metadata, usage statistics, and complete session state.

**Path Parameters:**

| Parameter | Description |
|---|---|
| `id` | Session ID |

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 200 | Success - returns raw JSON content |
| 404 | Cache file not found |
| 500 | Failed to read cache file |

**Example:**

```bash
curl -H "X-API-Key: your-secret-key" http://127.0.0.1:7777/sessions/2024-01-15-10-30-00/raw
```

---

### GET `/providers`

Get all registered providers and their available models.

**Response (200 OK):**

```json
[
  {
    "name": "anthropic",
    "display_name": "Claude",
    "models": ["claude-3-5-sonnet-20241022", "claude-3-opus-20240229"]
  },
  {
    "name": "deepseek",
    "display_name": "DeepSeek",
    "models": ["deepseek-v4-pro", "deepseek-v4-flash"]
  },
  {
    "name": "openai",
    "display_name": "OpenAI",
    "models": ["gpt-4o", "gpt-4o-mini", "gpt-4-turbo"]
  }
]
```

Every built-in provider declares a `display_name`, so the two fields differ:
`name` stays the module name (`aliyuncs_coding_plan_anthropic`), `display_name`
is what a human reads (`Bailian Coding Plan (Anthropic)`). A custom provider
that declares none — or with a blank/non-string value — answers with `name` in
both fields.

**Response Fields:**

| Field | Type | Description |
|---|---|---|
| `name` | string | Provider module name (e.g., `openai`, `anthropic`) — the value `PUT /session/{id}/provider` expects |
| `display_name` | string | Readable name for rendering; falls back to `name` when the provider declares none |
| `models` | string[] | List of available models (from `available_models()`) |

`display_name` is for display only: never send it back to `PUT
/session/{id}/provider` — that endpoint matches the module name, and a display
name would be rejected.

**Example:**

```bash
curl -H "X-API-Key: your-secret-key" http://127.0.0.1:7777/providers
```

---

### GET `/skills`

Get all registered skills (slash commands available in the prompt window).

**Response (200 OK):**

```json
[
  {
    "name": "clear",
    "description": "Clear all messages in current session",
    "builtin": true
  },
  {
    "name": "help",
    "description": "Show available skills",
    "builtin": true
  },
  {
    "name": "model",
    "description": "Switch model (e.g. /model gpt-4o)",
    "builtin": true
  },
  {
    "name": "my-skill",
    "description": "Custom user skill",
    "builtin": false
  }
]
```

**Response Fields:**

| Field | Type | Description |
|---|---|---|
| `name` | string | Skill name (invoke with `/name` in the prompt window) |
| `description` | string | Short description shown in `/help` |
| `builtin` | boolean | `true` for built-in skills, `false` for user skills |

**Example:**

```bash
curl -H "X-API-Key: your-secret-key" http://127.0.0.1:7777/skills
```

---

### GET `/messages`

Get the message list for a specific session, with optional pagination.

**Query Parameters:**

| Parameter | Type | Required | Description |
|---|---|---|---|
| `session` | string | Yes | Session ID |
| `since` | number | No | Starting index (1-indexed) |

**Response (200 OK):**

```json
[
  {
    "role": "user",
    "content": "Hello!"
  },
  {
    "role": "assistant",
    "content": "Hi there! How can I help you?",
    "reasoning_content": "The user is greeting me...",
    "created": 1705315800,
    "usage": {
      "total_tokens": 50,
      "prompt_tokens": 20,
      "completion_tokens": 30
    }
  },
  {
    "notice": "openai: API key #1 hit rate limit, retrying with the next api key...",
    "created": 1705315810
  },
  {
    "on_complete": true,
    "usage": {
      "total_tokens": 80,
      "prompt_tokens": 50,
      "completion_tokens": 30
    },
    "created": 1705315820
  }
]
```

**Message Object Fields:**

| Field | Type | Description |
|---|---|---|
| `role` | string | Message role: `user` / `assistant` / `tool`. Absent for UI-only messages (see note below) |
| `content` | string | Message content; absent for tool-call-only messages and UI-only messages |
| `reasoning_content` | string | Reasoning content (for thinking models) |
| `images` | array | Image references attached to the message (`{ path, media_type }`); references only — never base64 bytes |
| `tool_calls` | array | Tool calls made by assistant |
| `tool_call_id` | string | Tool call ID (for `tool` role messages) |
| `created` | number | Unix timestamp |
| `notice` | string | UI-only notice text (e.g., API key rotation from provider failover, a `/session-allow` whitelist listing or grant confirmation; the listing is multi-line, one `- title (id)` entry per line); message has no `role` |
| `on_complete` | boolean | UI-only marker set to `true` when a tool-call round finishes (carries that round's `usage`); message has no `role` |
| `usage` | object | Token usage statistics (`total_tokens`, `prompt_tokens`, `completion_tokens`; cache hits may appear under provider-specific fields, e.g. `prompt_tokens_details.cached_tokens` / `prompt_cache_hit_tokens` / `cache_read_input_tokens`) |
| `error` | string | Error message if the request failed |
| `tool_call_state` | string | Tool call execution state |

> **Note:** Each message object contains only its own set fields — unset fields
> are omitted from the JSON, not emitted as `null`.

**Message Filtering:**

The response returns the session's **complete stored history** — messages are
never filtered out by role. However, UI-only messages without a `role` (e.g.
`notice` entries and `on_complete` markers) are kept in history only for
display: they are **never sent to the model**. LLM requests only include
messages with `user` / `assistant` / `tool` roles, plus the injected `system`
prompt.

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 200 | Success |
| 400 | Missing `session` parameter |
| 404 | Session not found |

**Examples:**

```bash
# Get all messages
curl "http://127.0.0.1:7777/messages?session=2024-01-15-10-30-00" \
  -H "X-API-Key: your-secret-key"

# Get messages starting from index 5
curl "http://127.0.0.1:7777/messages?session=2024-01-15-10-30-00&since=5" \
  -H "X-API-Key: your-secret-key"
```

---

### GET `/session/{id}/search`

Search a session's messages for a literal, case-insensitive substring. Only `content` and `reasoning_content` (for thinking models) are searched. The response is intentionally minimal: the total number of matches and their 1-based message indices — call `GET /messages` separately to fetch the actual messages.

**Query Parameters:**

| Parameter | Type | Required | Description |
|---|---|---|---|
| `q` | string | Yes | Search query (literal substring, case-insensitive) |

**Response (200 OK):**

```json
{
  "count": 2,
  "indices": [1, 2]
}
```

**Response Fields:**

| Field | Type | Description |
|---|---|---|
| `count` | number | Total number of matching messages |
| `indices` | array | 1-based positions of the matching messages |

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 200 | Success |
| 400 | Missing or empty `q` parameter |
| 404 | Session not found |

**Example:**

```bash
curl "http://127.0.0.1:7777/session/2024-01-15-10-30-00/search?q=world" \
  -H "X-API-Key: your-secret-key"
```

---

### GET `/logs`

Get the in-memory runtime log lines kept by [logger.nvim](https://github.com/wsdjeg/logger.nvim) (the underlying logging library of chat.nvim). Useful for remote debugging: API errors, provider request failures, integration lifecycle, etc.

**Query Parameters:**

| Parameter | Type | Required | Description |
|---|---|---|---|
| `after` | number | No | Forward cursor: return only the lines after line N in the raw buffer — pass the `next` value of a previous answer to poll incrementally |
| `before` | number | No | Backward cursor: return only the lines before line N in the raw buffer — pass the `prev` value of a previous answer to page towards the top |
| `level` | string | No | Severity filter: `error`, `warn`, `info` or `debug`. Keeps lines with severity >= requested (e.g., `warn` keeps warnings and errors) |
| `name` | string | No | Substring filter on the logger name field (e.g., `chat.nvim`), useful when several plugins share the runtime log |
| `tail` | number | No | Page size: keep only the last N lines of the window, applied last (so it counts filtered lines) |

**Response (200 OK):**

```json
{
  "logs": [
    "[ 21:18:43:123 ] [ Info  ] [    chat.nvim ] http server started on 127.0.0.1:7777",
    "[ 21:19:02:004 ] [ Error ] [    chat.nvim ] request failed: connection refused"
  ],
  "count": 2,
  "total": 120,
  "next": 120,
  "prev": 119
}
```

**Response Fields:**

| Field | Type | Description |
|---|---|---|
| `logs` | string[] | Log lines, each formatted as `[ HH:MM:SS:mmm ] [ Level ] [ name ] message` |
| `count` | number | Number of returned lines (after all filters) |
| `total` | number | Total lines in the raw buffer right now — always the whole buffer, so it answers "how many log lines does the server hold" even when the answer is a single page |
| `next` | number | Cursor for the next newer request — always the raw buffer end, unaffected by `level`, `name` or `tail` |
| `prev` | number | Cursor for the next older page: the raw line number the answer starts at, or `0` when the answer already reaches line 1 (nothing older left) |
| `reset` | boolean | Present only when a cursor pointed past the end of the buffer (log cleared or truncated): the answer starts over from the buffer end |

**Backward paging (scrolling up):**

The first request carries `tail` only: it answers the newest page together with
`total` (every line the server holds) and `prev` (where the previous page
starts). Each further request sends `before=<prev>` and prepends its answer to
what the client already shows. `prev` counts back to `0`, which means line 1 is
on screen — the top of the log:

```text
GET /logs?tail=100              → total=1200, prev=1101   ← newest page + total
GET /logs?before=1101&tail=100  → total=1200, prev=1001
GET /logs?before=1001&tail=100  → total=1200, prev=901
...
GET /logs?before=101&tail=100   → total=1200, prev=0      ← reaches line 1: at the top
```

An empty `logs` with `prev = 0` means the filters (`level`, `name`) dropped
every line of that window and nothing older is left either. Logs keep growing
while a client pages, so a `before` cursor stays valid regardless: `prev` is a
raw line number, and already fetched lines never shift.

**Incremental polling:**

The cursor lives in raw buffer line numbers, never in timestamps or content hashes: log lines carry only `[ HH:MM:SS:mmm ]` with no date, and repeated messages make content matching ambiguous. Filters narrow what is returned but never move the cursor, so a client keeps advancing even when `level` or `name` drops the lines in between:

```text
next = 0
loop:
  GET /logs?after=<next>&level=warn   →   next = response.next
```

An empty answer with the same `next` means nothing new arrived. A `reset: true` answer means the cursor was invalidated (for example `DELETE /logs` ran); whatever it carries is the new backlog.

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 200 | Success (empty `logs` when logger.nvim is unavailable) |
| 400 | Invalid `level` parameter |

**Examples:**

```bash
# All log lines
curl http://127.0.0.1:7777/logs -H "X-API-Key: your-secret-key"

# Warnings and errors only
curl "http://127.0.0.1:7777/logs?level=warn" -H "X-API-Key: your-secret-key"

# Last 50 lines of chat.nvim logs
curl "http://127.0.0.1:7777/logs?name=chat.nvim&tail=50" -H "X-API-Key: your-secret-key"

# Only the lines appended since the previous answer
curl "http://127.0.0.1:7777/logs?after=120" -H "X-API-Key: your-secret-key"

# Newest 100 lines plus the total the server holds (first page when scrolling up)
curl "http://127.0.0.1:7777/logs?tail=100" -H "X-API-Key: your-secret-key"

# The 100 lines before that page (repeat with the prev of each answer)
curl "http://127.0.0.1:7777/logs?before=1101&tail=100" -H "X-API-Key: your-secret-key"
```

---

### DELETE `/logs`

Clear the in-memory runtime log (shared across all plugins using logger.nvim). Any cursor a client holds becomes invalid: its next `GET /logs?after=<next>` (or `before=<prev>`) answers with `reset: true` and the new buffer.

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 204 | Success - log cleared |

**Example:**

```bash
curl -X DELETE http://127.0.0.1:7777/logs -H "X-API-Key: your-secret-key"
```

---

### GET `/usage-stats`

Get per provider/model request and token statistics (see [Usage Statistics](../configuration.md#usage-statistics)). Returns all-time totals by default.

**Query Parameters** (pick one; priority order `since` > `hours` > `days`):

| Parameter | Type | Required | Description |
|---|---|---|---|
| `since` | number | No | Window start as a unix timestamp (window ends now) |
| `hours` | number | No | Window of the last N hours |
| `days` | number | No | Window of the last N days |

Windows under 48 hours merge hourly buckets; longer windows merge daily buckets. The bucket containing the window start is included whole, so a window may overshoot by at most one bucket.

**Response (200 OK):**

```json
{
  "window": "total",
  "stats": {
    "openai": {
      "gpt-4o": {
        "requests": 12,
        "total_tokens": 45000,
        "prompt_tokens": 40000,
        "completion_tokens": 5000,
        "cached_tokens": 15000
      }
    }
  }
}
```

**Response Fields:**

| Field | Type | Description |
|---|---|---|
| `window` | string | Which window was queried: `total`, `since=<ts>`, `hours=N` or `days=N` |
| `stats` | object | `[provider][model]` = record with `requests`, `total_tokens`, `prompt_tokens`, `completion_tokens`, `cached_tokens` |

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 200 | Success |
| 400 | Unrecognized query parameter |

**Examples:**

```bash
# All-time totals
curl http://127.0.0.1:7777/usage-stats -H "X-API-Key: your-secret-key"

# Last 24 hours
curl "http://127.0.0.1:7777/usage-stats?hours=24" -H "X-API-Key: your-secret-key"

# Last 7 days
curl "http://127.0.0.1:7777/usage-stats?days=7" -H "X-API-Key: your-secret-key"

# Since a specific unix timestamp
curl "http://127.0.0.1:7777/usage-stats?since=1700000000" -H "X-API-Key: your-secret-key"
```

---

### DELETE `/usage-stats`

Clear all usage statistics (the `total`, `hourly` and `daily` layers of `{storage_dir}/usage_stats.json`).

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 204 | Success - statistics cleared |

**Example:**

```bash
curl -X DELETE http://127.0.0.1:7777/usage-stats -H "X-API-Key: your-secret-key"
```

---

### GET `/quota`

Get the account meters snapshot of the providers that declare one — either a `usage` endpoint (the `5h 30% · 7d 50%` pill in the prompt window title, with a `1m` entry when the provider also publishes a monthly window) or a `balance` endpoint (the `¥110.00` pill). One endpoint serves both because they share the request rhythm; the two fields stay separate so a client picks a bar or an amount per provider without guessing.

> **This endpoint is a snapshot, not a live counter.** The numbers are fetched in
> the background (`vim.system`), so the **first request cannot return meters**.
> It answers with `refreshing: true` and no `meters` field; poll again a moment
> later. Repeated polling is safe: a 60s TTL and an in-flight guard prevent
> another request per provider.

**Query Parameters:**

| Parameter | Type | Required | Description |
|---|---|---|---|
| `provider` | string | No | Restrict the answer to one provider |
| `refresh` | boolean | No | `refresh=true` skips the TTL and refetches now; still asynchronous, so this response keeps the previous snapshot and only the next poll is faster |

Without `provider`, only providers that declare a meter (a `usage` or a `balance` endpoint) are listed.

**Response (200 OK):**

```json
{
  "providers": {
    "opencode_go": {
      "supported": true,
      "meters": [
        { "label": "5h", "percent": 30 },
        { "label": "7d", "percent": 50 },
        { "label": "1m", "percent": 62 }
      ],
      "label": "5h 30% · 7d 50% · 1m 62%",
      "age_ms": 12400,
      "refreshing": false,
      "failed": false
    },
    "deepseek": {
      "supported": true,
      "balance": {
        "available": true,
        "currency": "CNY",
        "total": "110.00",
        "granted": "10.00",
        "topped_up": "100.00"
      },
      "label": "¥110.00",
      "age_ms": 8000,
      "refreshing": false,
      "failed": false
    },
    "minimax_m_plan": {
      "supported": true,
      "refreshing": true,
      "failed": false
    }
  }
}
```

**Response Fields:**

| Field | Type | Description |
|---|---|---|
| `supported` | boolean | The provider declares a `usage` or a `balance` endpoint. `false` means no meter is available for it - hide the block |
| `meters` | array | Normalised `{ label, percent }` entries. **Absent** (not `null`) when no numbers have been fetched yet |
| `balance` | object | Normalised `{ available, currency, total, granted?, topped_up? }` of a pay-as-you-go account. **Absent** when no amount has been fetched yet. Amounts stay the strings the endpoint wrote (`"110.00"`), and `available: false` is the provider's own "calls are refused" state, forwarded rather than derived from the amount |
| `label` | string | Server-rendered plain text, identical to what the Neovim title shows. The windows win over the balance when a provider declares both |
| `age_ms` | number | Age of the snapshot in milliseconds, for a "fetched 12s ago" hint |
| `refreshing` | boolean | A fetch is currently in flight. Absent `meters` and `balance` plus `refreshing: true` means the first load is still running - poll again |
| `failed` | boolean | The last fetch failed. `meters` / `balance`, when present, is the stale value from the last success |

Fields with no value are omitted rather than sent as `null`.

A provider declaring both kinds answers two independent requests (one per endpoint), so both fields can arrive, and the two caches age separately even though `age_ms` reports the provider's.

An unknown provider name, or one without a meter, is answered with `200` and `{ "supported": false }` - not a `404` - so a client can treat "nothing to show" as one case.

**Examples:**

```bash
# Account state of every provider that declares a meter
curl http://127.0.0.1:7777/quota -H "X-API-Key: your-secret-key"

# Only one provider
curl "http://127.0.0.1:7777/quota?provider=opencode_go" -H "X-API-Key: your-secret-key"

# Force a refetch (still asynchronous - poll once more to see the new value)
curl "http://127.0.0.1:7777/quota?refresh=true" -H "X-API-Key: your-secret-key"
```

---

### POST `/session/new`

Create a new session, optionally specifying the provider and model.

**Request Body** (optional):

```json
{
  "provider": "openai",
  "model": "gpt-4o",
  "reasoning_effort": "high"
}
```

**Parameters:**

| Parameter | Type | Required | Description |
|---|---|---|---|
| `provider` | string | No | Provider to use; must resolve to an existing provider module, otherwise the request fails with `400` |
| `model` | string | No | Model to use; when `provider` is given but `model` is omitted, the provider's first available model is auto-selected |
| `reasoning_effort` | string | No | Reasoning effort for the new session (`low`, `medium`, `high`); an unknown level fails with `400`. Omitted means the config default (`chat.reasoning_effort`) applies. `effort` is accepted as an alias |

**Response (400 Bad Request):**

Returned when `provider` is given but no matching provider module exists. No session is created:

```json
{
  "error": "Unknown provider: openai-typo"
}
```

**Response (200 OK):**

```json
{
  "id": "2024-01-15-10-30-00",
  "title": "",
  "cwd": "/home/user/project",
  "provider": "openai",
  "model": "gpt-4o",
  "reasoning_effort": "high",
  "asr_engine": "",
  "in_progress": false,
  "message_count": 0,
  "last_message": null,
  "usage": {
    "total_tokens": 0,
    "prompt_tokens": 0,
    "completion_tokens": 0,
    "cached_tokens": 0
  }
}
```

**Response Fields:**

| Field | Type | Description |
|---|---|---|
| `id` | string | Newly created session ID |
| `title` | string | Session title (empty for new sessions) |
| `cwd` | string | Current working directory |
| `provider` | string | Provider name |
| `model` | string | Model name |
| `reasoning_effort` | string | Reasoning effort level (`''` = provider default) |
| `asr_engine` | string | ASR engine of this session (`''` = follow `asr.engine`) |
| `in_progress` | boolean | Generation status (false for new sessions) |
| `message_count` | number | Message count (0 for new sessions) |
| `last_message` | null | Last message (null for new sessions) |
| `usage` | object | Token usage (all zeros for new sessions; same structure as `GET /sessions`) |

**Examples:**

```bash
# Create session with default provider/model
curl -X POST http://127.0.0.1:7777/session/new \
  -H "X-API-Key: your-secret-key"

# Create session with custom provider/model
curl -X POST http://127.0.0.1:7777/session/new \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d '{"provider": "openai", "model": "gpt-4o"}'

# Create session with a reasoning effort override
curl -X POST http://127.0.0.1:7777/session/new \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d '{"provider": "openai", "model": "o3", "reasoning_effort": "low"}'
```

---

### DELETE `/session/{id}`

Delete a session.

The deletion is a **soft delete** by default: the session's cache file is
moved from `sessions/` into `sessions-trash/` (see
[Session Trash](../../configuration/#session-trash)), so it can be brought back
with the `/restore` skill. Set `sessions.trash = false` to delete the file for
good.

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 204 | Success - session deleted (moved to the trash by default) |
| 404 | Session not found |
| 409 | Session is in progress, cannot delete |

**Example:**

```bash
curl -X DELETE http://127.0.0.1:7777/session/2024-01-15-10-30-00 \
  -H "X-API-Key: your-secret-key"
```

Because the file is only moved, a delete over HTTP is reversible through the
trash endpoints below.

---

### GET `/trash`

List soft-deleted sessions, newest deletion first.

The response is a bare array, shaped like `GET /sessions`, so a client that
already parses a session list needs no second envelope.

**Response (200 OK):**

```json
[
  {
    "id": "2024-01-15-10-30-00",
    "file": "2024-01-15-10-30-00.json",
    "deleted_at": 1736500000,
    "title": "Refactor the loader",
    "preview": "Can you split storage.lua?",
    "message_count": 12
  }
]
```

**Response Fields:**

| Field | Type | Description |
|---|---|---|
| `id` | string | Session ID; a re-deleted session reports the same id for every snapshot |
| `file` | string | Trash file name; use it to address one snapshot of a session deleted twice (`id~1.json`) |
| `deleted_at` | number | Unix timestamp of the deletion |
| `title` | string\|null | Session title (may be absent for old cache files) |
| `preview` | string\|null | First non-empty line of the conversation |
| `message_count` | number | Number of messages in the trashed snapshot |

> **Note**: the absolute trash file path is deliberately **not** exposed. It
> is a path on the machine running the server; `id` and `file` are enough to
> restore or purge an entry.

**Example:**

```bash
curl http://127.0.0.1:7777/trash -H "X-API-Key: your-secret-key"
```

---

### POST `/trash/{target}/restore`

Restore one deleted session. `{target}` is either a session `id` or one of the
`file` names reported by `GET /trash`.

The session keeps its original id, gains `cwd`/`prompt` defaults when the
trashed payload was missing them, is loaded into memory, and the `deleted_at`
marker is removed — so it appears in `GET /sessions` immediately.

The local chat window is **not** switched to it: this route is meant for remote
clients, and taking over the user's UI is not its job. Use `/restore <id>` in
Neovim for that.

**Path Parameters:**

| Parameter | Description |
|---|---|
| `target` | Session id (`2024-01-15-10-30-00`) or trash file name (`2024-01-15-10-30-00~1.json`); percent-encoding is supported |

**Response (200 OK):**

```json
{ "id": "2024-01-15-10-30-00" }
```

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 200 | Success — session restored, body carries its id |
| 400 | Trash file exists but is unusable (invalid JSON, missing `messages`) |
| 404 | No entry matches `target` |
| 409 | A live session with the same id exists again; delete it first |

**Examples:**

```bash
# Restore by session id
curl -X POST http://127.0.0.1:7777/trash/2024-01-15-10-30-00/restore \
  -H "X-API-Key: your-secret-key"

# Restore a specific snapshot of a session deleted twice
curl -X POST "http://127.0.0.1:7777/trash/2024-01-15-10-30-00~1.json/restore" \
  -H "X-API-Key: your-secret-key"
```

---

### DELETE `/trash/{target}`

Permanently purge one deleted session.

Unlike `DELETE /session/{id}`, this is **not** reversible: the trash file is
unlinked. That is why it lives under a different prefix — a client can never
confuse the two by accident.

**Path Parameters:**

| Parameter | Description |
|---|---|
| `target` | Session id or trash file name (same forms as `/restore`) |

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 204 | Success — trash file removed |
| 400 | The trash file could not be removed |
| 404 | No entry matches `target` |

**Example:**

```bash
curl -X DELETE http://127.0.0.1:7777/trash/2024-01-15-10-30-00.json \
  -H "X-API-Key: your-secret-key"
```

---

### POST `/session/{id}/stop`

Stop generation for a session. Cancels the active LLM streaming request and
any pending async tool calls. If a tool job already exited without delivering
a result (e.g. its callback crashed), the session state is force-released and
a placeholder tool result is appended, so the session becomes usable again
instead of being stuck in `in_progress` forever.

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 204 | Success - generation stopped |
| 404 | Session not found |

**Example:**

```bash
curl -X POST http://127.0.0.1:7777/session/2024-01-15-10-30-00/stop \
  -H "X-API-Key: your-secret-key"
```

---

### POST `/session/{id}/clear`

Clear all messages and usage statistics for a session. The session itself is preserved.

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 204 | Success - session cleared |
| 404 | Session not found |
| 409 | Session is in progress, cannot clear |
| 500 | Failed to clear session |

**Example:**

```bash
curl -X POST http://127.0.0.1:7777/session/2024-01-15-10-30-00/clear \
  -H "X-API-Key: your-secret-key"
```

---

### POST `/session/{id}/retry`

Retry the last user message. Re-sends the last user message to the AI provider.

> **Note**: Only works if the last message is **not** from the `assistant` role.

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 204 | Success - retry initiated |
| 404 | Session not found |
| 409 | Session is in progress, cannot retry |
| 400 | No message to retry (no messages or last is already assistant) |

**Example:**

```bash
curl -X POST http://127.0.0.1:7777/session/2024-01-15-10-30-00/retry \
  -H "X-API-Key: your-secret-key"
```

---

### DELETE `/session/{id}/messages/{index}`

Delete a specific message from a session by its 1-based index.

**Path Parameters:**

| Parameter | Description |
|---|---|
| `id` | Session ID |
| `index` | Message index (1-based) |

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 204 | Success - message deleted |
| 400 | Invalid or out-of-range message index |
| 404 | Session not found |
| 409 | Session is in progress, cannot delete message |

**Example:**

```bash
curl -X DELETE http://127.0.0.1:7777/session/2024-01-15-10-30-00/messages/3 \
  -H "X-API-Key: your-secret-key"
```

---

### PUT `/session/{id}/provider`

Set the provider for a session. When `model` is omitted, the provider's first available model is auto-selected (same behavior as the `/provider` skill in the TUI).

The provider name must resolve to a loadable `chat.providers.<name>` module; an unknown name is rejected with `400` instead of being written into the session. A session that is currently streaming cannot change provider and answers `409`.

**Request Body:**

```json
{
  "provider": "anthropic"
}
```

`model` is optional and takes precedence over auto-selection:

```json
{
  "provider": "anthropic",
  "model": "claude-3-5-sonnet-20241022"
}
```

**Parameters:**

| Parameter | Type | Required | Description |
|---|---|---|---|
| `provider` | string | Yes | Provider name (must exist) |
| `model` | string | No | Model name; defaults to the provider's first available model |

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 204 | Success - provider updated |
| 404 | Session not found |
| 400 | Missing or invalid provider value, or unknown provider module |
| 409 | Session is in progress; provider not changed |

**Example:**

```bash
# Provider only: model auto-selected from the provider's model list
curl -X PUT http://127.0.0.1:7777/session/2024-01-15-10-30-00/provider \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d '{"provider": "anthropic"}'

# Provider + model: explicit model wins
curl -X PUT http://127.0.0.1:7777/session/2024-01-15-10-30-00/provider \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d '{"provider": "anthropic", "model": "claude-3-5-haiku-20241022"}'
```

---

### PUT `/session/{id}/model`

Set the model for a session.

**Request Body:**

```json
{
  "model": "claude-3-5-sonnet-20241022"
}
```

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 204 | Success - model updated |
| 404 | Session not found |
| 400 | Missing or invalid model value |
| 409 | Session is in progress; model not changed |

**Example:**

```bash
curl -X PUT http://127.0.0.1:7777/session/2024-01-15-10-30-00/model \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d '{"model": "claude-3-5-sonnet-20241022"}'
```

---

### PUT `/session/{id}/reasoning`

Set the reasoning effort (thinking depth) for a session — the HTTP equivalent of the `/reasoning` skill.

The value is stored verbatim in the session and each provider decides what to do with it: some forward it as `reasoning_effort`, some ignore it. Only the portable levels `low`, `medium`, `high` are accepted, because a level no provider understands would sit in the session forever while every request silently ignored it.

Clearing works three ways — send JSON `null`, an empty string, or `"off"` / `"none"` / `"default"`. That removes the level so the provider falls back to its own default thinking depth.

**Request Body:**

```json
{
  "reasoning_effort": "high"
}
```

`effort` is accepted as an alias for `reasoning_effort`:

```json
{
  "effort": "low"
}
```

**Parameters:**

| Parameter | Type | Required | Description |
|---|---|---|---|
| `reasoning_effort` | string\|null | Yes | `low`, `medium`, `high`; `null`/`""`/`off` clears it. `effort` is accepted as an alias |

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 204 | Success - reasoning effort stored (or cleared) |
| 404 | Session not found |
| 400 | Invalid JSON body, wrong value type, or an unknown level |
| 409 | Session is in progress; the effort was not changed |

**Example:**

```bash
# Set the thinking depth
curl -X PUT http://127.0.0.1:7777/session/2024-01-15-10-30-00/reasoning \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d '{"reasoning_effort": "high"}'

# Clear it: back to the provider's own default
curl -X PUT http://127.0.0.1:7777/session/2024-01-15-10-30-00/reasoning \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d '{"reasoning_effort": null}'
```

---

### GET `/session/{id}/asr`

Get the ASR engine of a session — the recognizer its uploads use.

**Response (200 OK):**

```json
{
  "asr_engine": "baidu"
}
```

| Field | Type | Description |
|---|---|---|
| `asr_engine` | string | Engine name from `GET /asr`, or `""` when the session follows `asr.engine` |

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 200 | Success |
| 404 | Session not found |

**Example:**

```bash
curl http://127.0.0.1:7777/session/2024-01-15-10-30-00/asr \
  -H "X-API-Key: your-secret-key"
```

---

### PUT `/session/{id}/asr`

Set the ASR engine of a session — the HTTP equivalent of choosing a recognizer in the client's session settings.

The value is validated against the installed engines exactly like `POST /asr?engine=`: the name must match `^[a-z0-9_]+$` and exist in `GET /asr`, otherwise the request answers `400` with the list of available engines. Sending JSON `null`, `""` or omitting `asr_engine` clears it, so the session follows `asr.engine` again.

There is no `409` here on purpose: the ASR engine only selects the recognizer when audio is uploaded, it never touches an in-flight generation request, so a session that is currently generating may change it.

**Request Body:**

```json
{
  "asr_engine": "baidu"
}
```

**Parameters:**

| Parameter | Type | Required | Description |
|---|---|---|---|
| `asr_engine` | string\|null | No | Engine name from `GET /asr`; `null`/`""`/omitted clears it (back to `asr.engine`) |

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 204 | Success - engine stored (or cleared) |
| 400 | Invalid JSON body, wrong value type, or an unknown engine |
| 404 | Session not found |

**Example:**

```bash
# Pin the session to Baidu
curl -X PUT http://127.0.0.1:7777/session/2024-01-15-10-30-00/asr \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d '{"asr_engine": "baidu"}'

# Clear it: follow asr.engine again
curl -X PUT http://127.0.0.1:7777/session/2024-01-15-10-30-00/asr \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d '{"asr_engine": null}'
```

---

### PUT `/session/{id}/cwd`

Set the working directory for a session.

**Request Body:**

```json
{
  "cwd": "/path/to/project"
}
```

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 204 | Success - working directory updated |
| 404 | Session not found |
| 400 | Missing or invalid cwd value |

**Example:**

```bash
curl -X PUT http://127.0.0.1:7777/session/2024-01-15-10-30-00/cwd \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d '{"cwd": "/home/user/new-project"}'
```

---

### PUT `/session/{id}/pin`

Set the pin status for a session.

**Request Body:**

```json
{
  "pin": true
}
```

**Parameters:**

| Parameter | Type | Description |
|---|---|---|
| `pin` | boolean | Pin status (`true` = pinned, `false` = unpinned) |

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 204 | Success - pin status updated |
| 404 | Session not found |
| 400 | Missing or invalid pin value |

**Examples:**

```bash
# Pin a session
curl -X PUT http://127.0.0.1:7777/session/2024-01-15-10-30-00/pin \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d '{"pin": true}'

# Unpin a session
curl -X PUT http://127.0.0.1:7777/session/2024-01-15-10-30-00/pin \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d '{"pin": false}'
```

---

### PUT `/session/{id}/title`

Set a custom title for a session.

This endpoint is the **only** way a remote caller learns whether the rename
worked. The `/title` skill stays silent for HTTP callers (a desktop popup is
invisible to them) and never appends a message to the session, so the verdict
travels in this response's status code. The fire-and-forget `POST /` path only
acknowledges that `/title ...` was queued (204) — send the title here when you
need the result.

**Request Body:**

```json
{
  "title": "My custom title"
}
```

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 204 | Success - title updated |
| 404 | Session not found |
| 400 | Missing or invalid title value |
| 409 | Title not changed (the session disappeared while writing) |

**Example:**

```bash
curl -X PUT http://127.0.0.1:7777/session/2024-01-15-10-30-00/title \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d '{"title": "Debugging Lua plugin"}'
```

---

### GET `/session/{id}/upload-dir`

Get the upload directory for a session. When set, file uploads via `POST /session/{id}/upload` will be written to this directory instead of the session's `cwd`. Returns `null` if not set (uploads use `cwd`).

**Path Parameters:**

| Parameter | Description |
|---|---|
| `id` | Session ID |

**Response (200 OK):**

```json
{
  "upload_dir": "/home/user/uploads"
}
```

When not set:

```json
{
  "upload_dir": null
}
```

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 200 | Success |
| 404 | Session not found |

**Example:**

```bash
curl http://127.0.0.1:7777/session/2024-01-15-10-30-00/upload-dir \
  -H "X-API-Key: your-secret-key"
```

---

### PUT `/session/{id}/upload-dir`

Set the upload directory for a session. Subsequent uploads will write files to this directory. Pass `null` or empty string to reset (uploads will use `cwd`).

**Path Parameters:**

| Parameter | Description |
|---|---|
| `id` | Session ID |

**Request Body:**

```json
{
  "upload_dir": "/home/user/uploads"
}
```

To reset to default (use `cwd`):

```json
{
  "upload_dir": null
}
```

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 204 | Success - no content |
| 400 | Invalid upload_dir or directory does not exist |
| 404 | Session not found |

**Examples:**

```bash
# Set upload directory
curl -X PUT http://127.0.0.1:7777/session/2024-01-15-10-30-00/upload-dir \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d '{"upload_dir": "/home/user/uploads"}'

# Reset to use cwd
curl -X PUT http://127.0.0.1:7777/session/2024-01-15-10-30-00/upload-dir \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d '{"upload_dir": null}'
```

---


### POST `/session/{id}/upload`

Upload a file to the session's upload directory (`cwd`). The raw request body is written directly to the file — **binary-safe**, no base64 encoding required.

**Path Parameters:**

| Parameter | Description |
|---|---|
| `id` | Session ID |

**Query Parameters:**

| Parameter | Type | Required | Description |
|---|---|---|---|
| `path` | string | Yes* | Relative path within upload directory or `cwd` (e.g., `images/photo.png`) |

*Alternatively, the path can be specified via the `X-Filename` header.

**Request:**

The request body is the raw file content. Set `Content-Type` appropriately (e.g., `image/png`), though it is not validated — the body is written as-is.

**Security:**

- Path must be **relative** (no absolute paths like `/etc/passwd` or `C:\...`)
- Path traversal (`..`) is **rejected**
- The resolved full path must be within the session's upload directory (or `cwd` if not set)
- Parent directories are created automatically

**Response (200 OK):**

```json
{
  "path": "images/photo.png",
  "full_path": "/home/user/project/images/photo.png",
  "size": 102400
}
```

**Response Fields:**

| Field | Type | Description |
|---|---|---|
| `path` | string | Relative path as provided |
| `full_path` | string | Absolute path where the file was written |
| `size` | number | File size in bytes |

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 200 | Success - file uploaded |
| 400 | Missing file path |
| 403 | Path traversal or absolute path rejected |
| 404 | Session not found |
| 500 | Failed to write file |

**Examples:**

```bash
# Upload with ?path= query parameter
curl -X POST "http://127.0.0.1:7777/session/2024-01-15-10-30-00/upload?path=images/photo.png" \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: image/png" \
  --data-binary @photo.png

# Upload with X-Filename header
curl -X POST http://127.0.0.1:7777/session/2024-01-15-10-30-00/upload \
  -H "X-API-Key: your-secret-key" \
  -H "X-Filename: assets/logo.svg" \
  -H "Content-Type: image/svg+xml" \
  --data-binary @logo.svg

# Upload to nested directory (auto-created)
curl -X POST "http://127.0.0.1:7777/session/2024-01-15-10-30-00/upload?path=docs/img/diagram.png" \
  -H "X-API-Key: your-secret-key" \
  --data-binary @diagram.png
```

---

### GET `/session/{id}/file`

Download a file that was previously uploaded to the session with [`POST /session/{id}/upload`](#post-sessionidupload). The body is the raw file content — no base64 — so a client can render images referenced by `GET /messages` (`{ path, media_type }`) as thumbnails.

**Path Parameters:**

| Parameter | Description |
|---|---|
| `id` | Session ID |

**Query Parameters:**

| Parameter | Type | Required | Description |
|---|---|---|---|
| `path` | string | Yes | Relative path of the uploaded file (the `path` reported by `GET /messages` and `POST /upload`) |

**Response (200 OK):**

The raw file bytes, with `Content-Type` picked from the extension (`png` → `image/png`, `jpg`/`jpeg` → `image/jpeg`, `webp` → `image/webp`, `gif` → `image/gif`, anything else → `application/octet-stream`), a `Content-Length`, and:

```
ETag: "<mtime>-<size>"
Last-Modified: <RFC 1123 mtime>
```

Both change when the file is replaced, so a client can use the ETag as a cache key and skip re-downloading an unchanged picture. No `Cache-Control` is sent: the response is authenticated private content, so the client's own cache policy decides how long to keep it.

**Security:** the path goes through the same gate as the upload — it must be relative, must not contain `..`, and must resolve inside the session's upload directory (or `cwd` when none is set) *and* inside `allowed_path` (which rejects `.git`).

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 200 | Success - raw file body |
| 400 | Missing `path` query parameter |
| 401 | Invalid or missing API key |
| 403 | Path traversal, absolute path, or path outside the upload directory / `allowed_path` / inside `.git` |
| 404 | Session not found, or the file does not exist |
| 413 | File exceeds `image.max_bytes`. Same limit the upload side enforces |

**Example:**

```bash
curl http://127.0.0.1:7777/session/2024-01-15-10-30-00/file?path=images/photo.png \
  -H "X-API-Key: your-secret-key" \
  -o photo.png
```

---

### GET `/asr`

List the installed ASR engines with their availability, plus the limits a client needs to build a recorder UI.

The list is the same one `POST /asr` builds its `503` from (`chat.asr.engines()`): one entry per file under `lua/chat/asr/`, sorted by name.

**Response (200 OK):**

```json
{
  "engines": [
    { "name": "deepseek", "display_name": "DeepSeek", "available": true, "is_default": true },
    { "name": "qwen", "display_name": "Qwen ASR", "available": false,
      "reason": "no DashScope api key is configured (set api_key.qwen)" },
    { "name": "baidu", "display_name": "Baidu ASR", "available": true }
  ],
  "default": "deepseek",
  "engine_override": true,
  "max_bytes": 26214400,
  "default_language": "zh"
}
```

| Field | Type | Description |
|---|---|---|
| `engines` | array | One entry per installed engine (see below) |
| `default` | string | `asr.engine`, the engine used when a request names none (`''` when no engine is configured) |
| `engine_override` | boolean | Capability flag: `true` means this server honours `POST /asr?engine=`. Key a picker on this field instead of guessing from a version |
| `max_bytes` | number | `asr.max_bytes`, the ceiling above which `POST /asr` answers `413` |
| `default_language` | string | `asr.language`, the language used when a request carries no `?language=` |

**`engines[]` Fields:**

| Field | Type | Description |
|---|---|---|
| `name` | string | Engine name — the value `asr.engine` takes, and what `?engine=` and `asr_engine` accept |
| `display_name` | string | Label for the picker (`DeepSeek`, `Qwen ASR`, `Baidu ASR`, …) |
| `available` | boolean | Whether this engine would serve a request right now |
| `reason` | string\|null | Why it is not available — the text the `503` body would carry. JSON `null` when `available` is `true` |
| `is_default` | boolean | `true` for the engine named by `asr.engine` |

`asr.model` is **not** exposed: for `whisper_cpp` a model is a file path on the server, and handing that to a caller would turn the field into an arbitrary-file-read. A client chooses the engine, never the model.

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 200 | Success |
| 401 | Invalid or missing API key |

**Example:**

```bash
curl http://127.0.0.1:7777/asr -H "X-API-Key: your-secret-key"
```

---

### POST `/asr`

Transcribe audio to text using a speech recognition engine (see [Speech Recognition Configuration](../configuration/#speech-recognition-configuration)). The engine is `?engine=` when the request names one, else `asr.engine`.

The request body is the audio itself — **binary-safe, not JSON and not base64**. The endpoint answers once with the final transcript; it does not stream, so a client should allow a generous read timeout (a long sentence can take tens of seconds).

**Request Headers:**

| Header | Value |
|---|---|
| `X-API-Key` | `http.api_key` (same as every other endpoint) |
| `Content-Type` | `audio/wav` (also accepted: `audio/x-wav`, `audio/wave`, `audio/vnd.wave`, `audio/x-pn-wav`) |

Audio format: **WAV, 16 kHz / mono / 16-bit PCM** (the canonical 44-byte RIFF header). The RIFF/WAVE container is parsed before the file is handed to the engine, so a body that is not a WAV answers `400`; extra chunks (e.g. `LIST`/`fact` written by some recorders) are walked over and accepted.

**Query Parameters:**

| Parameter | Type | Required | Description |
|---|---|---|---|
| `engine` | string | No | Engine name from `GET /asr`, e.g. `baidu`. Omitted or empty follows `asr.engine`. Must match `^[a-z0-9_]+$` **and** be one of the installed engines, otherwise `400` with the list of what exists. The name is only used to look the engine up — `asr.engines.<name>` (argv, endpoints, credentials) still comes from the server's own config |
| `language` | string | No | Pinned language, e.g. `zh` or `en`. Overrides `asr.language`; omitted means the configured default, and `''` leaves the choice to the engine. Must look like a language tag (`[A-Za-z][A-Za-z0-9_-]*`) |
| `path` | string | No | File name hint for the temp file and the log line, e.g. `voice.wav`. Only the base name is used — it never addresses a path on the server |

How `?engine=` resolves:

1. `?engine=<name>` when present and non-empty — validated against the installed engines, so a typo answers `400` instead of a confusing `503`.
2. Otherwise `asr.engine` from the server config.
3. No engine at all → `503` naming the setting to fix.

The engine name travels no further than a table key into the engines already installed: it is never a path, never part of an argv, and `asr.engines.<name>` stays server-side.

**Response (200 OK):**

```json
{
  "text": "识别文本",
  "language": "zh",
  "duration_ms": 1234,
  "engine": "baidu"
}
```

| Field | Type | Description |
|---|---|---|
| `text` | string | The transcript, trimmed. Empty string `""` when the audio holds no speech — a silent recording is still a `200`, never a `204` |
| `language` | string | The language that was used (the `?language=` value, else `asr.language`, else what the engine reported) |
| `duration_ms` | integer | Length of the audio, computed from the WAV header (`data` size ÷ byte rate) |
| `engine` | string | The engine that actually answered: the `?engine=` value, else `asr.engine` |

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 200 | Success — `{ text, language, duration_ms, engine }` |
| 400 | Empty request body, audio that is not a parseable WAV, an invalid `language` parameter, or an unknown `engine` |
| 401 | Invalid or missing API key |
| 413 | Audio exceeds `asr.max_bytes` (default 25 MB) |
| 415 | Unsupported `Content-Type` — anything that is not a WAV media type |
| 503 | No speech recognition engine available: none configured, engine unknown (as `asr.engine`), engine not ready, or the engine failed. The `error` string names the setting to fix and is meant to be shown to the user as-is |

The rejection order is fixed, so a caller's own mistake is always reported before "the server is not ready": `413` (too large) → `400` (empty body) → `415` (wrong Content-Type) → `400` (not a WAV) → `400` (`language` / `engine`) → `503` (engine availability).

When `?engine=` names an engine that is installed but not configured, the `503` carries that engine's own reason (`availability`), so a client can show it verbatim without guessing which engine failed.

A client that wants to fall back to local recognition can key on the status: `404` means an older server without this endpoint, `503` means the server has one but cannot serve it right now.

**Examples:**

```bash
# Transcribe a 16 kHz mono WAV file
curl -X POST "http://127.0.0.1:7777/asr?language=zh" \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: audio/wav" \
  --data-binary @voice.wav

# Pick a specific engine for this request
curl -X POST "http://127.0.0.1:7777/asr?engine=baidu&language=zh" \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: audio/wav" \
  --data-binary @voice.wav

# Record-then-send: one request, no polling
curl -s -X POST "http://127.0.0.1:7777/asr" \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: audio/wav" \
  --data-binary @voice.wav \
  --max-time 120
```

---

### GET `/session/{id}/bridge`

List all integrations bridged to a session.

**Response (200 OK):**

```json
{
  "bridges": ["discord", "lark"]
}
```

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 200 | Success |
| 404 | Session not found |

**Example:**

```bash
curl http://127.0.0.1:7777/session/2024-01-15-10-30-00/bridge \
  -H "X-API-Key: your-secret-key"
```

---

### PUT `/session/{id}/bridge/{platform}`

Bridge an integration platform to a session. Once bridged, the integration will receive AI responses for this session.

**Path Parameters:**

| Parameter | Description |
|---|---|
| `id` | Session ID |
| `platform` | Integration platform name |

**Available Platforms:** `discord`, `dingtalk`, `lark`, `slack`, `telegram`, `wecom`, `weixin`

**Response (200 OK):**

```json
{
  "session": "2024-01-15-10-30-00",
  "bridge": "discord"
}
```

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 200 | Success - integration bridged |
| 400 | Unknown integration platform (response includes `available` list) |
| 400 | No session to bridge (`{"error": "No session to bridge"}`) |
| 404 | Session not found |

A bridge covers every chat that platform addresses: binding a session drops
whatever the platform pointed at before, so a per-chat binding can never
outlive the session it was created under.

**Example:**

```bash
curl -X PUT http://127.0.0.1:7777/session/2024-01-15-10-30-00/bridge/discord \
  -H "X-API-Key: your-secret-key"
```

---

### DELETE `/session/{id}/bridge/{platform}`

Unbridge a specific integration from a session.

Both levels are cleared: the platform-level binding and every per-chat binding
pointing at this session. After `204` the integration really stops replying to
that session, instead of only disappearing from `GET /bridge`.

**Path Parameters:**

| Parameter | Description |
|---|---|
| `id` | Session ID |
| `platform` | Integration platform name |

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 204 | Success - integration unbridged |
| 400 | Unknown integration platform (response includes `available` list) |
| 404 | Session not found, or integration not bound to this session |

**Example:**

```bash
curl -X DELETE http://127.0.0.1:7777/session/2024-01-15-10-30-00/bridge/discord \
  -H "X-API-Key: your-secret-key"
```

---

### DELETE `/session/{id}/bridge`

Unbridge **all** integrations from a session.

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 204 | Success - all integrations unbridged |
| 404 | Session not found |

**Example:**

```bash
curl -X DELETE http://127.0.0.1:7777/session/2024-01-15-10-30-00/bridge \
  -H "X-API-Key: your-secret-key"
```

---

### GET `/stream`

Subscribe to a **Server-Sent Events** stream of the replies that chat.nvim is
currently generating.

This is not the provider stream. It publishes chat.nvim's own state: the
assistant output of every `in_progress` session that has **not been appended to
the session history yet**. A client (e.g. [Nova](../index/#example-nova)) keeps
one connection open instead of polling `GET /sessions` and `GET /sessions/{id}/raw`
while a reply is being produced.

**Query Parameters:**

| Parameter | Type | Required | Description |
|---|---|---|---|
| `session` | string | No | Narrow the stream to a single session |

**Response (200 OK):**

```
Content-Type: text/event-stream; charset=utf-8
Transfer-Encoding: chunked
Cache-Control: no-cache
Connection: keep-alive
```

The body is HTTP/1.1 chunked and stays open. Frames:

| Event | Payload | Meaning |
|---|---|---|
| `retry` | bare SSE comment `retry: 3000` | Reconnect delay in milliseconds, sent first |
| `snapshot` | `{"sessions":[{...}]}` | Full partial state on subscribe, so a client that connects mid-generation renders the text already produced |
| `delta` | `{"session":..,"content":".."}` or `{"session":..,"reasoning_content":".."}` | Append the fragment to the client-side buffer. One frame per stream chunk |
| `tool_call` | `{"session":..,"index":N,"name":"..","arguments_delta":".."}` | A tool call is being streamed; `arguments_delta` accumulates like `delta` |
| `partial` | `{"session":..,"finish_reason":"length","content_length":N,...}` | The reply was truncated by `max_tokens` and a continuation request resumes it: **keep the buffer**, more deltas follow |
| `done` | `{"session":..,"complete":true,"content":"..",...}` | The reply finished and was **persisted**: drop the local buffer and render from the history |
| `done` (aborted) | `{"session":..,"complete":false,"aborted":true,"error":".."}` | The request was stopped, the connection failed, the job died, or the request never started (e.g. no api key): the partial text is discarded, **drop the local buffer**. `error` is present when the turn ended with a reason worth showing |

A request that never starts (a missing `api_key` for the session's provider, an
unknown provider, a failure inside the provider) still ends the turn: an error
message lands in the session history — visible in `GET /messages` and in the
chat window — and subscribers get a `done` frame carrying that reason in
`error`. Without it the client would wait forever, since no reply and no `done`
would ever arrive.


`snapshot` entries carry `session`, `provider`, `model`, `reasoning_effort`,
`cwd`, `content`, `reasoning_content`, `tool_calls` and `in_progress`. `content`
is the whole partial text, including a not-yet-finished auto-continuation
fragment, so a client can replace its local copy with the snapshot verbatim.

`tool_calls` is the accumulated state of a **tool round in progress**:

| Field | Type | Description |
|---|---|---|
| `index` | number | Provider's own index (OpenAI starts at 0, Anthropic at 1) |
| `id` | string | Tool call ID, matching the ids used later in the history |
| `type` | string | Call type, normally `function` |
| `name` | string | Tool name |
| `arguments` | string | Raw JSON arguments accumulated so far |

`tool_call` events are incremental, so a client that subscribes in the middle of
a tool round cannot rebuild the fragments already streamed — this is where it
gets them, and they line up with the `index` of the deltas that follow.
`arguments` may still be **incomplete**: it is the concatenation of the
fragments received so far, exactly like the deltas it was assembled from. It
becomes valid JSON only once the round ends and the assistant message is
persisted. The array is empty when no tool round is running.

A `: keep-alive` comment is sent periodically (see `http.sse.keepalive`). It
exists because the server stops reading a handled request, making a write the
only way to notice a subscriber that vanished while idle.

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 200 | Success - stream opened |
| 401 | Invalid or missing API key |
| 503 | Streaming disabled (`http.sse.enable = false`) or the subscriber limit is reached |

**Example:**

```bash
curl -N -H "X-API-Key: your-secret-key" http://127.0.0.1:7777/stream
```

```
retry: 3000

event: snapshot
data: {"sessions":[{"session":"2024-01-15-10-30-00","provider":"openai","model":"gpt-4o","cwd":"/home/user/project","content":"I'd be happy","reasoning_content":"","tool_calls":[],"in_progress":true}]}

event: delta
data: {"session":"2024-01-15-10-30-00","content":" to help you"}

event: done
data: {"session":"2024-01-15-10-30-00","complete":true,"finish_reason":"stop","content":"I'd be happy to help you ...","reasoning_content":"","tool_calls":0}
```

A subscriber that connects while a tool round is streaming gets the
accumulated fragments in the snapshot, then the following deltas:

```
event: snapshot
data: {"sessions":[{"session":"2024-01-15-10-30-00","provider":"openai","model":"gpt-4o","cwd":"/home/user/project","content":"","reasoning_content":"","tool_calls":[{"index":0,"id":"call_abc","type":"function","name":"read_file","arguments":"{\"path\":\"README"}],"in_progress":true}]}

event: tool_call
data: {"session":"2024-01-15-10-30-00","index":0,"arguments_delta":".md\"}"}
```

---

### GET `/sessions/{id}/stream`

Same stream as `GET /stream`, scoped to one session. Equivalent to
`GET /stream?session={id}`, but answers `404` for an unknown session.

**Path Parameters:**

| Parameter | Description |
|---|---|
| `id` | Session ID |

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 200 | Success - stream opened |
| 404 | Session not found |
| 503 | Streaming disabled or the subscriber limit is reached |

**Example:**

```bash
curl -N -H "X-API-Key: your-secret-key" \
  http://127.0.0.1:7777/sessions/2024-01-15-10-30-00/stream
```

---

### GET `/session`

Get an HTML preview of a session (**no authentication required**, accessible directly from a browser).

Only the newest page of the conversation is rendered — `preview.page_size`
messages, default `20` — and the page carries a control for the rest, so a long
session opens instantly instead of formatting thousands of messages at once.

**Query Parameters:**

| Parameter | Type | Required | Description |
|---|---|---|---|
| `id` | string | Yes | Session ID |
| `before` | integer | No | 1-based message index; returns the page that ends just before it as a bare HTML fragment (the older-page request the page's "load earlier messages" control makes) |
| `limit` | integer | No | Messages in this page, overriding `preview.page_size`. `0` renders the whole session |

**Response Headers (when `before` is given):**

| Header | Description |
|---|---|
| `X-Preview-Before` | The `before` value the next request has to pass. `1` (or less) means the beginning of the session has been reached |

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 200 | Success - returns HTML content |
| 400 | Missing `id` parameter |
| 404 | Session not found |

**Examples:**

```bash
# Command line
curl "http://127.0.0.1:7777/session?id=2024-01-15-10-30-00"

# Whole session in one document
curl "http://127.0.0.1:7777/session?id=2024-01-15-10-30-00&limit=0"

# The page of 20 messages before index 41 (HTML fragment)
curl -D - "http://127.0.0.1:7777/session?id=2024-01-15-10-30-00&before=41&limit=20"

# Browser
# http://127.0.0.1:7777/session?id=2024-01-15-10-30-00
```

---

### GET `/weixin/login/status`

Poll WeChat login status. The first call auto-starts the login flow (fetches QR code + begins polling). Subsequent calls return the current login state.

If valid credentials already exist (user is logged in), returns `connected` immediately without starting a new login flow.

**Login Flow States:**

```
init → wait → scaned → confirmed (success)
                  ↘ expired (auto-refresh, up to 3 times)

connected (credentials valid, no login flow needed)
```

**Response - Already logged in (connected):**

```json
{
  "status": "connected",
  "message": "✅ 微信已登录",
  "account_id": "bot_id_here",
  "is_running": true
}
```

**Response - Initial call (auto-starts login):**

```json
{
  "status": "init",
  "message": "Login flow started, poll again for QR code"
}
```

**Response - Waiting for scan:**

```json
{
  "status": "wait",
  "qrcode_url": "https://...",
  "session_key": "12345678901234",
  "started_at": 1691500000000,
  "is_fresh": true
}
```

**Response - Scanned, awaiting confirmation:**

```json
{
  "status": "scaned",
  "qrcode_url": "https://...",
  "is_fresh": true
}
```

**Response - Login confirmed (credentials auto-saved):**

```json
{
  "status": "confirmed",
  "qrcode_url": "https://...",
  "is_fresh": true,
  "bot_token": "token_here",
  "account_id": "bot_id_here",
  "base_url": "https://...",
  "user_id": "user_id_here",
  "message": "✅ 微信登录成功！"
}
```

**Response - Expired/timeout:**

```json
{
  "status": "expired",
  "is_fresh": false
}
```

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 200 | Success - returns current login state |
| 500 | Failed to start login flow |

**Client Integration Example:**

```bash
# Poll login status (auto-starts on first call)
while true; do
  resp=$(curl -s http://127.0.0.1:7777/weixin/login/status \
    -H "X-API-Key: your-secret-key")
  status=$(echo "$resp" | jq -r '.status')

  case "$status" in
    init)    echo "Login starting..." ;;
    wait)    echo "Waiting for scan..."; echo "$resp" | jq -r '.qrcode_url' ;;
    scaned)  echo "Scanned, awaiting confirmation..." ;;
    confirmed)
      echo "Login confirmed!"
      echo "$resp" | jq '.bot_token, .account_id'
      break ;;
    connected)
      echo "Already logged in!"
      echo "$resp" | jq '.account_id'
      break ;;
    expired) echo "Login expired, retrying..." ;;
  esac

  sleep 2
done
```

---

### DELETE `/weixin/credentials`

Logout from WeChat. Stops long-polling, clears all stored credentials, state, and login flow data. After logout, the client must re-login via `GET /weixin/login/status` to reconnect.

**What this does:**

1. Stops the polling timer and safety timer
2. Clears the state file (`{storage_dir}/integration/weixin.json`) — removes bot token, sync cursor, context tokens, typing tickets
3. Clears live API credentials from memory
4. Clears any in-progress login flow state (QR code polling)

**Response:**

```json
{
  "status": "logged_out",
  "message": "✅ 微信已退出登录",
  "had_credentials": true
}
```

| Field | Type | Description |
|---|---|---|
| `status` | string | Always `"logged_out"` |
| `message` | string | Human-readable message |
| `had_credentials` | boolean | Whether credentials existed before logout |

**Example:**

```bash
# Logout
curl -X DELETE http://127.0.0.1:7777/weixin/credentials \
  -H "X-API-Key: your-secret-key"
```

---

### GET `/lark/login/status`

Poll the Lark (Feishu) **user authorization** status. The first call starts the flow (builds the consent URL), later calls return its current state.

This is the HTTP counterpart of `:Chat lark auth`. Consent happens on the Feishu site, so the flow hands back an `authorize_url` instead of a QR image: the user opens it, consents, and the client submits the `code` from the redirect through `POST /lark/login/code`.

If a user authorization is already stored, the answer is `connected` and no flow starts.

**Login Flow States:**

```
wait → exchanging → confirmed (success)
               ↘ failed (retryable: the next status poll starts a new flow)

connected (a user token is already stored, no flow needed)
config_error (integrations.lark.app_id is missing)
```

**Response - Already authorized (connected):**

```json
{
  "status": "connected",
  "message": "✅ Lark 用户授权已存在",
  "has_access_token": true,
  "expires_in": 6900,
  "refresh_expires_in": 2591963,
  "scope": "bitable:app offline_access",
  "path": "/home/user/.local/share/nvim/chat/integration/lark_user.json"
}
```

**Response - Flow started / still waiting:**

```json
{
  "status": "wait",
  "authorize_url": "https://accounts.feishu.cn/open-apis/authen/v1/authorize?client_id=cli_x&redirect_uri=...&scope=...&response_type=code",
  "scope": "bitable:app offline_access",
  "redirect_uri": "https://localhost/callback",
  "started_at": 1691500000000,
  "is_fresh": true
}
```

**Response - Code submitted, token request in flight:**

```json
{
  "status": "exchanging",
  "authorize_url": "https://...",
  "is_fresh": true
}
```

**Response - Authorization stored:**

```json
{
  "status": "confirmed",
  "authorize_url": "https://...",
  "is_fresh": true
}
```

**Response - Exchange failed:**

```json
{
  "status": "failed",
  "error": "Feishu API error 20078: code is invalid (log_id: log-9)"
}
```

**Response - App credentials missing:**

```json
{
  "status": "config_error",
  "error": "lark app_id is not configured"
}
```

The flow expires after 5 minutes (`is_fresh` turns `false`): the next status poll starts a new one, so a client that was closed mid-consent does not come back to a dead URL.

**Response Status Codes:**

| Status Code | Description |
|---|---|
| 200 | Success - returns the current login state |

---

### POST `/lark/login/code`

Submit the authorization code copied from the Feishu redirect. Accepts a bare code or the whole pasted redirect URL (the `code=` parameter is extracted).

**Request Body:**

```json
{
  "code": "abc123",
  "redirect_uri": "https://localhost/callback"
}
```

| Field | Type | Required | Description |
|---|---|---|---|
| `code` | string | yes | The authorization code, or the full redirect URL |
| `redirect_uri` | string | no | Overrides `integrations.lark.user.redirect_uri`; only needed when the flow was started with a different one |

**Response (202):**

```json
{
  "status": "exchanging",
  "message": "Code received, poll /lark/login/status for the result"
}
```

The token request runs in the background — read the outcome from the next `GET /lark/login/status`. A request that cannot be started at all (missing app credentials, `curl` unavailable) answers `400` with the reason instead.

| Status Code | Description |
|---|---|
| 202 | Code accepted, the exchange is in flight |
| 400 | Invalid JSON, missing `code`, or the exchange could not be started |

**Client Integration Example:**

```bash
# 1. Start the flow and read the consent URL
resp=$(curl -s http://127.0.0.1:7777/lark/login/status \
  -H "X-API-Key: your-secret-key")
echo "$resp" | jq -r '.authorize_url'

# 2. After the user consents and copies the code:
curl -s -X POST http://127.0.0.1:7777/lark/login/code \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d '{"code": "abc123"}'

# 3. Poll until the flow settles
while true; do
  status=$(curl -s http://127.0.0.1:7777/lark/login/status \
    -H "X-API-Key: your-secret-key" | jq -r '.status')
  case "$status" in
    connected|confirmed) echo "Authorized"; break ;;
    failed) echo "Failed"; break ;;
    *) sleep 1 ;;
  esac
done
```

---

### DELETE `/lark/credentials`

Forget the stored Lark **user authorization** (`{storage_dir}/integration/lark_user.json`). The bot itself keeps working: its `tenant_access_token` comes from `app_id` / `app_secret` in the config and is untouched. Only the "speak as yourself" identity used by `bitable(identity="user")` and the other Lark tools is dropped.

**What this does:**

1. Removes the token file
2. Drops the in-memory token cache and the in-flight refresh queue
3. Clears any pending login flow state

**Response:**

```json
{
  "status": "logged_out",
  "message": "✅ 飞书用户授权已清除",
  "had_credentials": true
}
```

| Field | Type | Description |
|---|---|---|
| `status` | string | Always `"logged_out"` |
| `message` | string | Human-readable message |
| `had_credentials` | boolean | Whether an authorization existed before logout |

The client must re-authorize via `GET /lark/login/status`.

**Example:**

```bash
curl -X DELETE http://127.0.0.1:7777/lark/credentials \
  -H "X-API-Key: your-secret-key"
```

---

## Message Queue System

Messages pushed via `POST /` enter an internal queue with intelligent delivery:

```
External App
    │
    ▼
POST / ──► Message Queue
                │
                ├─ Session idle? ──► Deliver immediately (vim.schedule)
                │
                └─ Session busy? ──► Start timer (5s poll)
                                        │
                                        ├─ Session becomes idle ──► Deliver
                                        └─ Still busy ──► Keep polling
```

**How it works:**

1. Messages are immediately queued upon receipt
2. If the session is idle (`in_progress` is false), the message is delivered instantly via `vim.schedule` — no timer delay
3. If the session is busy, a timer starts polling every 5 seconds
4. When the session becomes idle, queued messages are delivered in FIFO order
5. Once all messages are delivered, the timer stops automatically
6. If delivery fails (e.g., session doesn't enter `in_progress`), the message is retried up to 3 times before being dropped

This ensures messages are never lost and are delivered in the order they were sent, with minimal latency for idle sessions.

---

## Common Response Status Codes

These status codes apply across all endpoints:

| Status Code | Description |
|---|---|
| 200 | Success - returns JSON data |
| 204 | Success - no content returned |
| 400 | Bad request (JSON parse error, missing parameters, etc.) |
| 401 | Invalid or missing API key |
| 404 | Resource not found or wrong method/path |
| 415 | Unsupported `Content-Type` (`POST /asr` only accepts a WAV media type) |

Error responses carry a JSON body, so clients can tell a rejection apart from a dropped connection:

```json
{"error": "Unauthorized"}
```

For debugging, the server logs each request/response pair (`[http] METHOD /path -> status`) at debug level, and warns on 401 rejections and connections that time out without a complete request. Retrieve them via the `GET /logs` endpoint.

---

## Usage Examples

### curl

```bash
# Send message
curl -X POST http://127.0.0.1:7777/ \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d '{"session": "2024-01-15-10-30-00", "content": "Hello from curl!"}'

# List sessions
curl -H "X-API-Key: your-secret-key" http://127.0.0.1:7777/sessions

# List providers
curl -H "X-API-Key: your-secret-key" http://127.0.0.1:7777/providers

# Create new session
curl -X POST http://127.0.0.1:7777/session/new \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d '{"provider": "openai", "model": "gpt-4o"}'

# Set provider (model auto-selected from the provider's model list)
curl -X PUT http://127.0.0.1:7777/session/2024-01-15-10-30-00/provider \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d '{"provider": "anthropic"}'

# Set model
curl -X PUT http://127.0.0.1:7777/session/2024-01-15-10-30-00/model \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d '{"model": "claude-3-5-sonnet-20241022"}'

# Set reasoning effort (low|medium|high; null clears it)
curl -X PUT http://127.0.0.1:7777/session/2024-01-15-10-30-00/reasoning \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d '{"reasoning_effort": "high"}'

# Set working directory
curl -X PUT http://127.0.0.1:7777/session/2024-01-15-10-30-00/cwd \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d '{"cwd": "/home/user/project"}'

# Pin session
curl -X PUT http://127.0.0.1:7777/session/2024-01-15-10-30-00/pin \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d '{"pin": true}'

# Set title
curl -X PUT http://127.0.0.1:7777/session/2024-01-15-10-30-00/title \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d '{"title": "My custom title"}'

# Delete session
curl -X DELETE http://127.0.0.1:7777/session/2024-01-15-10-30-00 \
  -H "X-API-Key: your-secret-key"

# Stop generation
curl -X POST http://127.0.0.1:7777/session/2024-01-15-10-30-00/stop \
  -H "X-API-Key: your-secret-key"

# Clear messages
curl -X POST http://127.0.0.1:7777/session/2024-01-15-10-30-00/clear \
  -H "X-API-Key: your-secret-key"

# Retry last message
curl -X POST http://127.0.0.1:7777/session/2024-01-15-10-30-00/retry \
  -H "X-API-Key: your-secret-key"

# Delete a specific message (index 3)
curl -X DELETE http://127.0.0.1:7777/session/2024-01-15-10-30-00/messages/3 \
  -H "X-API-Key: your-secret-key"

# Get messages (with pagination)
curl "http://127.0.0.1:7777/messages?session=2024-01-15-10-30-00&since=5" \
  -H "X-API-Key: your-secret-key"

# Get raw cache
curl "http://127.0.0.1:7777/sessions/2024-01-15-10-30-00/raw" \
  -H "X-API-Key: your-secret-key"

# Upload a file to session's upload directory (or cwd)
curl -X POST "http://127.0.0.1:7777/session/2024-01-15-10-30-00/upload?path=images/screenshot.png" \
  -H "X-API-Key: your-secret-key" \
  --data-binary @screenshot.png

# Set upload directory
curl -X PUT http://127.0.0.1:7777/session/2024-01-15-10-30-00/upload-dir \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d '{"upload_dir": "/home/user/uploads"}'

# Get upload directory
curl http://127.0.0.1:7777/session/2024-01-15-10-30-00/upload-dir \
  -H "X-API-Key: your-secret-key"

# Bridge Discord to a session
curl -X PUT http://127.0.0.1:7777/session/2024-01-15-10-30-00/bridge/discord \
  -H "X-API-Key: your-secret-key"

# List bridged integrations
curl http://127.0.0.1:7777/session/2024-01-15-10-30-00/bridge \
  -H "X-API-Key: your-secret-key"

# Unbridge a specific integration
curl -X DELETE http://127.0.0.1:7777/session/2024-01-15-10-30-00/bridge/discord \
  -H "X-API-Key: your-secret-key"

# Unbridge all integrations
curl -X DELETE http://127.0.0.1:7777/session/2024-01-15-10-30-00/bridge \
  -H "X-API-Key: your-secret-key"

# Logout WeChat
curl -X DELETE http://127.0.0.1:7777/weixin/credentials \
  -H "X-API-Key: your-secret-key"

# Transcribe a 16 kHz mono WAV file (POST /asr)
curl -X POST "http://127.0.0.1:7777/asr?language=zh" \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: audio/wav" \
  --data-binary @voice.wav \
  --max-time 120

# Get HTML preview (no API key needed)
curl "http://127.0.0.1:7777/session?id=2024-01-15-10-30-00"
```

### Python

```python
import requests

BASE_URL = "http://127.0.0.1:7777"
HEADERS = {"X-API-Key": "your-secret-key"}


# Send a message
def send_message(session_id: str, content: str) -> bool:
    resp = requests.post(
        f"{BASE_URL}/",
        json={"session": session_id, "content": content},
        headers=HEADERS,
    )
    return resp.status_code == 204


# List all sessions
def list_sessions() -> list:
    resp = requests.get(f"{BASE_URL}/sessions", headers=HEADERS)
    return resp.json() if resp.status_code == 200 else []


# List all providers
def list_providers() -> list:
    resp = requests.get(f"{BASE_URL}/providers", headers=HEADERS)
    return resp.json() if resp.status_code == 200 else []


# Create a new session
def create_session(provider: str = None, model: str = None) -> str:
    body = {}
    if provider:
        body["provider"] = provider
    if model:
        body["model"] = model
    resp = requests.post(
        f"{BASE_URL}/session/new",
        json=body if body else None,
        headers=HEADERS,
    )
    return resp.json().get("id") if resp.status_code == 200 else None


# Get messages
def get_messages(session_id: str, since: int = None) -> list:
    params = {"session": session_id}
    if since:
        params["since"] = since
    resp = requests.get(f"{BASE_URL}/messages", params=params, headers=HEADERS)
    return resp.json() if resp.status_code == 200 else []


# Search messages
def search_messages(session_id: str, query: str) -> dict:
    resp = requests.get(
        f"{BASE_URL}/session/{session_id}/search",
        params={"q": query},
        headers=HEADERS,
    )
    return resp.json() if resp.status_code == 200 else {"count": 0, "indices": []}


# Delete a session
def delete_session(session_id: str) -> bool:
    resp = requests.delete(f"{BASE_URL}/session/{session_id}", headers=HEADERS)
    return resp.status_code == 204


# Upload a file to session's working directory
def upload_file(session_id: str, file_path: str, relative_path: str) -> dict:
    with open(file_path, "rb") as f:
        resp = requests.post(
            f"{BASE_URL}/session/{session_id}/upload",
            params={"path": relative_path},
            headers=HEADERS,
            data=f,
        )
    return resp.json() if resp.status_code == 200 else None


# Usage example
if __name__ == "__main__":
    # Create a new session
    session_id = create_session(provider="openai", model="gpt-4o")
    if session_id:
        print(f"Created session: {session_id}")

        # Send a message
        send_message(session_id, "Hello from Python!")

        # List all sessions
        for s in list_sessions():
            print(f"Session: {s['id']}, Provider: {s['provider']}, Messages: {s['message_count']}")
```

### JavaScript / Node.js

```javascript
const BASE_URL = "http://127.0.0.1:7777";
const HEADERS = { "X-API-Key": "your-secret-key" };

// Send a message
async function sendMessage(sessionId, content) {
  const resp = await fetch(`${BASE_URL}/`, {
    method: "POST",
    headers: { ...HEADERS, "Content-Type": "application/json" },
    body: JSON.stringify({ session: sessionId, content }),
  });
  return resp.status === 204;
}

// List sessions
async function listSessions() {
  const resp = await fetch(`${BASE_URL}/sessions`, { headers: HEADERS });
  return resp.ok ? resp.json() : [];
}

// List providers
async function listProviders() {
  const resp = await fetch(`${BASE_URL}/providers`, { headers: HEADERS });
  return resp.ok ? resp.json() : [];
}

// Create a new session
async function createSession(provider, model) {
  const body = {};
  if (provider) body.provider = provider;
  if (model) body.model = model;

  const resp = await fetch(`${BASE_URL}/session/new`, {
    method: "POST",
    headers: { ...HEADERS, "Content-Type": "application/json" },
    body: Object.keys(body).length ? JSON.stringify(body) : undefined,
  });
  return resp.ok ? (await resp.json()).id : null;
}

// Get messages
async function getMessages(sessionId, since) {
  const params = new URLSearchParams({ session: sessionId });
  if (since) params.set("since", since);

  const resp = await fetch(`${BASE_URL}/messages?${params}`, { headers: HEADERS });
  return resp.ok ? resp.json() : [];
}

// Search messages
async function searchMessages(sessionId, query) {
  const params = new URLSearchParams({ q: query });
  const resp = await fetch(`${BASE_URL}/session/${sessionId}/search?${params}`, {
    headers: HEADERS,
  });
  return resp.ok ? resp.json() : { count: 0, indices: [] };
}

// Upload a file to session's working directory
async function uploadFile(sessionId, file, relativePath) {
  const params = new URLSearchParams({ path: relativePath });
  const resp = await fetch(`${BASE_URL}/session/${sessionId}/upload?${params}`, {
    method: "POST",
    headers: HEADERS,
    body: file,
  });
  return resp.ok ? resp.json() : null;
}

// Usage example
(async () => {
  const sessionId = await createSession("openai", "gpt-4o");
  if (sessionId) {
    console.log(`Created session: ${sessionId}`);

    await sendMessage(sessionId, "Hello from Node.js!");

    const sessions = await listSessions();
    sessions.forEach((s) =>
      console.log(`Session: ${s.id}, Provider: ${s.provider}, Messages: ${s.message_count}`)
    );
  }
})();
```

---

## Security Considerations

> ⚠️ **Important Security Notes**

1. **API Key Protection**: Use a strong key (generate with `openssl rand -hex 32`). Never commit it to version control
2. **Network Isolation**: The server binds to `127.0.0.1` by default (local only). If exposing externally, use an HTTPS reverse proxy
3. **Input Validation**: All request bodies are validated for proper JSON format and field types
4. **Rate Limiting**: Implement external rate limiting if needed for your use case
5. **Audio Uploads**: `POST /asr` validates the RIFF/WAVE container before anything runs and caps the body at `asr.max_bytes`. No request parameter selects a command: `?engine=` is the one exception that picks an engine, and it is matched against `chat.asr.list()` — the installed engine files — so it can never name a program or a path. `asr.engines.<name>` (argv, endpoint, credentials) comes from your config alone, the `?path=` value is only a file name hint inside the temp directory, and `?language=` must look like a language tag before it reaches an engine's argv

---

## Integration Ideas

### CI/CD Pipelines

```bash
# Send build notifications to a chat session
curl -X POST http://127.0.0.1:7777/ \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d "{\"session\": \"$SESSION_ID\", \"content\": \"Build #$BUILD_NUMBER completed: $STATUS\"}"
```

### Monitoring Dashboard

```javascript
// Display providers and models in a web dashboard
async function updateDashboard() {
  const resp = await fetch("http://127.0.0.1:7777/providers", {
    headers: { "X-API-Key": "your-secret-key" },
  });
  const providers = await resp.json();

  document.getElementById("provider-list").innerHTML = providers
    .map((p) => `<li>${p.name} - ${p.models.length} models</li>`)
    .join("");
}
```

---

## Next Steps

- [Providers](../providers/) - AI provider configuration
- [Tools](../tools/) - Tool system
- [Memory System](../memory/) - Memory system configuration
- [IM Integration](../integrations/) - Instant messaging integrations

