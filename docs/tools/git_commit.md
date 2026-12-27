---
layout: default
title: git_commit
parent: Tools
nav_order: 19
---

# git_commit

Create a git commit with the specified message.

## Usage

```
@git_commit message="<message>" [allow_empty=true] [amend=true]
```

## Examples

- `@git_commit message="feat: add user authentication"` - Create commit
- `@git_commit message="fix: resolve login issue"` - Bug fix commit
- `@git_commit message="docs: update README" allow_empty=true` - Allow empty commit
- `@git_commit message="WIP" amend=true` - Amend previous commit

## Parameters

| Parameter     | Type    | Description                          |
| ------------- | ------- | ------------------------------------ |
| `message`     | string  | **Required**. Commit message         |
| `allow_empty` | boolean | Allow empty commit (optional)        |
| `amend`       | boolean | Amend previous commit (optional)     |

## Recommended Commit Message Format

| Type       | Description              | Example                        |
| ---------- | ------------------------ | ------------------------------ |
| `feat`     | New feature              | `feat: add user authentication`|
| `fix`      | Bug fix                  | `fix: resolve login issue`     |
| `docs`     | Documentation changes    | `docs: update README`          |
| `refactor` | Code refactoring         | `refactor: simplify API`       |
| `test`     | Adding tests             | `test: add unit tests`         |
| `chore`    | Maintenance tasks        | `chore: update dependencies`   |

## AI Attribution Trailers Are Stripped

A model has no way to know which engine is serving it, so an AI attribution
trailer in the message is always invented — the assistant answering may be a
DeepSeek, a GLM or a Qwen, and the trailer still says Claude. Left alone it
lands in your history under a name you never used. Asking the model not to
write one is not enough, because it is the model inventing the name in the
first place, so the message is filtered before git ever sees it.

Dropped lines:

- Any `Co-Authored-By` / `Co-Author` / `Authored-By` / `Assisted-By` /
  `Generated-By` / `Reviewed-By` / `Signed-off-by` trailer whose value names an
  AI assistant (`Claude`, `Anthropic`, `OpenAI`, `ChatGPT`, `Copilot`,
  `Gemini`, `Cursor`, `Codex`, `DeepSeek`, `Qwen`, `Kimi`, `Mistral`, `LLM`, …)
- A `Generated with …` footer naming one, with or without a leading emoji

A trailer naming a human collaborator is kept, so
`Co-Authored-By: Jane Roe <jane@example.com>` and a `Signed-off-by` with your
own name survive untouched. When the stripped lines are all the message was,
the call fails instead of committing an empty message.

The successful result reports the lines that were removed, so the removal is
visible rather than silent.

## Notes

{: .info }
> - Requires git to be installed and in PATH
> - Requires changes to be staged first (use git_add)
> - Commit message is required
> - Use `allow_empty=true` for commits without changes
> - Use `amend=true` to modify the previous commit
> - AI attribution trailers are removed before the commit; see above
> - Follow [Conventional Commits](https://www.conventionalcommits.org/) specification

