# 009 - 多模态输入(图片理解 / vision)

**状态:** design — 方案成型,待排期实现

## 动机

chat.nvim 现在"看"不到图。

- **会话消息只有字符串。** `lua/chat/sessions/messages.lua` 里
  `ChatMessage.content` 是 string(`get_request_messages` 原样拷贝,
  `ensure_sanitized` 只处理 string,非字符串直接透传)。没有任何字段承载图片。
- **三个协议层都只拼文本块。** `lua/chat/protocol/anthropic.lua:459`
  `convert_message()` 把 user 消息固定成 `{{ type = 'text', text = msg.content }}`;
  `lua/chat/providers/gemini.lua:82` 固定 `parts = {{ text = msg.content }}`;
  openai 系 provider 不做转换,直接把 `opt.messages` 塞进 body
  (`lua/chat/providers/openai.lua:71`),content 是字符串,发不出 `image_url`。
- **能力缺口已经写在文档里。** `docs/providers.md:414-426` 列着一批
  "image / video input" 的模型,但插件发不进去 —— 模型支持与插件支持是两件事。
- **所有下游都假设 content 是 string。** 见下方"改造面",任何一处漏改都是运行时崩。

图片是"多模态"里在编辑器场景最常用的一档(看截图、看报错图、看设计稿),
语音(008 ASR)是另一条独立线,两者的入口与协议层不重叠。

## 方案

一句话:**会话消息保持 `content = string`,另加一个 `images` 数组只存引用(路径 +
media_type);真正读文件、转 base64 发生在协议层构造请求体的那一刻。**
不让 base64 进入会话历史、缓存文件或 HTTP 响应。

### 1. 数据模型

```lua
---@class ChatMessageImage
---@field path string 会话下可读的文件路径(允许相对 cwd)
---@field media_type string 'image/png'|'image/jpeg'|'image/webp'|'image/gif'

---@class ChatMessage
---@field content string       文本部分(可空字符串,图片消息也可能只有图)
---@field images? ChatMessageImage[]  只存引用,不存字节
```

会话消息示例:

```lua
{
  role = 'user',
  content = '这个报错是什么意思?',
  images = { { path = 'screenshots/err.png', media_type = 'image/png' } },
  created = os.time(),
}
```

**为什么不把 base64 / content 数组写进会话**(决策 1):

| 备选 | 否决原因 |
| --- | --- |
| `content` 直接存 OpenAI 的 content-part 数组 | 一种厂商的 wire 形状写进历史;`formatter`、`context`、`search_messages`、`get_history` 全部要按数组改;`vim.json.encode` 每次 `write_cache` 都要重写几 MB 的 base64 |
| 另存一个 `content_parts` 表,原样透传 | 同上,只是换名;Anthropic/Gemini 仍需二次转换,广度和"存数组"一样 |

存引用还有一个好处:同一张图跨多轮复用,缓存文件只有几个字节,
前缀指纹稳定 —— `cache_probe` 不会因为重发图片而误报 break。

### 2. 协议层转换(改造面的核心)

新增 `lua/chat/protocol/images.lua`,一个纯函数 + 三种出口形态:

```lua
local M = {}

--- 读文件 → base64(带 allowed_path 与大小校验)
---@param ref ChatMessageImage
---@param cwd string
---@return string|nil data, string|nil media_type, string|nil err
function M.load(ref, cwd) end

--- OpenAI chat/completions 的 content part:image_url
function M.openai_part(ref, cwd) end      -- { type='image_url', image_url={ url='data:<mime>;base64,<b64>' } }

--- Anthropic:image block
function M.anthropic_block(ref, cwd) end  -- { type='image', source={ type='base64', media_type=..., data=... } }

--- Gemini parts:inline_data
function M.gemini_part(ref, cwd) end      -- { inline_data={ mime_type=..., data=... } }

--- 把 msg.images 展开成某个方言的 content 数组;没有 images 时返回原 msg 不动
function M.apply(messages, dialect, cwd) end

--- 取消息的纯文本(未知 content 形状的安全视图)
function M.text(msg) end
```

三个调用点,各自一处,不散到 28 个 provider 文件里:

| 方言 | 位置 | 现状 |
| --- | --- | --- |
| openai | `lua/chat/protocol/init.lua` 的 `M.request` | 唯一的请求漏斗(`protocol.request`),`opt.messages` 在这里替换成 `images.apply(messages, 'openai', cwd)`。覆盖 `openai.lua:71` 那批直接透传的 provider |
| anthropic | `lua/chat/protocol/anthropic.lua:459 convert_message` | user 分支:有 `images` 时 content 块 = 若干 `anthropic_block` + 文本块 |
| gemini | `lua/chat/providers/gemini.lua:82` | user 分支:`parts` = 若干 `gemini_part` + 文本 part。同类还有 `providers/gemini.lua:91` 的 `type(msg.content) == 'string'` 守卫,要改成 `images.text(msg)` |

**为什么放在 `protocol.request` 而不是各 provider**(决策 2):
`providers/*.lua` 28 个文件都是扁平的,绝大多数只有 `messages = opt.messages`
一行;逐个改就是 28 次同样的改动,以后新增 provider 还得记住。`protocol.request`
是每个请求必经的唯一漏斗(它已经在那儿做 `cache_probe.begin_request`),把
"消息 → wire 形状"这一步集中在这里,与 3.3 的布局规则一致。

### 3. 配置

```lua
image = {
  enable = true,
  -- 单张上限(字节)。OpenAI 单图 20MB、Anthropic 5MB,both 都会在超限时 400,
  -- 本地先拦下给出人话报错。
  max_bytes = 5 * 1024 * 1024,
  -- 单条消息最多几张,防止一次把上下文顶爆
  max_per_message = 4,
  -- 允许的 mime type;不在表里的扩展名直接拒绝,不去猜
  media_types = { png = 'image/png', jpg = 'image/jpeg', jpeg = 'image/jpeg',
                  webp = 'image/webp', gif = 'image/gif' },
}
```

`docs/configuration.md` 加段,`doc/chat.txt` 加 `chat-image-configuration`。

### 4. 入口

**A. `/image` skill**(新 slash skill,走 5.1 同步)

```text
/image <path> [caption]    读图并立即发一轮(caption 作文本内容)
/image status              当前开关、大小上限、单条张数
```

实现上不自己做请求:`skills` 返回 `{ content = caption, images = {...},
role = 'user', request = true }`,由 `windows.dispatch_skill` 的 table 分支
(`lua/chat/windows.lua:136`)落成 user 消息并触发请求 —— 与 `/model` 等
state-type 收据区分开,这是真正的 content-type,会进历史。

**B. 提示符附件?** 暂不做(决策 3)。prompt buffer 是单行浮窗,粘 path 再
回车是最短路径;`/image` 已经覆盖。等有真实抱怨再加"按 C-a 挂附件"。

**C. HTTP**:`POST /` 的 body 增加可选 `images`:

```json
{ "session": "2024-01-15-10-30-00", "content": "这段报错什么意思",
  "images": [ { "path": "screenshots/err.png" } ] }
```

先 `POST /session/:id/upload?path=...` 落盘(`routes.lua:1257` 已支持二进制
上传),再在消息里引用相对路径。`handle_push_message`(`routes.lua:1231`)目前
`type(content) ~= 'string'` 就 400,要放行 `images` 并在缺 content 时允许空串。
队列 `queue.lua:104` 的 `entry.content` 必须是 string 这一条保持 —— 引用放
`entry.images`,与消息字段同名。

**D. IM 图片**:telegram `photo`、weixin `image`(`message.lua:53` 已解析出
`aes_key`/`encrypt_query_param`,但 `get_text` 只处理 text 和 voice)、
lark `img` —— 现在分别降级成 `[photo]` / 被丢弃 / `[image]`。
下载落盘到 `{storage_dir}/images/` 后挂成 `images`。各平台的鉴权/下载方式
不同(weixin 还要 AES 解密),属于 P3,不阻塞 P1/P2。

### 5. 必须同步改的下游(逐项核对过)

任何拿到 `msg` 就假设 `content` 是 string 的地方都会炸,这是本方案最大的
工作量。逐个列出(没列的是已经做了 `type(...) == 'string'` 守卫的,行为自然兼容):

| 文件 | 位置 | 症状 | 处理 |
| --- | --- | --- | --- |
| `sessions/messages.lua` | `ensure_sanitized` | 只 sanitize `content` 字符串 | 顺带 sanitize `images[].path` |
| `sessions/messages.lua` | `get_request_messages` | 拷贝时丢 `images` | 加 `images = m.images` |
| `sessions/messages.lua` | `get_messages` | 同上(HTTP `/messages`) | 加 `images = m.images` |
| `sessions/messages.lua` | `search_messages` | 只搜 string,图不参与(可接受) | 不动 |
| `context.lua` | `truncate_messages:152` | `type(msg.content)=='string' ...` 判定"有无文本" → 纯图 assistant 会被丢 | 换 `images.text(msg) ~= ''` |
| `sessions/cache_probe.lua` | `hash_message` | 只 hash string content → 换图不报 break | 把 `images` 的 path+media_type+文件大小 混进指纹 |
| `formatter.lua` | `generate_message:128` | user 分支 `vim.split(message.content, '\n')` → 非 string 立刻 error | 文本用 `images.text()`,图片行渲染成 `[image: path]` |
| `tools/get_history.lua` | `:253` | `type(content)=='string' and #content or 0` → 图片消息 overhead 算 0,截断逻辑错位 | 只对文本字段做预算;`images` 以 `{path, media_type}` 元数据形式回给模型 |
| `tools/get_history.lua` | `:183-201` | 组装 entry 时 `content = m.content` | 同上 |
| `integrations/init.lua` | `on_response` 等向外发消息的路径 | 发出去的是 `message.content`,string,不动 | 不动 |
| `http/routes.lua` | `handle_get_messages` | 直接把 `sessions.get_messages()` 编码返回 | 跟着 `get_messages` 带上 `images`(纯引用,不含 base64) |
| `windows.lua` | `send_message:447` | `vim.trim(content) == ''` 直接丢弃 → 纯图无 caption 被丢 | 走 `images` 的非空判定 |
| `windows.lua` | `dispatch_skill:136` | 表分支只认 `output.content` | 支持 `output.images` |
| `queue.lua` | `push:104` | 要求 `entry.content` 是 string | 保持;`images` 走旁路字段 |

### 6. 校验与安全

- 路径必须过 `util.is_allowed_path(path, session)`(`util.lua:257`)—— 与
  `read_file` 同一道门,`.git` 已被它拦下。
- **不接受远程 URL**(决策 4):只收本地文件。`http://` 图等于让模型侧决定
  去哪下载,顺带把 SSRF 和"token 出现在 URL 里"一起引进来;真要远程图,先
  `@fetch_web` 落盘再引用。
- 大小在**请求构造前**检查(`max_bytes`),超限直接给可读错误,不发请求;
  张数上限同理。mime 由扩展名白名单决定,不在表里就拒(不去嗅探字节)。
- 文件在发送时读不到(被删/被移)→ 报错并中止这一轮,不静默发送无图请求
  (否则模型会答非所问)。

### 7. 分阶段

| 阶段 | 内容 | 依赖 |
| --- | --- | --- |
| P0 | `messages` 加 `images` 字段 + `protocol/images.lua`(`load/openai_part/anthropic_block/gemini_part/apply/text`)+ config 项 + 上面那张表的下游修复 | 无 |
| P1 | `protocol.request` 的 openai 方言展开;`anthropic.convert_message`、`gemini` 适配;`formatter` 渲染 `[image: path]` | P0 |
| P2 | `/image` skill、`POST /` 的 `images` 字段、`dispatch_skill` 表分支、`POST /messages` 带 `images` | P1 |
| P3 | IM 图片(telegram → weixin → lark) | P1 |
| P4 | 可选:`read_file` 对图片扩展名返回 "请用 /image" 提示;`get_history` 带缩略说明 | P2 |

## 设计决策

1. **历史只存引用,base64 不进缓存。** 理由见上表;缓存文件是每次 `append_message`
   都整份 JSON 重写,塞图进去会让每次对话都写几 MB。
2. **wire 形状的展开放在 `protocol.request`(openai 方言)与各协议自己的
   converter(anthropic/gemini)。** 28 个扁平 provider 文件不动,新 provider
   不用记着处理图;3.3 的扁平布局不受影响。
3. **不做 prompt buffer 附件栏。** 单行浮窗 + `/image` 已够;附件栏要动
   keymaps 与 placeholder,收益不抵复杂度。
4. **不收远程 URL。** 只认本地文件路径,`allowed_path` 与 `max_bytes` 两道
   检查都在本地做完。这条同时是 3.2.1 的精神:不让外部文本决定去哪里取内容。
5. **`content` 保持 string。** 任何"content 可能是数组"的代码都留在
   `protocol/images.lua` 的出口处,不进会话层,也不进 HTTP 响应。

## 风险 / 未决问题

- **token 成本不透明。** 图片按 token 计费,一次 5MB 的图可能顶掉几千 token;
  是否要在 `usage` 回执上提示?目前没想清楚,倾向先不显示。
- **base64 会让请求体很大。** 图片 + 长上下文时 body 可能到几 MB,`curl` 走
  `stdin_body` 能承载,但重试会重发整份;是否需要"图片轮次不重试"待定。
- **Anthropic 的 `signature` / thinking 块与图片混排。** `convert_message`
  里 assistant 的 thinking + tool_use 已有固定顺序,user 加图只影响 user 块,
  预期不冲突,但要用真实响应验证一次。
- **Gemini 的 `inline_data` 与工具调用同轮。** Gemini 的 `parts` 里图片和
  `functionCall` 的混排规则比 OpenAI 严,需实测;必要时退化成"图只在
  纯文本轮"。
- **历史回放。** 目前 `get_request_messages` 会把历史 user 消息的原图
  重新读盘并发送(每轮都发) —— 这是前缀缓存友好的做法,但旧图被删会让
  老会话发不出去。备选:旧轮次图片降级成 `[image: path]` 文本。未定。
- **`max_per_message` 默认值未定。** 4 张是拍的,要看实际用法调。

## 测试要点

```text
test/protocol_images_spec.lua   load() 走 allowed_path、超 max_bytes 拒绝、
                                未知扩展名拒绝、文件不存在报错;三种出口形状断言
test/multimodal_spec.lua        会话消息带 images:append/get/get_request 透传、
                                formatter 渲染 [image: ...]、纯图 + 空 caption 不被丢
test/context_image_spec.lua     truncate_messages 不误删纯图 assistant 消息;
                                cache_probe.hash_message 检测到换图
test/http_routes_spec.lua       POST / 带 images 入队;GET /messages 带 images 引用;
                                越权路径 403 / 超大 413
```

- 图片用 fixture 小 PNG(几十字节),不读真实大图;`config.setup({ storage_dir = temp })`
  隔离,`tearDown` 清理。
- headless 测试禁键盘模拟(6.4):`/image` 直接调 handler 断言返回值与
  `dispatch_skill` 的结果表,不模拟按键输入。
- 协议层不发真实网络请求:断言构造出来的 body 结构即可。

## 落地时的文档同步清单(同一 commit)

- `docs/configuration.md`:`image.*` 段 + Complete Configuration Example
- `docs/usage/index.md`:Built-in Skills 表加 `/image`;Usage 段落补一句
- `docs/api/http.md`:`POST /` 的 body 字段 `images`;`GET /messages` 响应带
  `images` 引用(Endpoint Details + Overview 不动,无新端点)
- `doc/chat.txt`:`5.4 Skills`、`chat-*-configuration`、HTTP API 章节
- `docs/providers.md`:若有模型列表标注,确认"vision 模型现在已经能用"
  (无需改计数)
- `README.md` / `docs/index.md`:feature bullet 提一句多模态图片输入
  (无工具/技能计数变化 —— `/image` 是 skill,若 "Built-in Skills" 计数
  在文案里出现要同步)

