---
layout: default
title: schedule_task
parent: Tools
nav_order: 46
---

# schedule_task

Schedule a task to be executed at a future time. Tasks are stored on disk and restored at startup: periodic tasks always survive a Neovim restart, while a one-shot task whose trigger time already passed while Neovim was closed is dropped instead of firing late.

When a scheduled task fires, a message is injected into the target session's message queue, and the LLM will process it as if the user sent it.

---

## Usage

```
@schedule_task action="create" message="Check server status" delay_seconds=3600
```

---

## Parameters

| Parameter        | Type    | Description                                                                        |
| ---------------- | ------- | ---------------------------------------------------------------------------------- |
| `action`         | string  | Action to perform: `create`, `list`, or `cancel` (default: `create`)              |
| `message`        | string  | Message to send when the task triggers (required for `create`)                     |
| `delay_seconds`  | number  | Delay in seconds before the task triggers (one-time task). Max 2592000 (30 days)   |
| `trigger_at`     | number  | Unix timestamp when the task should trigger (one-time task, alternative to delay)   |
| `interval`       | number  | Interval in seconds for periodic tasks (e.g., 86400 = daily, 3600 = hourly)        |
| `repeat_count`   | number  | Maximum repetitions for periodic tasks (nil = unlimited)                            |
| `skip_if_busy`   | boolean | Skip firing if session is in progress (periodic only, default: false)              |
| `task_id`        | string  | Task ID to cancel (required for `cancel` action)                                    |

---

## Actions

### create

Create a new scheduled task.

**One-time task with delay:**

```
@schedule_task action="create" message="Visit https://example.com and summarize" delay_seconds=3600
```

**One-time task at specific time:**

```
@schedule_task action="create" message="Remind me about the meeting" trigger_at=1717200000
```

**Periodic task (every 30 minutes):**

```
@schedule_task action="create" message="Check server status" interval=1800
```

**Periodic task with max repeats:**

```
@schedule_task action="create" message="Daily summary" interval=86400 repeat_count=7
```

**Periodic task that skips when session is busy:**

```
@schedule_task action="create" message="定期检查" interval=1800 skip_if_busy=true
```

### list

List all scheduled tasks.

```
@schedule_task action="list"
```

### cancel

Cancel a scheduled task by ID.

```
@schedule_task action="cancel" task_id="1717200000-12345"
```

---

## Notes

{: .info }

> - `delay_seconds` and `trigger_at` are mutually exclusive for one-time tasks
> - `interval` creates a recurring task (use `repeat_count` to limit repetitions)
> - `skip_if_busy`: when `true`, periodic tasks check if the session is busy (in progress) at trigger time. If busy, the task skips firing without incrementing the execution count and re-arms for the next cycle. One-shot tasks are unaffected by this option.
> - Tasks are stored on disk and reloaded at startup: periodic tasks always survive a Neovim restart, while a one-shot task that came due while Neovim was closed is dropped instead of firing late
> - Maximum delay: 30 days (2592000 seconds)
> - When a task fires, the message is processed by the LLM as if the user sent it

