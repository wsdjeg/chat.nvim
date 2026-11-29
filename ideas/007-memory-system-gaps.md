# 007 - 记忆系统能力缺口与收敛方案

**状态:** draft

## 动机

三档记忆(`working` / `daily` / `long_term`)的**库层**能力已经很宽,但暴露给
模型、给用户的入口很少,且写入是单向的:模型只能「新建 + 读取」,不能改、不能删、
不能提升。一条存错的记忆会永久污染检索结果,只能人工进 picker 删掉。

本文件是 006(记忆系统缺口修正)之后的第二轮盘点:006 修的是**已有行为**里的
bug(enable 门禁、metadata 透传、source-level 过滤、daily 过期等),这里列的是
**能力缺口**与**作用域缺失**。

## 一、现状:模型只有 2 个入口

| 工具 | 入口文件 | 能力 |
|------|----------|------|
| `@extract_memory` | `lua/chat/tools/extract_memory.lua` | `text` 单条 / `memories` 批量;自动判定 `memory_type`(working/daily/long_term);自动判定 `category`(fact/preference/skill/event);working 额外推断 `work_type`(task/decision/issue/context/general)+ `importance`(low/normal/high/critical);`confidence/source` 透传 |
| `@recall_memory` | `lua/chat/tools/recall_memory.lua` | `query`、`memory_type` 过滤(下沉到 `retrieve_memories` 的 `opts.memory_type`)、`limit`(1–10)、`all_sessions`;无 query 时从最后一条 user 消息抽关键词;空结果再降级用 1 个关键词重搜 |

`extract_memory` 的 text 模式还会分句、合并碎片、按长度打分取 top-5。

## 二、库层已有、但模型摸不到

```lua
-- lua/chat/memory/working.lua
working.promote_to_long_term(id)   -- 工作记忆提升为长期
working.update_importance(id, lvl) -- 改重要度
working.extend_ttl(id, sec)        -- 延长 TTL
working.mark_completed(id, notes)  -- 标记任务完成

-- lua/chat/memory/long_term.lua
long_term.update(id, content, meta)
long_term.delete_by_filter(fn)
long_term.merge_duplicates()
long_term.export(format) / long_term.import(data, format)
long_term.retrieve_by_category(cat, limit)
long_term.batch_store(list)

-- lua/chat/memory/init.lua
memory.get_stats()                 -- 三类统计
memory.delete(id)                  -- 按 id 前缀路由
```

自动化已有:建/改 plan 时写 working(`lua/chat/plan.lua`,3 处 `store_memory`),
删会话时连带删记忆(`lua/chat/sessions/core.lua` `get_memories` + `delete`),
三个定时维护(working 5 min / daily 1 h / long_term 1 周,见各模块
`CLEANUP_INTERVAL_MS` / `MAINTENANCE_INTERVAL_MS`)。

## 三、缺口清单

### A. 写入单向 —— 最大的洞

模型只能 create + read。存错一条记忆就永久污染检索,只能用户手动进 picker 删。
缺 `update_memory` / `delete_memory` / `promote_memory` 三个工具,
而底层函数全都已经写好(见上表)。另外 `chat.memory` 只有 `M.delete`,
没有跨层的 `M.update`,写回工具需要先在 init 层补一个按 id 前缀路由的 dispatcher。

### B. `working` 检索无视传入的 session

`lua/chat/memory/init.lua` 的 `RETRIEVERS.working` 签名是
`function(query, _session, limit) return working.retrieve(query, limit) end`,
session 被直接丢掉;`working.retrieve` 内部用 `get_current_session()` 现取
Neovim 当前会话。在集成(Discord/Lark/Telegram)或 HTTP 路由里调用时,
拿到的是「编辑器当前窗口」的会话,不是 `ctx.session` —— 跨入口静默取错数据。

### C. 没有 cwd / 项目作用域

`recall_memory` 里有一整段 `if mem.metadata.cwd then ... | 📁 folder` 的展示逻辑,
但全仓库**没有任何地方写 `metadata.cwd`**(`grep metadata.cwd` 只命中
`recall_memory.lua` 这一处读取)。结果:

- 这段是死分支;
- 多个项目的记忆混在一个命名空间,只靠 `session` 隔离,换会话就断片。

### D. 没有自动召回

每次都得模型主动 `@recall_memory`。没有「请求前按最后一条用户消息自动检索
top-N 注入 system prompt」的钩子,记忆命中率完全取决于模型自觉。

### E. 检索是纯字面相似度

`lua/chat/memory/similarity.lua` = 精确 / 子串 / Jaccard(unigram) / Levenshtein。
同义改写、中英跨语言(中文 query 搜英文内容)基本搜不到,没有向量检索。

### F. `category` / `work_type` 检测不确定

`extract_memory.lua` 的 `detect_category` / `detect_work_type` 都用
`for ... in pairs(...)` —— `pairs` 顺序未定义。同时命中多组关键词时
(例如中文 `会` / `能` 同时属于 `skill` 与另一组),每次运行可能得到不同分类。
`detect_memory_type` 用有序数组 `ipairs` 是对的,`detect_importance` 顺序 if 也
是对的,只有这两处漏了。

### G. `confidence` 恒为 1.0,`cleanup` 的置信度分支是空操作

`long_term.store` 默认 `metadata.confidence = 1.0`,且没有任何路径下调它;
`long_term.cleanup` 的注释自己承认「基于置信度的条件永远为真,是空操作」。
访问频率有效(`access_count` 检索时 +1 并落盘),但没有「这条记忆没用/过时」的
负反馈,只有 90 天零访问才淘汰。

### H. `daily` 能力最弱

没有 `update`、`merge_duplicates`、`delete_by_filter`、`export/import`,
只有 store 时的 0.85 去重(且只在**同一 session 内**去重)。轻度改写会让 daily
文件慢慢爬到 `max_memories` 上限,然后靠批量淘汰挤掉别的会话。

### I. 提升后跨层重复

`working.promote_to_long_term` 只给 working 打 `metadata.promoted = true`,
不删也不缩短 TTL。之后检索里会出现「同一条内容 working + long_term 各一条」,
两条都命中,占掉 top-N 的一半配额。

### J. 文档漂移

- `docs/memory.md` 的输出示例是 `📚 Retrieved 3 memories`,
  实际代码输出是 `# 🔍 Found N Related Memories`(`recall_memory.lua`)。
- 文档写 `working.max_memories` 是「per session」,实际是**全局**上限:
  `working.store` 超出时按 priority 排序后 `vim.list_slice`,可能把别的会话的
  记忆挤掉。
- working TTL 硬编码 3600(`working.store` 内),配置里没有 `working.ttl`,
  但 `extend_ttl` 又能改 —— 配置面缺口。

## 四、方案

### 4.1 写回三件套(复用现成函数,成本最低)

新增 `update_memory` / `delete_memory` / `promote_memory` 三个工具,格式与现有
工具一致(`scheme()` + `M.<name>(action, ctx)` + `info()`)。

先在 init 层补跨层 dispatcher,与已有 `M.delete` 的前缀路由保持一致:

```lua
-- lua/chat/memory/init.lua
-- id 前缀路由与 M.delete 一致:work-/daily- 命中对应模块,
-- long_term 的 id 无前缀(generate_id 只产出时间戳 + 随机数),落到自身。
function M.update(id, content, metadata)
  local module = module_for_id(id)
  if not module or not module.update then
    return false
  end
  return module.update(id, content, metadata)
end
```

工具骨架:

```lua
-- lua/chat/tools/update_memory.lua
function M.update_memory(action, ctx)
  if not action.id then
    return { error = 'id is required (get it from @recall_memory)' }
  end
  local ok = require('chat.memory').update(
    action.id, action.content, action.metadata)
  if not ok then
    return { error = 'memory not found: ' .. action.id }
  end
  return { content = 'updated ' .. action.id }
end
```

```lua
-- lua/chat/tools/delete_memory.lua —— 直接复用 memory.delete(id)
-- lua/chat/tools/promote_memory.lua —— 直接复用 working.promote_to_long_term(id)
```

三个工具都要在描述里写清「先用 `@recall_memory` 拿 id」,否则模型会瞎猜 id。

### 4.2 修 B + C:session 与 cwd 双作用域

```lua
-- lua/chat/memory/init.lua
RETRIEVERS.working = function(query, session, limit)
  return working.retrieve(query, limit, session)   -- 显式传,不再丢
end
```

```lua
-- lua/chat/memory/working.lua
function M.retrieve(query, limit, session)
  session = session or get_current_session()
  -- ... session_bonus 用它,get_session_memories 同源
end
```

写入侧:`extract_memory` 从 `ctx.cwd` 落 `metadata.cwd`(extract_memory 已经能
拿到 `ctx`),检索侧在 `retrieve_memories` 加作用域过滤:

```lua
-- opts: { memory_type?: string, cwd?: string, all_projects?: boolean }
if opts.cwd and not opts.all_projects then
  results = vim.tbl_filter(function(m)
    return m.metadata and m.metadata.cwd == opts.cwd
  end, results)
end
```

`recall_memory` 加 `all_projects = { type = 'boolean' }`,
默认 `ctx.cwd` 作用域,`all_projects=true` 回到旧行为(跨项目)。

### 4.3 修 F:两处 `pairs` 换成有序数组

```lua
-- 从
for category, keywords in pairs(CATEGORY_KEYWORDS) do
-- 改成
for _, entry in ipairs(CATEGORY_ORDER) do   -- entry = { name, keywords }
```

`CATEGORY_ORDER` 显式声明优先级(如 `skill` 先于 `fact`),把「未定义顺序」
变成「可读、可测、可调」的一行配置。

### 4.4 修 I + H:提升后清理、daily 补维护函数

- `promote_to_long_term` 成功后 `working.delete(id)`(或至少
  `mem.ttl = 0` + `metadata.promoted_to`),避免跨层重复命中。
- daily 补 `merge_duplicates()` / `update()` / `delete_by_filter()`,
  与 long_term 同形实现(复用 `similarity.text_similarity` 的 0.85 阈值,
  且只在同一 session 内合并)。

### 4.5 自动召回(D)—— 单独评估

请求前按最后一条 user 消息 `retrieve_memories(limit = 2~3)` 注入 system prompt。
必须有预算上限与开关:`memory.auto_recall = { enable = false, limit = 2 }`,
默认关 —— 每次请求都带记忆会显著涨 token,且污染 prefix cache。

### 4.6 向量检索(E)—— 最贵,最后做

现状无外部依赖(纯 Lua + 字面相似度),引入 embedding 需要额外 provider 调用
与本地索引存储。短期可先加「同义词表 / 跨语言关键词映射」这种低成本折中,
向量化等前五项稳定后再评估。

## 五、设计决策

1. **写回工具各自独立,不给 `extract_memory` 加 `action` 参数。**
   `extract_memory` 已经承担「自动推断类型/分类/重要度」的复杂入参,
   再塞 update/delete 会让工具描述和参数校验都变模糊;独立工具名更利于
   `find_tool` 的模糊匹配与激活顺序稳定。
2. **cwd 作用域放在 metadata,而不是新建第四档记忆。**
   记忆的语义(working/daily/long_term)与作用域(哪个项目)是正交的两维,
   合成一档会立刻出现 `working@projA` / `working@projB` 的笛卡尔积。
3. **自动召回默认关、且只注入 top-N 摘要。**
   不做「整条 content 全塞」,避免一次请求把 500 条长期记忆塞进上下文。
4. **相似度保持零外部依赖。**
   向量检索的收益主要在跨语言/同义改写,属于「锦上添花」;前五项都是
   正确性问题,优先。

## 六、风险 / 未决问题

- **删除工具的安全边界**:模型可以删记忆,是否需要 `confirm=true` 或
  「只能删当前 session 的记忆」?倾向:删除限当前 session,跨会话删除要显式
  `all_sessions=true`,与 `recall_memory` 的参数语义对齐。
- **cwd 归一化**:`ctx.cwd` 可能带尾斜杠或 symlink 差异(`vim.fs.normalize`
  已有多处先例),写入与过滤必须用同一个归一化函数,否则永远匹配不上。
  `/cwd` 切目录后旧记忆是否仍可见,需要定一个语义(倾向:按写入时快照,不做回溯迁移)。
- **promote 后删除 vs 保留**:删除会让 working 会话「丢一条」,
  但对模型检索更干净;保留则要保证不会与 long_term 重复命中。
  倾向删除,并在返回值里说明已迁移到 long_term。
- **F 的顺序改变会改变既有分类结果**:修好后同一段文本的分类可能与历史不同,
  不做数据迁移(分类只是 metadata,不影响检索语义)。
- **G 的 confidence 从何而来**:没有显式来源时,可由「首次存入时模型给的
  `confidence`」+「多次检索未被否定」维持;真正的负反馈(用户说「记错了」)
  需要额外的信号入口,暂不做。

## 七、测试要点

- `update_memory` / `delete_memory` / `promote_memory`:成功、id 不存在、
  跨 session 拒绝、`memory.enable = false` 时静默空转
- `M.update` 的前缀路由:work- / daily- / 无前缀三种 id 各命中正确模块
- B:`ctx.session = 's1'`,当前窗口会话为 `s2`,断言只检索到 `s1`
- C:两条同内容不同 `metadata.cwd` 的记忆,`ctx.cwd = 'A'` 只命中 A;
  `all_projects = true` 两条都命中;尾斜杠 / 未归一化路径不得漏
- F:同一文本跑 20 次,分类结果稳定(用固定 `CATEGORY_ORDER`)
- I:promote 后原 id 不在 working 检索里,long_term 侧恰好一条
- H:daily `merge_duplicates` 合并同 session 近似记忆,不跨 session
- 照规矩 `config.setup({ storage_dir = temp })` 起隔离环境,`tearDown` 删目录

## 八、落地顺序

1. **A** 三个写回工具 + init 层 `M.update` + 测试 + `docs/memory.md` 同步
2. **B + C** working 尊重 `ctx.session`;写入 `metadata.cwd` + `all_projects`
3. **F** `pairs` → 有序 `ipairs`,几行即可
4. **I + H** promote 后清理 working 副本;daily 补 `merge_duplicates`
5. **D** 自动召回(独立评估 token 成本)
6. **E** 向量检索(最贵,最后)

## 九、落地范围

- 新增:`lua/chat/tools/update_memory.lua`、`delete_memory.lua`、`promote_memory.lua`
- 改动:`lua/chat/memory/init.lua`(`M.update`、`RETRIEVERS.working`、作用域过滤)
- 改动:`lua/chat/memory/working.lua`(`retrieve` 签名、`promote_to_long_term`、`working.ttl` 配置)
- 改动:`lua/chat/memory/daily.lua`(`update` / `merge_duplicates` / `delete_by_filter`)
- 改动:`lua/chat/tools/extract_memory.lua`(`CATEGORY_ORDER`、`cwd` 写入)
- 改动:`lua/chat/tools/recall_memory.lua`(`all_projects`、`cwd` 过滤)
- 文档:`docs/memory.md`(输出示例、`max_memories` 语义、TTL、新工具)
- 测试:`test/tools/update_memory_spec.lua` 等新增 + `test/memory_*_spec.lua` 扩充

