---
layout: default
title: send_message_to_session
parent: Tools
nav_order: 54
---

# send_message_to_session

Send a message to another session.

The target session must have the current session on its `allowed_sessions`
whitelist (grant it with `/session-allow <session-id>` inside the target
session). Use `get_accessible_sessions` to see which sessions already allow
this one.

The message is queued into the target session's message queue. When the target
is idle the queue processes it immediately; while the target is streaming a
request the message waits until that request finishes.

The tool only queues the message — it does not wait for or return the answer.
Pair it with [get_session_reply](./get_session_reply.md): the returned
`message_count` is the target's history length at queue time, and passing it
as `after_index` reads the reply to *this* message instead of an older one.

## Usage

```
@send_message_to_session session_id="<id>" content="<message>"
```

## Examples

- `@send_message_to_session session_id="2024-01-15-10-30-00" content="Summarize what we discussed about the API refactor"`
- `@send_message_to_session session_id="2024-01-15-10-30-00" content="/clear"`

## Parameters

| Parameter    | Type   | Description                                                        |
| ------------ | ------ | ------------------------------------------------------------------ |
| `session_id` | string | Target session id whose whitelist contains the current session     |
| `content`    | string | Message content to send                                            |

## Response

Returns JSON:

```json
{
  "session_id": "2024-01-15-10-30-00",
  "queued": true,
  "in_progress": false,
  "message_count": 12,
  "note": "Pass after_index=12 to get_session_reply to read the reply to this message."
}
```

- `queued` - The message entered the target's queue.
- `in_progress` - The target was busy at queue time, so the message waits for
  the running request to finish.
- `message_count` - The target's message count **before** the push; the queued
  message and its reply land at this index and beyond, so a reply's 0-based
  index is always greater than it.
- `note` - How to read the answer (and whether the target was busy).

## Notes

{: .warning }

> - The whitelist is checked against the **target** session's
>   `allowed_sessions` list: a session that has not opted in refuses the
>   message with an error naming `/session-allow`.
> - Sending to the current session itself is refused.
> - A `content` starting with `/` is dispatched as a slash skill in the target
>   session (e.g. `content="/clear"`), the same as typing it in that session's
>   prompt window.
> - Resolution runs through `chat.queue`, so a busy target defers the message
>   instead of interleaving it with the in-flight request.
> - The message is processed asynchronously: use
>   `@get_session_reply session_id="<id>" after_index=<message_count> wait_seconds=...`
>   to read the answer.

