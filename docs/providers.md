---
layout: default
title: Providers
nav_order: 4
has_children: false
---

<!-- prettier-ignore-start -->
# Providers
{: .no_toc }
## Table of contents
{: .no_toc }
<!-- prettier-ignore-end -->

<!-- prettier-ignore -->
- content
{:toc}

---

chat.nvim uses a two-layer architecture for AI service integration:

- **Providers**: Handle HTTP requests to specific AI services (DeepSeek, OpenAI, GitHub, etc.)
- **Protocols**: Parse API responses from different AI services (OpenAI, Anthropic, etc.)

Most AI services use OpenAI-compatible APIs, so the default protocol is `openai`. Providers can specify a custom protocol via the `protocol` field if needed.

{: .info }

> Every cloud provider accepts either a single api key **or a list of keys**. A list is rotated round-robin, and keys that hit rate limits / quota errors are skipped automatically. (Ollama runs locally and needs no key.) See [Multiple API Keys per Provider](configuration.md#multiple-api-keys-per-provider-rotation) for details.

---

## Built-in Providers

chat.nvim comes with 28 built-in providers. Every section is titled with the provider's `display_name` — the same string the prompt window title, the picker row, the `GET /providers` listing and the `/status` reply show — while the `provider = '...'` line inside gives the module name used by sessions, `api_key`, `/provider <name>` and key rotation:

### 1. DeepSeek

[DeepSeek AI](https://platform.deepseek.com/)

```lua
provider = 'deepseek'
model = 'deepseek-v4-pro'  -- or 'deepseek-v4-flash'
```

**Available Models:**

- `deepseek-v4-pro` - Most capable model, supports thinking mode
- `deepseek-v4-flash` - Fast model

{: .info }

> DeepSeek API supports `thinking.type = 'enabled'` for reasoning mode.

**Notes:**

- Supports streaming, function calling and thinking mode (`thinking.type = 'enabled'`)
- Honours `reasoning_effort`: the session's level (config `reasoning_effort`, default `high`, changed per session with `/reasoning`) is forwarded as-is. DeepSeek accepts `none` (thinking off), `low`, `high` and `max`, and maps `minimal` to `low` plus `medium` / `xhigh` to `high`. `thinking.type` still decides on/off, so the two fields never conflict
- When the level is cleared (`''`) the field is omitted and the model keeps its own default depth (`high`)
- Declares a `balance` meter, so the account balance is shown as the last pill of the input window title (`¥110.00`), read from `https://api.deepseek.com/user/balance` and refreshed in the background. DeepSeek bills a prepaid balance, so there are no rolling allowance windows and no `usage` declaration; the amount is printed exactly as the endpoint wrote it, `is_available: false` (the 402 "calls are refused" state) travels as its own field instead of hiding the amount, and only the first entry of `balance_infos` is used. See [Quota Meters](./usage/#quota-meters)

### 2. GitHub

[GitHub AI](https://github.com/features/ai)

```lua
provider = 'github'
model = 'gpt-4o'  -- or other GitHub models
```

**Configuration:**

```lua
api_key = {
  github = 'github_pat_xxxxxxxx',  -- GitHub Personal Access Token
}
```

### 3. Moonshot

[Moonshot AI](https://platform.moonshot.cn/)

```lua
provider = 'moonshot'
model = 'moonshot-v1-8k'
```

**Available Models:**

- `moonshot-v1-8k` - 8K context window
- `moonshot-v1-32k` - 32K context window
- `moonshot-v1-128k` - 128K context window

### 4. OpenRouter

[OpenRouter](https://openrouter.ai/)

```lua
provider = 'openrouter'
model = 'openai/gpt-4-turbo'  -- Access multiple models through OpenRouter
```

**Configuration:**

```lua
api_key = {
  openrouter = 'sk-or-xxxxxxxx',
}
```

### 5. Qwen

[Alibaba Cloud Qwen](https://www.aliyun.com/product/bailian)

```lua
provider = 'qwen'
model = 'qwen-turbo'
```

**Available Models:**

- `qwen-turbo` - Fast model
- `qwen-plus` - Balanced model
- `qwen-max` - Most capable model

### 6. SiliconFlow

[SiliconFlow](https://www.siliconflow.cn/)

```lua
provider = 'siliconflow'
model = 'Qwen/Qwen2.5-7B-Instruct'
```

**Configuration:**

```lua
api_key = {
  siliconflow = 'xxxxxxxx-xxxx-xxxx',
}
```

### 7. Hunyuan

[Tencent Hunyuan](https://cloud.tencent.com/document/product/1729)

```lua
provider = 'tencent'
model = 'hunyuan-lite'
```

**Available Models:**

- `hunyuan-lite` - Lite version
- `hunyuan-standard` - Standard version
- `hunyuan-pro` - Pro version

### 8. BigModel

[BigModel AI](https://bigmodel.cn/)

```lua
provider = 'bigmodel'
model = 'glm-5'
```

**Available Models:**

- `glm-5` - Flagship base model, 200K context, 128K output
- `glm-4.7` - High-intelligence model, 200K context, 128K output
- `glm-4.6` - Previous generation, 200K context, 128K output
- `glm-4.5` - Older generation, 128K context, 96K output
- `glm-4.7-flash` - Fast variant, no published output ceiling

**Configuration:**

```lua
api_key = {
  bigmodel = 'xxxxxxxx-xxxx-xxxx',
}
```

**Notes:**

- Supports streaming, function calling and thinking mode (`enable_thinking`)
- Sends a per-model `max_tokens` ceiling taken from the BigModel parameter reference: `glm-5`, `glm-4.7` and `glm-4.6` get 131072, `glm-4.5` gets 98304, and models without a published ceiling (`glm-4.7-flash` and anything unknown) fall back to 4096
- Streaming requests run unbuffered (`-N`, `--tcp-nodelay`, `--connect-timeout 10`, `--max-time 300`) so SSE fragments reach the buffer as they arrive instead of being coalesced into one chunk
- This is the pay-as-you-go endpoint (`open.bigmodel.cn/api/paas/v4`) and bills your account balance. For a GLM Coding Plan subscription use `bigmodel_coding_plan` below — the keys and endpoints are not interchangeable

### 9. Volcengine

[Volcengine AI](https://console.volcengine.com)

```lua
provider = 'volcengine'
model = 'doubao-pro-4k'
```

**Configuration:**

```lua
api_key = {
  volcengine = 'xxxxxxxx-xxxx-xxxx',
}
```

**Notes:**

- Supports streaming and thinking mode (`enable_thinking`)
- Honours `reasoning_effort`: the session's level (config `reasoning_effort`, default `high`, changed per session with `/reasoning`) is forwarded as-is, and the model keeps its own default depth when the level is cleared (`''` omits the field)

### 10. OpenAI

[OpenAI](https://developers.openai.com/api/docs/)

```lua
provider = 'openai'
model = 'gpt-4o'  -- or 'gpt-4-turbo', 'gpt-3.5-turbo'
```

**Available Models:**

- `gpt-4o` - Latest GPT-4 Omni
- `gpt-4-turbo` - GPT-4 Turbo
- `gpt-3.5-turbo` - GPT-3.5 Turbo

**Notes:**

- Supports streaming and thinking mode (`enable_thinking`)
- Honours `reasoning_effort` only for reasoning models (`o`-series and `gpt-5`), where the field exists. Other models (e.g. `gpt-4o`) reject unknown arguments with a 400, so the level is not forwarded to them and the request stays valid. `''` omits the field entirely

### 11. Claude

[Anthropic Claude](https://www.anthropic.com/)

```lua
provider = 'anthropic'
model = 'claude-3-5-sonnet-20241022'
```

**Available Models:**

- `claude-3-5-sonnet-20241022` - Latest Claude 3.5 Sonnet
- `claude-3-opus-20240229` - Claude 3 Opus
- `claude-3-haiku-20240307` - Claude 3 Haiku

{: .warning }

> Anthropic uses a different protocol (`anthropic`) instead of the default OpenAI protocol.

### 12. Gemini

[Google Gemini](https://ai.google.dev/)

```lua
provider = 'gemini'
model = 'gemini-1.5-flash'
```

**Available Models:**

- `gemini-1.5-flash` - Fast model
- `gemini-1.5-pro` - Most capable model

{: .warning }

> Gemini uses a different protocol (`gemini`) instead of the default OpenAI protocol.

### 13. Ollama

[Ollama](https://ollama.ai/)

```lua
provider = 'ollama'
model = 'llama2'  -- or any locally installed model
```

**Setup:**

1. Install Ollama: https://ollama.ai/
2. Pull a model: `ollama pull llama2`
3. Ollama runs locally, no API key required

### 14. LongCat

[LongCat AI](https://longcat.chat/platform/docs/)

```lua
provider = 'longcat'
model = 'longcat-chat'
```

**Configuration:**

```lua
api_key = {
  longcat = 'lc-xxxxxxxxxxxx',
}
```

### 15. CherryIN

[CherryIN AI](https://open.cherryin.ai/)

```lua
provider = 'cherryin'
model = 'cherryin-chat'
```

**Configuration:**

```lua
api_key = {
  cherryin = 'sk-xxxxxxxxxxxx',
}
```

### 16. Yuanjing

[Yuanjing AI](https://maas.ai-yuanjing.com/)

```lua
provider = 'yuanjing'
model = 'yuanjing-chat'
```

### 17. Qianfan

[Baidu Qianfan](https://qianfan.baidubce.com/)

```lua
provider = 'baidu'
model = 'ernie-4.0-8k'  -- or other Baidu models
```

**Configuration:**

```lua
api_key = {
  baidu = 'xxxxxxxx-xxxx-xxxx',
}
```

**Notes:**

- Available models are dynamically fetched from the Baidu Qianfan API
- Supports streaming and thinking mode (`enable_thinking`)

### 18. MiMo

[Xiaomi MiMo](https://www.xiaomimimo.com/)

```lua
provider = 'xiaomi'
model = 'mimo-v2.5-pro'
```

**Available Models:**

- `mimo-v2.5-pro` - Most capable model
- `mimo-v2.5` - General purpose
- `mimo-v2.5-tts` - Text-to-speech
- `mimo-v2-pro` - Pro version
- `mimo-v2-omni` - Omni model
- `mimo-v2-flash` - Fast model

**Configuration:**

```lua
api_key = {
  xiaomi = 'xxxxxxxx-xxxx-xxxx',
}
```

**Notes:**

- Supports thinking mode (`thinking.type = 'enabled'`)

### 19. Bailian

[Alibaba Cloud Bailian](https://www.aliyun.com/product/bailian)

```lua
provider = 'aliyuncs'
model = 'qwen-plus'  -- or other DashScope models
```

**Configuration:**

```lua
api_key = {
  aliyuncs = 'sk-xxxxxxxxxxxx',
}
```

**Notes:**

- Available models are dynamically fetched from the DashScope API
- Uses OpenAI-compatible API endpoint (`dashscope.aliyuncs.com/compatible-mode/v1/`)
- Supports streaming and thinking mode (`enable_thinking`)

### 20. Volcengine Coding Plan

[Volcengine Coding Plan](https://console.volcengine.com) - subscription endpoint for DeepSeek, Kimi, GLM and Doubao models

```lua
provider = 'volcengine_coding_plan'
model = 'deepseek-v4-pro'
```

**Available Models:**

- `doubao-seed-evolving` - Doubao, 1049K context, 256K output, image / video / audio input, upgraded weekly under one model id
- `doubao-seed-2.1-pro` - Doubao flagship, Coding / Agent, 1049K context, 256K output, image / video input
- `doubao-seed-2.1-lite` - Doubao multimodal (text, vision, audio), 1049K context, 256K output
- `doubao-seed-2.0-mini` - Doubao low-latency, high-concurrency, cost-first, 262K context, 128K output, image / video / audio input
- `glm-5.4` - GLM flagship, MoE, long-horizon Agent and multi-file work, 1049K context, 128K output, image / video input
- `glm-5.3` - Previous GLM flagship, 1049K context, 128K output
- `glm-5.3-flash` - GLM native multimodal, lowest cost, 1049K context, 128K output, image / video input
- `deepseek-v4.1-flash` - DeepSeek V4.1 Flash, 1049K context, 384K output, image / video input
- `deepseek-v4.1-flash-economy` - Cost tier of V4.1 Flash: same weights, slower generation, 1049K context, 384K output, image / video input
- `deepseek-v4.1-flash-1214` - 1214 snapshot of V4.1 Flash, 1049K context, 384K output, image / video input
- `deepseek-v4-flash` - DeepSeek fast model, 1049K context, 384K output
- `deepseek-v4-pro` - DeepSeek flagship, thinking and non-thinking modes, 1049K context, 384K output
- `kimi-k3.1-pro` - Kimi flagship for long-horizon tasks and agentic coding, 1049K context, 1024K output, image / video input

**Configuration:**

```lua
api_key = {
  volcengine_coding_plan = 'uuid-of-your-account',  -- or a list of keys for rotation
}
```

**Notes:**

- Coding-plan quotas are per-account; quota-exhausted errors put a key on cooldown for `quota_cooldown` (see [Multiple API Keys per Provider](configuration.md#multiple-api-keys-per-provider-rotation))
- Supports streaming and thinking mode
- Honours `reasoning_effort`: the session's level (config `reasoning_effort`, default `high`, changed per session with `/reasoning`) is forwarded as `reasoning_effort`. Ark accepts `none`, `minimal`, `low`, `medium`, `high`, `xhigh` and `max`, and maps the levels a given model does not implement to the nearest equivalent. When the level is cleared the field is omitted and the model keeps its own default depth (`high` for Doubao, `medium` for the 2.0 models, `max` for GLM)
- `thinking.type` is always `enabled`: some models (e.g. `glm-5.3-flash`) no longer accept `disabled`, so use `reasoning_effort = 'none'` to turn thinking off
- `deepseek-v4.1-flash-economy` is the cost-optimised tier of DeepSeek V4.1 Flash: identical weights and results, slower generation, so it keeps the same 384K `max_tokens` ceiling
- `deepseek-v4.1-flash-1214` is the 1214 snapshot of DeepSeek V4.1 Flash: 1049K context, 384K output ceiling (sent as `max_tokens`, like the other DeepSeek entries in the plan)
- Every selectable id sends its own `max_tokens` ceiling taken from the plan's model listing: 1024K for `kimi-k3.1-pro`, 384K for the five DeepSeek entries, 256K for the Doubao Seed 2.1 models and `doubao-seed-evolving`, 128K for `doubao-seed-2.0-mini` and the three GLM models. Ids the plan adds later fall back to 4096

### 21. MiMo Token Plan

[Xiaomi MiMo](https://www.xiaomimimo.com/) - token-plan subscription endpoint

```lua
provider = 'xiaomi_token_plan'
model = 'mimo-v2.5-pro'
```

**Configuration:**

```lua
api_key = {
  xiaomi_token_plan = 'xxxxxxxx-xxxx-xxxx',
}
```

**Notes:**

- Available models: `mimo-v2.5-pro`, `mimo-v2.5`, `mimo-v2-pro`, `mimo-v2`
- Supports thinking mode (`thinking.type = 'enabled'`)

### 22. Bailian Coding Plan

[Alibaba Cloud Coding Plan](https://www.aliyun.com/product/bailian) - subscription-based coding endpoint (`coding.dashscope.aliyuncs.com`)

```lua
provider = 'aliyuncs_coding_plan'
model = 'qwen3.5-plus'
```

**Available Models:**

- `qwen3.6-plus`, `qwen3.5-plus`, `qwen3-max-2026-01-23`
- `qwen3-coder-next`, `qwen3-coder-plus`
- `kimi-k2.5`, `glm-5`, `glm-4.7`, `MiniMax-M2.5`

**Configuration:**

```lua
api_key = {
  aliyuncs_coding_plan = 'sk-xxxxxxxxxxxx',
}
```

### 23. Bailian Coding Plan (Anthropic)

Same service as `aliyuncs_coding_plan` above, but speaks the Anthropic protocol.

```lua
provider = 'aliyuncs_coding_plan_anthropic'
model = 'qwen3.5-plus'
```

**Configuration:**

Shares the `aliyuncs_coding_plan` key - no extra key needed:

```lua
api_key = {
  aliyuncs_coding_plan = 'sk-xxxxxxxxxxxx',
}
```

{: .warning }

> This provider uses the `anthropic` protocol instead of the default OpenAI protocol.

### 24. OpenCode

[OpenCode Console](https://opencode.ai/docs/console/models/) - pay-as-you-go gateway with OpenCode's curated model list

```lua
provider = 'opencode'
model = 'glm-5.3'
```

**Configuration:**

```lua
api_key = {
  opencode = 'oc_sk_xxxxxxxxxxxx',  -- or a list of keys for rotation
}
```

**Notes:**

- Console is a gateway: the same model can be served over Chat Completions, Responses, Anthropic Messages or Gemini, and Console translates the protocols a model does not speak natively. This provider always uses Chat Completions (`/inference/openai/v1/chat/completions`), which is the one chat.nvim parses for `reasoning_content`; a model that is Responses- or Messages-native still streams its thinking back through the gateway
- Available models are fetched from `https://opencode.ai/inference/v1/models`. The list is public, so it loads before a key is configured; with a key it narrows to what that workspace can use
- Every request sends `x-opencode-session` (the session id), which is what the gateway routes on and keys its prompt cache on, and identifies itself with a `chat.nvim` user agent
- Requests are pinned to HTTP/1.1 (`--http1.1`). curl would otherwise negotiate HTTP/2 over ALPN, and the gateway's proxy resets long-lived h2 streams mid-response — curl exits with code 92 and the whole turn is lost. An SSE response gains nothing from multiplexing, so 1.1 costs nothing here
- Honours `reasoning_effort` only for models whose catalog entry declares `capabilities.reasoning.supported`: one endpoint serves both reasoning and plain models, and the gateway fails the whole request with a 400 on an unrecognised argument rather than ignoring it. Before the catalog arrives no model matches, so the level is omitted and the model keeps its own default depth
- Free-tier chat models are only callable from within OpenCode; other clients get HTTP `403` even with a valid key. Use paid models, or `opencode_go` below

### 25. OpenCode Go

[OpenCode Go](https://opencode.ai/docs/console/go/) - subscription (Go / Go Plus / Go Teams) endpoint on the same gateway

```lua
provider = 'opencode_go'
model = 'glm-5.3'
```

**Configuration:**

```lua
api_key = {
  opencode_go = 'oc_sk_xxxxxxxxxxxx',  -- or a list of keys for rotation
}
```

**Notes:**

- Identical wire format to `opencode`, but served from `/inference/go`, and billed against the Go allowance instead of the workspace balance. **A Console key does not spend Go quota and vice versa**, so the two have separate `api_key` fields even when the same key value is used
- Available models are fetched from `https://opencode.ai/inference/go/v1/models`
- Go documents a client-side profile: send typical coding-agent traffic, identify with a real user agent rather than a generic HTTP-library one, and send a stable `x-opencode-session` per conversation so routing and prompt caching can be optimised. All three are done here
- Honours `reasoning_effort` under the same catalog gate as `opencode`
- Requests are pinned to HTTP/1.1 (`--http1.1`), same reason as `opencode`: an h2 stream reset mid-response surfaces as curl exit code 92 and costs the turn
- Keys Go does not cover (no active subscription, or a model outside the plan) return HTTP `403`; usage against the 5-hour / weekly / monthly limits is reported in `opencode.allowance` on each response
- The 5-hour, weekly and monthly meters are also shown as the last pill of the input window title (`5h 30% · 7d 50% · 1m 62%`), read from `https://opencode.ai/inference/go/v1/usage` and refreshed in the background. All three are listed because the monthly ceiling is what a long stretch of work eventually hits while the two short windows are 20% and 50% of it; a limit missing from the answer drops out of the pill instead of being filled in from a neighbour. See [Quota Meters](./usage/#quota-meters)

### 26. BigModel Coding Plan

[BigModel Coding Plan](https://bigmodel.cn/glm-coding) - GLM Coding Plan subscription endpoint (`open.bigmodel.cn/api/coding/paas/v4`)

```lua
provider = 'bigmodel_coding_plan'
model = 'glm-5.4'
```

**Available Models:**

- `glm-5.4` - Flagship model, 1M context, 128K output
- `glm-5.3` - Previous flagship, 1M context, 128K output
- `glm-5.3-flash` - Fast multimodal model, 1M context, 128K output

**Configuration:**

```lua
api_key = {
  bigmodel_coding_plan = 'xxxxxxxx-xxxx-xxxx',  -- or a list of keys for rotation
}
```

**Notes:**

- The coding-plan endpoint is **not** the standard one. `bigmodel` uses `open.bigmodel.cn/api/paas/v4`, which bills your account balance; the coding plan must go through `open.bigmodel.cn/api/coding/paas/v4` or the subscription quota is not used
- Coding-plan keys are a separate class from standard API keys on the BigModel console, so this provider has its own `api_key` field — a standard `bigmodel` key does not spend coding-plan quota and vice versa
- `thinking.type` is always `enabled`: GLM-5.3 / GLM-5.4 reject `disabled` outright, so the depth is chosen through `reasoning_effort` instead
- Honours `reasoning_effort`: the session's level (config `reasoning_effort`, default `high`, changed per session with `/reasoning`) is forwarded as-is. The plan accepts `low`, `high` and `max`, and any unset or unknown value falls back to the model's own default depth (`max`). `''` omits the field entirely
- Supports streaming, tool calls and streaming tool-call arguments (`tool_stream = true`)
- The 5-hour and weekly meters are also shown as the last pill of the input window title (`5h 22% · 7d 41%`), read from `https://open.bigmodel.cn/api/monitor/usage/quota/limit` and refreshed in the background. The windows are told apart by `type` + `unit` + `number` (`TOKENS_LIMIT` with `unit` 3 / `number` 5 is the five-hour pool, `unit` 6 / `number` 1 the weekly one), so a pool missing from the list drops out of the pill instead of being filled in from its neighbour; the `TIME_LIMIT` MCP/tool allowance in the same list is not a token window and stays out. This route takes the **raw** api key in `Authorization` — a `Bearer` prefix answers `401` — and a `success: false` body counts as a failed fetch. See [Quota Meters](./usage/#quota-meters)

### 27. MiniMax

[MiniMax](https://platform.minimaxi.com/) - MiniMax pay-as-you-go OpenAI-compatible endpoint (`api.minimax.cn/v1`)

```lua
provider = 'minimax'
model = 'MiniMax-M4'
```

**Available Models:**

- `MiniMax-M4` - Flagship 2.74T multimodal model, 1M context, 128K default output
- `MiniMax-M4-Highspeed` - Same model at 2–3× output speed (pay-as-you-go only)
- `MiniMax-M3.1-Flash` - Fast multimodal Frontier Coding model, 1M context
- `MiniMax-M3` - Previous Frontier Coding model, 1M context
- `DeepSeek-Flash` - Third-party DeepSeek V4.1 Flash, 1M context, switchable thinking

**Configuration:**

```lua
api_key = {
  minimax = 'xxxxxxxx-xxxx-xxxx',  -- or a list of keys for rotation
}
```

**Notes:**

- Bills the account balance. M Plan subscription keys are a **separate key class** drawing on the subscription quota, so they live in the `minimax_m_plan` provider instead of sharing this field
- `MiniMax-M4-Highspeed` is pay-as-you-go only: an M Plan subscription key fails on it. Pooling the two key types into one `api_key` rotation would spend whichever quota the round-robin happened to pick and fail the other half of the requests, so they never mix
- `thinking.type` is always `adaptive`: M4 / M4-Highspeed / M3.1-Flash reject `disabled` outright, and M3 accepts `adaptive` too, so one value covers the whole list
- Honours `reasoning_effort`: the session's level (config `reasoning_effort`, default `high`, changed per session with `/reasoning`) is forwarded as-is. MiniMax accepts `low`, `medium`, `high`, `xhigh` and `max`, defaults to `max` when omitted, and ignores the field on `MiniMax-M3`. `''` omits the field entirely
- Output ceiling is sent as `max_completion_tokens` (the field MiniMax recommends for new integrations, replacing the legacy `max_tokens`): 128K for the MiniMax models, 64K for `DeepSeek-Flash` with thinking on, 4096 for unknown ids. Thinking tokens count against this ceiling
- Supports streaming, tool calls and multimodal (image/video) input
- The Anthropic-compatible endpoint (`api.minimax.cn/anthropic`) is **not** used by this provider — it speaks the OpenAI protocol

### 28. MiniMax M Plan

[MiniMax M Plan](https://platform.minimaxi.com/) - MiniMax M Plan subscription endpoint (`api.minimax.cn/v1`)

```lua
provider = 'minimax_m_plan'
model = 'MiniMax-M4'
```

**Available Models:**

- `MiniMax-M4` - Flagship 2.74T multimodal model, 1M context, 128K default output
- `MiniMax-M3.1-Flash` - Fast multimodal Frontier Coding model, 1M context
- `MiniMax-M3` - Previous Frontier Coding model, 1M context
- `DeepSeek-Flash` - Third-party DeepSeek V4.1 Flash, 1M context, switchable thinking

**Configuration:**

```lua
api_key = {
  minimax_m_plan = 'xxxxxxxx-xxxx-xxxx',  -- or a list of keys for rotation
}
```

**Notes:**

- The endpoint is the **same** as the pay-as-you-go `minimax` provider — only the key differs. What makes this a separate provider is the quota: M Plan keys draw on the subscription, and the two key classes are not interchangeable
- `MiniMax-M4-Highspeed` is deliberately absent: it is pay-as-you-go only and an M Plan subscription key fails on it
- Request body, `thinking.type`, `reasoning_effort` forwarding and the `max_completion_tokens` ceilings are identical to `minimax` — only the `api_key` field and the model list differ
- Pick the provider that matches the key you own: `minimax` for a pay-as-you-go key, `minimax_m_plan` for an M Plan subscription key
- Declares `display_name = 'MiniMax M Plan'` (like every built-in provider), so the prompt window title, the picker row, the `GET /providers` listing and the `/status` reply read the readable name while sessions, `api_key`, key rotation and the quota snapshot keep using `minimax_m_plan`
- The 5-hour and weekly meters are also shown as the last pill of the input window title (`5h 8% · 7d 19%`), read from `https://api.minimax.cn/backend/account/token_plan/remains_percent` with the subscription key and refreshed in the background. The `general` pool is used, a window reported as not applicable (`status` 3, e.g. the 5-hour window on a Scale plan) is dropped from the pill, and a `base_resp.status_code` of `1016` / `1003` keeps the previous numbers. See [Quota Meters](./usage/#quota-meters)
- The pay-as-you-go `minimax` provider shows no pill: its key bills the account balance, so the same endpoint answers `1016` / `1003` for it, and neither `minimax` key class declares a `balance` spec

---

## Provider Selection

### Using Configuration

Set default provider in your configuration:

```lua
require('chat').setup({
  provider = 'deepseek',
  model = 'deepseek-v4-pro',
  api_key = {
    deepseek = 'sk-xxxxxxxxxxxx',
  },
})
```

### Using Picker

Switch providers dynamically using the picker:

```vim
:Picker chat_provider
" or use the keybinding
<Leader>fp
```

### Using Model Picker

Select a model for the current provider:

```vim
:Picker chat_model
" or use the keybinding
<Leader>fm
```

---

## Protocols

Protocols handle parsing of API responses. chat.nvim supports multiple protocols:

### OpenAI Protocol (Default)

Most AI services use OpenAI-compatible API format. This is the default protocol for all built-in providers.

**Response Format:**

```json
{
  "choices": [
    {
      "message": {
        "role": "assistant",
        "content": "Response text"
      }
    }
  ]
}
```

### Anthropic Protocol

Used by Claude. The `anthropic` provider automatically uses this protocol.

**Response Format:**

```json
{
  "content": [
    {
      "type": "text",
      "text": "Response text"
    }
  ]
}
```

### Gemini Protocol

Used by Gemini. The `gemini` provider automatically uses this protocol.

**Response Format:**

```json
{
  "candidates": [
    {
      "content": {
        "parts": [
          {
            "text": "Response text"
          }
        ]
      }
    }
  ]
}
```

---

## Custom Providers

You can create custom providers for AI services not in the built-in list.

### Creating a Custom Provider

Create a file at `~/.config/nvim/lua/chat/providers/<provider_name>.lua`:

```lua
-- ~/.config/nvim/lua/chat/providers/my_provider.lua
local M = {}
local job = require('job')
local curl = require('chat.curl')
local sessions = require('chat.sessions')
local tokens = require('chat.tokens')

function M.available_models()
  return {
    'model-1',
    'model-2',
    'model-3',
  }
end

function M.request(opt)
  -- tokens.next() supports both a single key and a list of keys
  -- (rotated round-robin, failing keys skipped automatically)
  local api_key, key_index = tokens.next('my_provider')
  if not api_key then
    return nil
  end

  local body = vim.json.encode({
    model = sessions.get_session_model(opt.session),
    messages = opt.messages,
    stream = true,
    stream_options = { include_usage = true },
    tools = require('chat.tools').request_tools(opt.session),
  })

  local cmd = curl.build_request({
    url = 'https://api.example.com/v1/chat/completions',
    method = 'POST',
    headers = {
      'Content-Type: application/json',
      'Authorization: Bearer ' .. api_key,
    },
    stdin_body = true,
  })

  local jobid = job.start(cmd, {
    on_stdout = opt.on_stdout,
    on_stderr = opt.on_stderr,
    on_exit = opt.on_exit,
  })
  -- bind the job so token errors cool down the key actually used
  tokens.bind(jobid, 'my_provider', key_index)
  job.send(jobid, body)
  job.send(jobid, nil)
  sessions.set_session_jobid(opt.session, jobid)

  return jobid
end

-- Optional: specify custom protocol (defaults to 'openai')
-- M.protocol = 'anthropic'

return M
```

### Required Functions

A provider module must implement:

1. **`available_models()`** - Return a list of available model names
2. **`request(opt)`** - Send HTTP request and return job ID

### Optional Fields

- **`protocol`** - Specify which protocol to use (default: `openai`)
- **`display_name`** - Readable name shown instead of the module name in the prompt window title, the picker row, the `GET /providers` listing and the `/status` reply. Every built-in provider declares one (`openai` → `OpenAI`, `opencode_go` → `OpenCode Go`, `aliyuncs_coding_plan_anthropic` → `Bailian Coding Plan (Anthropic)`), so the pill never falls back to a module name you did not write yourself. Rendering only: the module name stays the value stored in a session, the key in `api_key`, the argument of `/provider <name>` and the key of the quota snapshot cache. A module without it — or with a blank/non-string value — shows the module name:

```lua
-- Optional: how the provider reads in the UI
M.display_name = 'My Provider'
```

- **`usage`** - Usage windows shown as the last pill of the input window title. Declaring it makes the prompt title show the allowance windows of the subscription — one entry per window the endpoint publishes:

```lua
-- Optional: subscription quota meters (see Usage → Quota Meters)
M.usage = {
  url = 'https://api.example.com/usage',
  -- Either one entry per meter found under payload.usage[<key>].percent;
  -- list only the windows you want shown (`opencode_go` lists all three,
  -- including the monthly `1m` ceiling).
  meters = {
    { key = 'rolling', label = '5h' },
    { key = 'weekly', label = '7d' },
    { key = 'monthly', label = '1m' },
  },
  -- ... or a reader for a payload that does not fit that layout, returning
  -- { label, percent } entries
  -- parse = function(payload) ... end,
  -- ... and, when the endpoint does not take a bearer token, the headers to
  -- send instead of the `Authorization: Bearer <key>` default
  -- headers = function(api_key) return { 'Authorization: ' .. api_key } end,
}
```

The URL is fetched in the background with the first configured api key (peeked, never consumed from the rotation), cached for a minute, and repainted once the answer arrives. `Authorization: Bearer <key>` is the default; declare `headers(api_key)` for an endpoint that wants something else, as `bigmodel_coding_plan` does — its monitor route answers a `Bearer` prefix with `401`. `Content-Type: application/json` is always sent. A provider declaring neither this nor `balance` contributes no pill, and a `parse` that raises yields no pill instead of an error in the title builder.

- **`balance`** - Account balance, shown as the last pill of the input window title instead of the windows. This is what a pay-as-you-go key publishes; declaring both `usage` and `balance` is legitimate and gets two independent caches, with the windows winning the pill:

```lua
-- Optional: account balance meter (see Usage → Quota Meters)
M.balance = {
  url = 'https://api.example.com/user/balance',
  -- Normalise the payload to one balance object. Amounts stay the strings
  -- the endpoint wrote; `available = false` is the provider's own
  -- "calls are refused" state and is forwarded, not derived.
  parse = function(payload)
    return {
      available = payload.is_available ~= false,
      currency = payload.currency,
      total = payload.total_balance,
      granted = payload.granted_balance,     -- optional
      topped_up = payload.topped_up_balance, -- optional
    }
  end,
  -- headers = function(api_key) return { ... } end,  -- same as in `usage`
}
```

The amount renders as `¥110.00` when the currency has a glyph (`CNY`, `USD`, `EUR`, `GBP`, `JPY`) and as `HKD 55.00` when it does not; the curl, TTL, in-flight guard, key handling and repaint are the ones `usage` uses.

### Using Custom Provider

After creating the provider file, configure it in your setup:

```lua
require('chat').setup({
  provider = 'my_provider',
  model = 'model-1',
  api_key = {
    my_provider = 'your-api-key-here',  -- or a list of keys for rotation
  },
})
```

---

## Custom Protocols

If you need a custom protocol, create a file at `~/.config/nvim/lua/chat/protocol/<protocol_name>.lua`:

```lua
-- ~/.config/nvim/lua/chat/protocol/my_protocol.lua
local M = {}

local log = require('chat.log')
local sessions = require('chat.sessions')

local sse_buffers = {}

function M.on_stdout(id, data)
  vim.schedule(function()
    for _, line in ipairs(data) do
      if vim.startswith(line, 'data:') then
        local v = line:sub(6)
        if v:sub(1, 1) == ' ' then
          v = v:sub(2)
        end
        table.insert(sse_buffers, v)
      elseif line == '' then
        if #sse_buffers > 0 then
          local text = table.concat(sse_buffers, '\n')
          sse_buffers = {}
          if vim.trim(text) ~= '[DONE]' then
            local ok, chunk = pcall(vim.json.decode, text)
            if ok and chunk and chunk.choices and #chunk.choices > 0 then
              local choice = chunk.choices[1]
              if choice.delta and choice.delta.content then
                -- Stream content to the session
                sessions.on_progress(id, choice.delta.content)
              end
              if chunk.usage then
                sessions.set_progress_usage(id, chunk.usage)
              end
            end
          end
        end
      end
    end
  end)
end

function M.on_stderr(id, data)
  vim.schedule(function()
    for _, line in ipairs(data) do
      log.debug(string.format('jobid %d, stderr %s', id, line))
    end
  end)
end

function M.on_exit(id, code, signal)
  vim.schedule(function()
    local session = sessions.get_progress_session(id)
    if code == 0 and signal == 0 then
      sessions.on_progress_done(id)
      if session then
        sessions.on_complete(session, id)
      end
    end
    sessions.on_progress_exit(id, code, signal)
  end)
end

return M
```

### Protocol Functions

| Function                  | Description                                    |
| ------------------------- | ---------------------------------------------- |
| `on_stdout(id, data)`     | Handle stdout data from curl (SSE stream lines) |
| `on_stderr(id, data)`     | Handle stderr data                             |
| `on_exit(id, code, signal)` | Handle request completion                     |

### Key Session API Calls

Within protocol functions, use these `sessions` module functions:

| Function                                  | Description                                          |
| ----------------------------------------- | ---------------------------------------------------- |
| `sessions.on_progress(id, content)`       | Stream a text chunk to the UI                        |
| `sessions.on_progress_tool_call(id, tc)`  | Handle a tool call delta                             |
| `sessions.on_progress_done(id)`           | Mark the stream as done                              |
| `sessions.on_complete(session, id)`       | Trigger post-completion logic (e.g. tool results)    |
| `sessions.on_progress_exit(id, code, sig)`| Clean up progress state on exit                      |
| `sessions.get_progress_session(id)`       | Get the session object from job ID                   |
| `sessions.set_progress_usage(id, usage)`  | Set token usage for the request                      |

See `lua/chat/protocol/openai.lua` for reference implementation.

---

## API Key Configuration

### Single Provider

```lua
require('chat').setup({
  provider = 'deepseek',
  api_key = {
    deepseek = 'sk-xxxxxxxxxxxx',
  },
})
```

### Multiple Providers

```lua
require('chat').setup({
  provider = 'deepseek',  -- Default provider
  api_key = {
    deepseek = 'sk-xxxxxxxxxxxx',
    github = 'github_pat_xxxxxxxx',
    openai = 'sk-xxxxxxxxxxxx',
    anthropic = 'sk-ant-xxxxxxxxxxxx',
  },
})
```

### Multiple Keys per Provider

Any provider key also accepts a **list of keys**. Requests are rotated round-robin across the list, and keys that hit rate limits or quota errors are put on cooldown automatically:

```lua
require('chat').setup({
  provider = 'volcengine_coding_plan',
  api_key = {
    volcengine_coding_plan = {
      'uuid-of-account-1',
      'uuid-of-account-2',
    },
    deepseek = 'sk-xxxxxxxxxxxx',  -- single key keeps the old behavior
  },
})
```

See [Multiple API Keys per Provider](configuration.md#multiple-api-keys-per-provider-rotation) for cooldown options (`token_cooldown`, `quota_cooldown`) and error classification details.

### Environment Variables

You can also use environment variables:

```lua
require('chat').setup({
  api_key = {
    deepseek = os.getenv('DEEPSEEK_API_KEY'),
    openai = os.getenv('OPENAI_API_KEY'),
  },
})
```

---

## Switching Providers

### Method 1: Configuration

Change the default provider in configuration:

```lua
require('chat').setup({
  provider = 'openai',
  model = 'gpt-4o',
})
```

### Method 2: Picker

Use the picker to switch providers interactively:

```vim
:Picker chat_provider
```

Select the provider you want to use, and it will be applied to the current session.

### Method 3: Model Picker

Use the model picker to select a model for the current provider:

```vim
:Picker chat_model
```

This will show all available models for the current provider.

---

## Provider-Specific Notes

### DeepSeek

- **Default model**: `deepseek-v4-pro`
- **API Base**: `https://api.deepseek.com`
- **Supports**: Streaming, function calling, thinking mode

### OpenAI

- **Default model**: `gpt-4o`
- **API Base**: `https://api.openai.com`
- **Supports**: Streaming, function calling, vision

### Claude

- **Default model**: `claude-3-5-sonnet-20241022`
- **API Base**: `https://www.anthropic.com`
- **Protocol**: Uses `anthropic` protocol (not OpenAI-compatible)
- **Supports**: Streaming, function calling

### Gemini

- **Default model**: `gemini-1.5-flash`
- **API Base**: `https://generativelanguage.googleapis.com`
- **Protocol**: Uses `gemini` protocol (not OpenAI-compatible)
- **Supports**: Streaming, function calling, vision

### Ollama

- **Default model**: `llama2`
- **API Base**: `http://localhost:11434`
- **No API key required**: Runs locally
- **Supports**: Streaming, function calling

---

## Troubleshooting

### API Key Issues

{: .warning }

> Make sure your API key is correct and has the necessary permissions.

**Test your API key:**

```bash
# DeepSeek
curl https://api.deepseek.com/v1/models \
  -H "Authorization: Bearer sk-xxxxxxxxxxxx"

# OpenAI
curl https://api.openai.com/v1/models \
  -H "Authorization: Bearer sk-xxxxxxxxxxxx"
```

### Provider Not Found

If you get "Provider not found" error:

1. Check the provider name is correct
2. Ensure the provider file exists in `lua/chat/providers/`
3. Verify the provider module returns the correct functions

### Protocol Errors

If you get protocol-related errors:

1. Check if the provider uses a custom protocol
2. Ensure the protocol file exists in `lua/chat/protocol/`
3. Verify the protocol module implements all required functions

---

## Next Steps

- [Tools](./tools/) - Explore available tools
- [Usage](./usage/) - Learn how to use chat.nvim
- [Memory System](./memory/) - Learn about the memory system

