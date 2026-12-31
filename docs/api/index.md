---
layout: default
title: API
nav_order: 7
has_children: true
---

<!-- prettier-ignore-start -->
# API
{: .no_toc }
## Table of contents
{: .no_toc }
<!-- prettier-ignore-end -->

<!-- prettier-ignore -->
- content
{:toc}

---

chat.nvim provides APIs for external integration and automation.

## Overview

chat.nvim offers HTTP API for external applications to interact with your chat sessions:

- **HTTP Server**: Built-in server for receiving messages
- **Session Management**: List and preview sessions via API
- **External Integration**: Connect scripts, CI/CD, monitoring tools
- **Headless Mode**: Run chat.nvim as a backend service via `require('chat').start()` without opening UI windows

---
### Endpoints

| Endpoint | Method | Description |
|---|---|---|
| `/` | POST | Send message to a session |
| `/sessions` | GET | List sessions with details |
| `/sessions/{id}` | GET | Get a single session's details |
| `/sessions/{id}/raw` | GET | Get a session's raw cache JSON |
| `/providers` | GET | List providers and their models |
| `/skills` | GET | List registered slash commands |
| `/messages` | GET | Get messages for a session |
| `/session/{id}/search` | GET | Search a session's messages |
| `/logs` | GET | Get runtime log lines (supports `after`, `before`, `level`, `name`, `tail`) |
| `/logs` | DELETE | Clear the runtime log |
| `/usage-stats` | GET | Get request & token statistics |
| `/usage-stats` | DELETE | Clear usage statistics |
| `/quota` | GET | Get account meters snapshot (usage windows or balance) |
| `/trash` | GET | List soft-deleted sessions |
| `/trash/{target}/restore` | POST | Restore a deleted session |
| `/trash/{target}` | DELETE | Permanently purge a deleted session |
| `/session/new` | POST | Create a new session |
| `/session/{id}` | DELETE | Delete a session (soft, into trash) |
| `/session/{id}/stop` | POST | Stop generation |
| `/session/{id}/clear` | POST | Clear session messages |
| `/session/{id}/retry` | POST | Retry last message |
| `/session/{id}/messages/{index}` | DELETE | Delete a specific message |
| `/session/{id}/provider` | PUT | Set the session's provider |
| `/session/{id}/model` | PUT | Set the session's model |
| `/session/{id}/reasoning` | PUT | Set the session's reasoning effort |
| `/session/{id}/asr` | GET | Get the session's ASR engine |
| `/session/{id}/asr` | PUT | Set the session's ASR engine |
| `/session/{id}/cwd` | PUT | Set the session's working directory |
| `/session/{id}/upload-dir` | GET | Get the session's upload directory |
| `/session/{id}/upload-dir` | PUT | Set the session's upload directory |
| `/session/{id}/pin` | PUT | Set the session's pin status |
| `/session/{id}/title` | PUT | Set the session's title |
| `/session/{id}/upload` | POST | Upload a file to the session |
| `/session/{id}/file` | GET | Download a file previously uploaded to a session |
| `/asr` | GET | List installed ASR engines with their availability |
| `/asr` | POST | Transcribe raw WAV audio (speech recognition), optional `?engine=` |
| `/session/{id}/bridge` | GET | List bridged integrations |
| `/session/{id}/bridge/{platform}` | PUT | Bridge an integration |
| `/session/{id}/bridge/{platform}` | DELETE | Unbridge an integration |
| `/session/{id}/bridge` | DELETE | Unbridge all integrations |
| `/stream` | GET | SSE stream of unfinished replies |
| `/sessions/{id}/stream` | GET | SSE stream for one session |
| `/session` | GET | Get HTML preview (no auth required) |
| `/weixin/login/status` | GET | Poll WeChat login status |
| `/weixin/credentials` | DELETE | Logout WeChat (clear credentials) |
| `/lark/login/status` | GET | Poll Lark user authorization status (auto-starts the flow) |
| `/lark/login/code` | POST | Submit the Lark authorization code |
| `/lark/credentials` | DELETE | Forget the stored Lark user authorization |

### Example

```bash
curl -X POST http://127.0.0.1:7777/ \
  -H "X-API-Key: your-secret-key" \
  -H "Content-Type: application/json" \
  -d '{"session": "my-session", "content": "Hello from curl!"}'
```

Learn more: [HTTP API](./http/)

---

## Building Applications

The HTTP API enables you to build applications on top of chat.nvim. You can create custom integrations, bots, or standalone tools that leverage AI capabilities.

### Example: Nova

[Nova](https://github.com/wsdjeg/Nova) is an AI assistant built on chat.nvim's HTTP API. It demonstrates how to:

- **Integrate with chat.nvim**: Use the HTTP API to communicate with chat sessions
- **Build custom UI**: Create your own interface for AI interactions
- **Extend functionality**: Add features specific to your use case

```bash
# Example: Using Nova with chat.nvim
# Nova sends requests to chat.nvim HTTP server
curl -X POST http://127.0.0.1:7777/ \
  -H "X-API-Key: your-api-key" \
  -H "Content-Type: application/json" \
  -d '{"session": "nova", "content": "Help me with this code"}'
```

### Getting Started

1. **Enable HTTP API**: Set `http.api_key` to a non-empty string in your chat.nvim setup
2. **Set API Key**: Configure `http.api_key` for authentication (requests must include `X-API-Key` header)
3. **Choose Port**: Default is `7777`, configurable via `http.port`
4. **Build Your App**: Use any HTTP client to interact with the API
5. **Run Headless (optional)**: Call `require('chat').start()` to run chat.nvim as a background service without opening the chat window — see [Headless Mode](./http/#headless-mode)

See [HTTP API](./http/) for complete API reference.

---

## Quick Links

- [HTTP API](./http/) - Complete HTTP API documentation

---

## Next Steps

- [HTTP API](./http/) - HTTP API integration
- [IM Integration](../integrations/) - Messaging platforms

