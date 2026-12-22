# 008 - ASR 子系统(语音转写)

**状态:** design — 方案成型,未排期,暂不实现

## 动机

chat.nvim 现在能"听"到什么?

- **IM 语音只能降级成占位符。** `lua/chat/integrations/weixin/message.lua`
  里 `get_text()` 遇到没有 server-side 转写的 voice item 时写 `[voice]`,
  telegram 的 `voice` 与 lark 的 `audio` 同理(`telegram/poll.lua:191`、
  `lark/poll.lua:355`)。也就是说用户发一条语音,模型只看到一个 `[voice]`,
  答不了。
- **没有本地入口。** 在编辑器里录一段话(或有一个音频文件)没有办法交给模型,
  HTTP API 也没有转写端点。

这两条都是**现有代码里已经记录的缺口**,不是新造需求。

## 方案

一句话:**把 ASR 做成与 `providers/` 平行的独立子系统 `chat.asr`,
引擎以"扁平文件即插件"的方式扩展,对外只暴露一个 `transcribe()` 约定,
由 skill / HTTP / IM 三个入口统一调用。**

### 1. 分层

```text
入口层     /asr skill      HTTP POST /asr      IM 语音钩子 (telegram/weixin/lark)
              \                 |                    /
协议层           chat.asr  (loader: list / exists / transcribe / normalize)
                          /           |            \
引擎层         asr/openai.lua   asr/siliconflow.lua   asr/whisper_cpp.lua  … (flat)
基础设施         chat.curl  chat.tokens  chat.job  chat.log  chat.config
```

ASR 放 `lua/chat/asr/`,**不是** `providers/`:LLM provider 的约定是流式对话,
ASR 的输入输出是音频二进制到文本,语义完全不同。塞进 `providers/` 会同时
破坏 `/provider` 选择器、`api_key` 查找语义和 HTTP `GET /providers`。

### 2. 文件布局

```text
lua/chat/
├── asr.lua                 # loader + 调度 + 结果归一化(唯一对外入口)
└── asr/
    ├── openai.lua          # /v1/audio/transcriptions,base_url 可覆盖
    ├── siliconflow.lua     # 复用 openai 形态,默认 url/model 不同
    ├── volcengine.lua      # 签名/表单不同的厂商
    └── whisper_cpp.lua     # 本地 server (/inference)
```

规则同 3.3:一个文件对应一个引擎,没有子目录,没有 `init.lua`;
文件名就是 `config.asr.engine` 使用的名字。

### 3. 引擎接口约定

```lua
local M = {}
M.display_name = 'OpenAI Whisper'

--- 引擎当前是否可用(凭据/二进制是否存在)
---@return boolean
function M.available() end

--- 发起一次转写,异步,不阻塞 UI
---@param opt table
---  audio     string    音频文件绝对路径(已落盘)
---  format    string    'mp3'|'wav'|'ogg'|'m4a'|'webm' …
---  language  string|nil
---  model     string|nil
---  timeout   integer|nil
---  on_result fun(result table)   -- { text, language, duration, segments }
---  on_error  fun(msg string)
---@return boolean started
function M.transcribe(opt) end

return M
```

关键点:

- 引擎只接收**已落盘的路径**,不接收字节流。来源差异(HTTP 上传、IM CDN 下载、
  本地文件)都在 loader 里落成临时文件,引擎代码因此简单,也能直接用
  `curl -F file=@...`。
- 引擎自己用 `curl.build_request` + `job.start`,但**不直接 notify**;
  结果一方面回调,一方面由 loader 统一写日志 —— 这样测试可以注入假引擎。
- `available()` 供 HTTP `GET /asr` 与 `/asr status` 使用,避免"选完才发现没配 key"。

### 4. loader `lua/chat/asr.lua`

```lua
M.list()                -- 扫描 lua/chat/asr/*.lua 并排序(runtime file,含用户自带引擎)
M.exists(name)          -- pcall(require, 'chat.asr.' .. name)
M.available_engines()   -- { { name, display_name, available } }
M.transcribe(opt)       -- 顶层调度
M.normalize(raw)        -- 各引擎响应 → { text, language, duration, segments }
```

`M.transcribe` 的职责:

| 步骤 | 说明 |
| --- | --- |
| 选引擎 | `opt.engine or config.asr.engine`,缺省取第一个 `available()` 的 |
| 大小/参数检查 | 超过 `max_bytes` 直接报错,不发请求 |
| 临时文件 | 来源是字节流时写 `vim.fn.tempname() .. '.' .. fmt`,回调后删除 |
| 超时 | 超时回调 `on_error('timeout')`,文案复用 `curl.ERRORS[28]` |
| 落盘(可选) | 开 `asr.save_dir` 后把文本旁挂到 `{storage_dir}/asr/` |

错误消息要人话,风格对齐 `protocol/init.lua` 的 `failure_reason()`。

### 5. 配置形态

```lua
asr = {
  enable = true,
  engine = 'openai',            -- lua/chat/asr/<name>.lua
  language = 'zh',              -- '' = 自动
  model = '',                   -- 空 = 引擎默认
  max_bytes = 25 * 1024 * 1024, -- 对齐 OpenAI 音频上限
  timeout = 120,                -- 秒,传 curl --max-time
  -- 凭据复用现有 api_key 表,不新开一套:
  --   api_key = { openai = 'sk-...' }
  key_provider = { whisper_cpp = nil, siliconflow = 'siliconflow' },
  engines = {                   -- 每引擎覆盖
    openai = { base_url = 'https://api.openai.com/v1' },
    whisper_cpp = { base_url = 'http://127.0.0.1:8080' },
  },
  im = { enable = true, engine = nil },  -- IM 语音自动转写
}
```

`tokens.next()` / `tokens.bind(jobid, provider, key_index)` 直接复用,
**多 key 轮转与限流冷却不用另写一套**。

### 6. HTTP 接口

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| `GET` | `/asr` | `{ engines = [{name, display_name, available, is_default}] }` |
| `POST` | `/asr` | 原始音频 body → `{ text, language, duration, engine, model }` |
| `POST` | `/session/:id/asr` | 转写后 `queue.push` 入队(`origin='http'`),`{ text, handed_off = true }` |

`POST /asr` 沿用已有上传接口的习惯,不引入新约定:

```http
POST /asr?engine=openai&language=zh
X-API-Key: <http.api_key>
X-Filename: voice.ogg          # 决定 format,缺省按 Content-Type 猜
Content-Type: audio/ogg

<二进制 body>
```

### 7. 实施前必须补齐的两个基础设施缺口(已核对代码)

1. **`curl.lua` 没有 multipart。** `M.build_request` 目前只有 `-d` /
   `--data-binary`;OpenAI `/v1/audio/transcriptions` 需要
   `-F file=@path -F model=...`。要加一个选项:

   ```lua
   opts.form = { { 'file', '@' .. path }, { 'model', 'gpt-4o-transcribe' } }
   -- 生成 -F 'file=@/tmp/x.ogg' -F 'model=...'
   ```

   纯增量,不影响现有调用方;`test/curl_spec.lua` 追加用例。

2. **HTTP server 没有 body 上限。** `http/init.lua` 按 `content-length`
   把整个 body 拼进内存(`table.concat(chunks)`),音频很容易 OOM:

   ```lua
   http = { max_body_bytes = 26 * 1024 * 1024 }  -- 超限 413
   ```

   在 `routes.handle_request` 里统一前置检查 —— 对全接口生效,不只是 ASR。

### 8. 入口

**A. `/asr` skill**(新命令,走 5.1 的"新增 slash skill"同步)

```text
/asr <file>           转写相对 cwd 的文件
/asr engine <name>    切换引擎
/asr status           当前引擎、可用性、语言、大小上限
```

`origin` 用 `skills.dispatch` 的 ctx(`local` / `http`),通过 `notify(ctx, ...)`
回写正确通道。

**B. IM 语音钩子**:`weixin/message.lua:156-171` 的 `VOICE_PLACEHOLDER` 分支、
telegram 的 `voice`、lark 的 `audio`:

```lua
-- item.text 为空 → 下载音频 → asr.transcribe → 成功用转写文本,失败才落回 '[voice]'
```

**C. 工具**(可选,阶段四):`transcribe_audio` 让模型主动转写工作区里的音频。
代价是工具计数要在 5 处同步(`README.md`、`docs/tools/index.md`、
`docs/usage/index.md`、`docs/index.md`、`doc/chat.txt`),可以后置。

### 9. 分阶段

| 阶段 | 内容 | 依赖 |
| --- | --- | --- |
| P0 | `curl.lua` 的 `opts.form`;`http.max_body_bytes` + 413 | 无(可独立提交) |
| P1 | `chat.asr` loader + `asr/openai.lua` + config + 测试 | P0 |
| P2 | `GET/POST /asr`、`POST /session/:id/asr`、`/asr` skill | P1 |
| P3 | IM 语音钩子(weixin → telegram → lark) | P1 |
| P4 | `asr/siliconflow.lua`、`asr/whisper_cpp.lua`;可选 `transcribe_audio` 工具 | P1 |

## 设计决策

1. **子系统独立于 `providers/`。** 接口语义不同(音频→文本 vs 流式对话),
   混进去会破坏 `/provider`、`api_key` 查找、`GET /providers` 三处语义。
2. **引擎接口只收路径,不收字节流。** 来源差异集中在 loader,引擎才能保持
   20 行级别;也直接支持 curl 的 `-F file=@`。
3. **不新开凭据体系。** 复用 `config.api_key` + `chat.tokens`,
   多 key 轮转/冷却白拿。
4. **引擎不 notify。** 结果走回调 + loader 日志,测试可注入假引擎
   (参照 `tokens._clock` 的注入风格,loader 提供 `M._engines` 覆盖入口)。
5. **不做 CLI 引擎接受任意命令。** 若做本地 CLI 引擎,argv 必须硬编码在
   引擎文件里(与 curl 同级),绝不接受模型或请求传入的命令 —— 守住 3.2.1。

## 风险 / 未决问题

- **`/asr engine <name>` 作用域未定**:会话级(与 `/provider` 对齐、不改全局
  配置)还是写全局 `config.asr.engine`?倾向会话级。
- **默认引擎未定**:倾向 `openai`,凭据走 `api_key.openai`。
- **body 上限是全接口行为变更**:`http.max_body_bytes` 一旦生效,
  现有上传接口(`POST /session/:id/upload`)也会受 413 约束,要给出默认值与
  文档说明,避免"升级后上传大文件失败"的意外。
- **大小检查的两处口径**:`asr.max_bytes`(音频)与 `http.max_body_bytes`
  (请求体)各自独立,默认值要有明显大小关系,否则用户会看到先 413 再 400。
- **`segments` 是否要进消息**:目前想法是不进 content,只留文本;
  与 003 的原则一致(提示走 metadata,不污染 content)。
- 转写文本写回 IM 会话时会经过模型,**用户可见的来源标注**
  (是原话还是转写)尚未想清楚,可能需要在消息里加一个标记位。

## 测试要点

```text
test/asr_spec.lua        loader: list/exists/缺省引擎选择/超限拒绝/临时文件清理
test/asr_engine_spec.lua 假引擎注入 + curl 命令断言(form/multipart、timeout、header)
test/curl_spec.lua       新增 opts.form 用例(既有文件,追加)
test/http_routes_spec.lua POST /asr(401、413、未知引擎 400)、GET /asr
test/asr_im_spec.lua     IM 语音:有转写 / 无转写 两条分支
```

- 引擎层**不发真实网络请求**,用可注入的运行器。
- 照规矩 `config.setup({ storage_dir = temp })` 起隔离环境,`tearDown` 清理。
- headless 测试禁键盘模拟(6.4)。

## 落地时的文档同步清单(同一 commit)

- `docs/asr.md`(新页,`nav_order`)
- `docs/configuration.md`(`asr.*` 段 + Complete Configuration Example)
- `docs/api/http.md`(Endpoint Details + Overview 表格)、`docs/api/index.md`
- `docs/usage/index.md`(Built-in Skills 加 `/asr`)
- `doc/chat.txt`(`5.4 Skills`、`chat-*-configuration`、`8. HTTP API`、CONTENTS)
- `README.md` / `docs/index.md`(若 headline / feature card 提及语音输入)
- 工具计数仅在阶段四(加 `transcribe_audio`)才需要改

