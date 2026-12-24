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

