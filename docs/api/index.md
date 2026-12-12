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

| Endpoint              | Method | Description                         |
| --------------------- | ------ | ----------------------------------- |
| `/`                   | POST   | Send message to a session           |
| `/sessions`           | GET    | Get session list with details       |
| `/sessions/{id}`      | GET    | Get a single session's details      |
| `/session/new`        | POST   | Create a new session                |
| `/session/{id}`       | DELETE | Delete a session (soft, into trash) |
| `/trash`              | GET    | List soft-deleted sessions          |
| `/trash/{target}/restore` | POST | Restore a deleted session        |
| `/trash/{target}`     | DELETE | Permanently purge a deleted session |
| `/session/{id}/stop`  | POST   | Stop generation                     |
| `/session/{id}/clear` | POST   | Clear session messages              |
| `/session/{id}/retry` | POST   | Retry last message                  |
| `/session/{id}/upload`| POST   | Upload a file to session            |
| `/session/{id}/bridge`| GET    | List bridged integrations           |
| `/session/{id}/bridge/{platform}` | PUT | Bridge an integration    |
| `/stream`             | GET    | SSE stream of unfinished replies    |
| `/sessions/{id}/stream` | GET  | SSE stream for one session          |
| `/session`            | GET    | Get HTML preview (no auth required) |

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

