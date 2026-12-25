---
layout: default
title: get_session_reply
parent: Tools
nav_order: 55
---

# get_session_reply

Read the final assistant reply of another session, optionally waiting for it.

The target session must have the current session on its `allowed_sessions`
whitelist (grant it with `/session-allow <session-id>` inside the target
session). Use `get_accessible_sessions` to see which sessions already allow
this one.

Only the final answer counts: the last message with `role == "assistant"` and
non-empty `content`. Bookkeeping entries (`on_complete`), user and tool
messages are skipped, as are assistant rounds that only carry tool calls.

Pair it with `send_message_to_session`: that tool returns the target's
`message_count` at queue time, and passing it as `after_index` reads the reply
to *that* message instead of an older one.

## Usage

```
@get_session_reply session_id="<id>" [after_index=<n>] [wait_seconds=<n>] [max_bytes=<n>]
```

## Examples

- `@get_session_reply session_id="2024-01-15-10-30-00"` - Read the last reply now
- `@get_session_reply session_id="2024-01-15-10-30-00" wait_seconds=60` - Wait up to a minute for a busy target
- `@get_session_reply session_id="2024-01-15-10-30-00" after_index=12 wait_seconds=60` - Wait for the answer to the message queued at index 12

## Parameters

| Parameter      | Type    | Description                                                                    |
| -------------- | ------- | ------------------------------------------------------------------------------ |
| `session_id`   | string  | Target session id whose whitelist contains the current session                 |
| `after_index`  | integer | Only accept a reply whose 0-based message index is greater than this (default `-1`: any reply) |
| `wait_seconds` | integer | Wait up to this many seconds for the target to become idle (default `0`, max `300`) |
| `max_bytes`    | integer | Byte budget for the returned JSON (default `32768`, allowed `2048`-`204800`)   |

## Response

Returns JSON, always with the same shape (`null` fields are present):

```json
{
  "session_id": "2024-01-15-10-30-00",
  "in_progress": false,
  "waited_ms": 4213,
  "timed_out": false,
  "message_count": 12,
  "reply": {
    "index": 11,
    "created": 1737000000,
    "content": "...",
    "content_truncated": false,
    "original_bytes": 4821,
    "tool_calls": ["read_file"]
  },
  "streaming": null,
  "note": null
}
```

- `reply` - The final assistant message, or `null` when there is none after
  `after_index`.
- `streaming` - `{ content = <head>, length = <bytes> }` while the target is
  streaming a reply, so a waiting caller can see that it is still writing.
  This is transient state: an aborted turn discards it.
- `note` - Why there is no reply (idle / busy / streaming / timed out);
  `null` whenever `reply` is present.
- `content_truncated` / `original_bytes` - Set when the reply content was cut
  to fit `max_bytes`; the note inside `content` names the budget that would
  fit it whole.

## Notes

{: .warning }

> - The whitelist belongs to the session being read: access is granted by that
>   session (`/session-allow <session-id>`), never claimed by the caller.
> - Reading the current session is refused; use `get_history` for that.
> - With `wait_seconds > 0` the call runs as an **asynchronous** tool: it
>   returns at once with a handle, and the result arrives when the target is
>   idle or the timeout expires. `/stop` cancels the wait.
> - `idle` means no streaming request, no pending async tool, no armed retry
>   and an empty message queue. Two sessions waiting for each other do not
>   deadlock — each simply runs into its own timeout.
> - A waiting session counts as in progress, so it is itself busy to other
>   callers until the wait ends.

