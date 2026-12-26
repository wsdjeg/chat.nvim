---
layout: default
title: Weixin Integration
parent: IM Integration
nav_order: 7
---

<!-- prettier-ignore-start -->
# Weixin (Personal WeChat) Integration
{: .no_toc }
## Table of contents
{: .no_toc }
<!-- prettier-ignore-end -->

<!-- prettier-ignore -->
- content
{:toc}

---

Weixin integration for personal WeChat accounts via QR code login.

## Features

- **QR Code Login**: Scan with WeChat to login
- **Auto Credential Caching**: Login credentials saved locally
- **Auto Reconnect**: Automatically reconnects on restart
- **Long Message Support**: Auto-chunking for messages > 2,048 characters
- **Voice Messages**: Answered from WeChat's speech-to-text transcript; falls
  back to a `[voice]` placeholder when no transcript is available

---

## Setup Guide

### 1. First-Time Login

```vim
:Chat weixin login
```

A QR code is displayed in a floating window.

{: .info }

> The QR code is generated via the OpenClaw WeChat Gateway, so the first run
> downloads `qrcode-terminal` through `npx`.

### 2. Scan QR Code

- Open WeChat on your phone
- Scan the QR code
- Confirm login on your phone

{: .warning }

> Do not share the QR code with others to prevent unauthorized access.

### 3. Done!

Login credentials are automatically saved to:

```
{storage_dir}/integration/weixin.json
```

Subsequent restarts will auto-connect using saved credentials.

{: .highlight }

> You don't need to login again unless credentials expire or are cleared.

---

## Commands

| Command                | Description                                            |
| ---------------------- | ------------------------------------------------------ |
| `:Chat weixin login`   | Start QR code login                                    |
| `:Chat weixin status`  | Show login state, polling state and the credential file |
| `:Chat weixin logout`  | Logout and clear credentials                           |

### `:Chat weixin status`

```text
Weixin (personal WeChat)
  state: connected
  account: ilink_bot_xxx
  polling: running
  session: 2024-01-15-10-30-00
  conversations cached: 3
  last sender: wx_user_yyy
  file: /home/user/.local/share/nvim/chat/integration/weixin.json
```

`state: not logged in` means no credentials are stored. When a QR code is
already on screen the report says so instead of pretending the integration is
idle:

```text
  state: not logged in
  qr: waiting for scan
  run :Chat weixin login to sign in
```

`polling` reads `stopped` (credentials stored but no polling timer — e.g. the
command was issued before `:Chat` started the integration), `running` (a
long-poll is in flight) or `idle` (timer armed, no request in flight).

### Login is exclusive

A second `:Chat weixin login` while a QR code is still scannable is refused:

```text
Weixin login: a login is already in progress, scan the QR code on screen
```

That is deliberate: starting a second flow would orphan the first QR code and
leave two pollers competing for the same confirmation. Send `logout` (or wait
for the QR to expire) before retrying.

### Lua equivalents

The command surface is a thin wrapper over the module, so scripted setups can
call it directly:

```lua
require('chat.integrations.weixin').login()      -- (started, err)
require('chat.integrations.weixin').status()      -- string
require('chat.integrations.weixin').logout()      -- boolean: had credentials
require('chat.integrations.weixin').get_state()   -- table
```

---

## Voice Messages

This integration does **not** call the built-in [ASR engines](../configuration.md#speech-recognition-configuration)
itself. It uses the transcript that WeChat's server-side ASR attaches to the
`voice_item`:

```json
{
  "type": 3,
  "voice_item": {
    "text": "我下午三点到。",
    "encode_type": 7,
    "playtime": 1426,
    "media": {
      "encrypt_query_param": "...",
      "aes_key": "..."
    }
  }
}
```

Behaviour:

| `voice_item.text` | What the model receives |
| ----------------- | ----------------------- |
| non-empty         | the transcript as-is    |
| empty / missing   | `[voice]` placeholder   |

The placeholder keeps the message deliverable. Without it the item contributes
no text, the inbound message is dropped, and the bot silently ignores the voice
note.

{: .note }

> `encode_type` / `playtime` / `sample_rate` and the CDN media reference
> (`media.encrypt_query_param`, `media.aes_key`, `media.full_url`) are parsed
> and kept on the item, so a local recognition step could be built on top of
> them later. chat.nvim already ships speech recognition — see
> [Speech Recognition Configuration](../configuration.md#speech-recognition-configuration)
> and [`POST /asr`](../api/http.md#post-asr) — but this integration does not
> feed the WeChat audio into it yet.

---

## Technical Details

- **API**: OpenClaw WeChat Gateway
- **Authentication**: QR Code Login (auto-refresh)
- **Message Limit**: 2,048 characters (auto-chunking)
- **Media Parsing**: CDN references are read from `<type>_item.media`
  (`encrypt_query_param`, `aes_key`, `full_url`); legacy payloads that put
  these fields directly on the sub-item are still accepted. Inbound images
  prefer the hex `image_item.aeskey` when present.
- **Voice**: transcribed by WeChat; `[voice]` placeholder when the transcript
  is empty
- **Send Retry**: failed messages are retried once; a second failure is logged as error
- **State Persistence**: `{storage_dir}/integration/weixin.json`
- **Polling**: Long-poll every 3 seconds

---

## Troubleshooting

### Voice Message Gets No Reply

**Symptom**: Text messages are answered, voice messages are not.

**Cause**: WeChat returned an empty `voice_item.text`. The gateway only fills
the transcript when its own ASR succeeds; short notes, background noise, or
voice-to-text disabled on the sender's client all produce `""`.

**Check the raw payload** in the debug log — look for
`parse raw message: ...` and inspect the `voice_item`:

```json
"voice_item": { "text": "", "encode_type": 7, "playtime": 1426, ... }
```

**Solution**:

1. Upgrade to a version that emits the `[voice]` placeholder — the message is
   then still delivered to the model.
2. Alternatively send the note again as text; the transcript is produced by
   WeChat, not by this plugin, so it cannot be forced from the Neovim side.

### Voice Note Transcription Missing

**Symptom**: The bot sees `[voice]` instead of the spoken content.

**Cause**: WeChat did not transcribe the audio for this message.

**Solution**: There is no integration-side workaround yet. This integration
only carries the transcript WeChat produced; it does not download and decrypt
the audio (`media.encrypt_query_param` + AES-128-ECB) to feed the built-in
[ASR engines](../configuration.md#speech-recognition-configuration). Send the
note again as text, or attach the recording through another path (see
[`POST /asr`](../api/http.md#post-asr)).

### QR Code Not Displaying

**Symptom**: QR code window not appearing.

**Solution**:

1. Check if the floating window is created
2. Verify the gateway is accessible
3. Check that `npx` is on `PATH` — the QR is rendered by `qrcode-terminal`
4. Check Neovim logs for errors

### Login Failed

**Symptom**: QR code scan does not complete login.

**Solution**:

1. Ensure you confirm login on your phone
2. Check network connectivity
3. Try scanning again with a fresh QR code

### "A login is already in progress"

**Symptom**: `:Chat weixin login` refuses to start.

**Cause**: A QR code from an earlier attempt is still scannable, so the new
request would orphan it.

**Solution**:

1. Finish the scan from the QR code already on screen, or
2. Run `:Chat weixin logout` to drop the pending flow, then `:Chat weixin login`
3. A failed QR fetch (`QR code not obtained`) resets the flow automatically —
   retry right away in that case

### Connection Lost

**Symptom**: Messages not being received after restart.

**Solution**:

1. Check if credentials are saved with `:Chat weixin status`
2. Re-login with `:Chat weixin login` if the report says `not logged in`

---

## Security Notes

{: .warning }

> - Never share your QR code with others
> - Credentials are stored locally in `{storage_dir}/integration/weixin.json`
> - Logout to clear credentials when switching devices
> - `:Chat weixin logout` also drops queued messages and any pending QR flow,
>   so a code shown before logout can no longer be confirmed

---

## Next Steps

- [Discord Integration](./discord/) - Setup Discord bot
- [Telegram Integration](./telegram/) - Setup Telegram bot
- [IM Integration Overview](./) - All IM integrations

