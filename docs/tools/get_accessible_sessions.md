---
layout: default
title: get_accessible_sessions
parent: Tools
nav_order: 53
---

# get_accessible_sessions

List the other sessions that allow this session to access them.

A session appears in the result only when its own `allowed_sessions` whitelist
contains the current session's id. The whitelist is empty by default, so a
fresh session returns an empty list until the target session grants access
with `/session-allow <session-id>`.

Sessions listed here are exactly the ones `send_message_to_session` accepts.

## Usage

```
@get_accessible_sessions [parameters]
```

## Examples

- `@get_accessible_sessions` - List accessible sessions (default: 20, with preview)
- `@get_accessible_sessions limit=5` - At most 5 entries
- `@get_accessible_sessions include_preview=false` - Omit the last-message preview

## Parameters

| Parameter         | Type    | Description                                                        |
| ----------------- | ------- | ------------------------------------------------------------------ |
| `include_preview` | boolean | Include a truncated preview of the last message (default: `true`)  |
| `limit`           | integer | Maximum number of sessions to return (default: `20`, minimum: 1)   |

## Response

Returns JSON:

```json
{
  "session": "2024-01-15-10-30-00",
  "total": 1,
  "returned": 1,
  "sessions": [
    {
      "id": "2024-01-16-09-00-00",
      "title": "API refactor",
      "cwd": "/path/to/project",
      "provider": "deepseek",
      "model": "deepseek-v4-flash",
      "message_count": 12,
      "in_progress": false,
      "last_message": {
        "role": "assistant",
        "preview": "…"
      }
    }
  ]
}
```

## Notes

{: .warning }

> - The whitelist belongs to the session being accessed: access is granted by
>   that session (`/session-allow <session-id>`), never claimed by the caller.
> - The current session is never listed (self-access is not granted through
>   the whitelist).
> - When no session allows this one, the response carries an empty `sessions`
>   array and a `note` explaining how to grant access.

