# 学习与练习模块开发指导方案

## 文档信息

- **版本**：v1.0.2
- **最近核对**：2026-11-01
- **创建日期**：2026-09-27
- **适用范围**：`study` 学习模块、`practice` 练习模块及其词库、学习记录、性能和 AI 接入边界
- **配套计划**：[`PLAN_453`](../../plans/PLAN_453_学习与练习深入优化执行计划.md)
- **上游设计**：[`PLAN_452`](../../plans/PLAN_452_学习与练习模块专业化扩展设计方案.md)

这份文档是开发约束基线；当前进度以 `PLAN_453` 顶部日期摘要为准。新会话先读 `AGENTS.md`、`PLAN_453` 和本机 `.codex/LOCAL_ENVIRONMENT.md`，按切片读取本指南相关章节与 `PROJECT_DOMAIN.md`；仅在需要追溯设计时读取 `PLAN_452`。本文不授权直接重建数据或改变现有学习语义；每个切片仍需在对应计划和变更日志中留下证据。

阶段 0 的首份静态画像见 [`LEARNING_PRACTICE_BASELINE_20260927`](./LEARNING_PRACTICE_BASELINE_20260927.md)，执行切片见 [`PLAN_454`](../../plans/PLAN_454_学习练习阶段0基线与数据画像.md)。该报告只覆盖仓库内 15k 词库，不替代 50k、SQLite 或真机测量。

阶段 1 的首份 canonical 映射统计见 [`LEARNING_PRACTICE_CANONICAL_MAPPING_20260927`](./LEARNING_PRACTICE_CANONICAL_MAPPING_20260927.md)，执行切片见 [`PLAN_455`](../../plans/PLAN_455_词库canonical映射统计试验.md)。候选 UID 和体积均为迁移前估算，不能直接用于真实用户库。

## 一、当前基线

### 已有能力

- 词本支持 `wordbook.v1`、动态字段、内置词本懒加载、轻量列表和详情 hydrate。
- 学习侧已有词本浏览、搜索、词条详情、TTS 连续播放、字段播放配置和跟读评分。
- 练习侧已有 flashcard、释义选择、拼写、mixed，会话、错题本、统计、历史和词级 SM-2 记忆进度。
- 练习域已有 `PracticeRepository`，高频答题状态使用独立 revision，部分页面使用 Riverpod selector 降低无关重建。
- 应用遵循本地优先；PLAN_470/471 已实现 OpenAI 兼容 provider 和 DI，默认关闭。PLAN_503 已接授权设置、全局及单词/反馈/结果/报告入口，学习与判题不依赖 AI。

### 学习闭环接入状态（2026-10-31 核对）

- `lib/src/services/learning/`：`LearningScheduler`（到期/逾期队列、新词配额、每日上限、7 日到期分桶）、`PracticeSessionEngine`（会话快照、暂停/恢复、内存快照恢复、会话 ID + 题位幂等）、`QuestionGenerator`（弱因→题型 + 轮换）、`WeakReasonAdvisor`（错因规则建议）、`LearningProgressService`（词道分布、连续天数、今日复习、目标 mastered）。
- `lib/src/models/answer_quality.dart`：again/hard/good/easy 四档与 SM-2 quality 1/3/4/5 映射，旧 `remembered ? 4 : 1` 双向解释。
- `lib/src/models/learning_goal.dart`：目标词数/期限/每日配额模型与 `dailyNewTarget`/`isAchievable`。
- `lib/src/services/ai/`：gateway/provider/取消/降级链已具备，`AppDependencies.aiAssistantGateway` 已接远程 provider 与本地模板；开关默认 false，key 从 secure storage 惰性读取。此能力尚未接授权 UI，不能把构造 provider 视为用户授权。
- PLAN_467–469 已将进度/调度只读派生 getter、`learning_goal_v1` settings 持久化和目标卡片/三步向导接入 AppState/UI；PLAN_482 已将会话引擎接入实际答题页的队列、游标和记住数量；PLAN_491–493已补磁盘恢复/继续及Windows WAL进程证据，PLAN_494/495已补今日计划/入口，PLAN_496已补质量四档与显式错因建议。
- 查询/内存性能：词库热路径显式列、默认 limit 100、`_inflateWordEntry` 去重、慢查询日志；练习事件队列 O(1)；hydrate 缓存 LinkedHashMap LRU。
- 练习首屏已按「状态 → 下一步 → 主操作 → 辅助设置 → 详情」重排（PLAN_462）。

**接入约束**：已有目标接入修改了 AppState 与 i18n（23 key），未迁移数据库 schema 或替换 SM-2。后续答题流接入须另建切片并先固定旧练习行为回归；纯逻辑快照测试不能替代应用退出/重启恢复验收。

PLAN_481 已固定实际答题基线，PLAN_482 已对齐引擎：按会话 ID + 题位幂等，同词不同题位分别计次，无数据库 ID 词可练习。内存快照在构造时复制并冻结列表、校验游标/状态/答案连续性；页面通过 UUID 区分新轮次，反馈尝试也有独立身份，取消或跨题位后的旧回调失效。PLAN_482交付时统计、记忆进度和事件仍分别延迟写入；PLAN_486–488已完成事务及题位幂等提交接线，后续仍需完整恢复格式与崩溃重放验收。内存快照尚不包含错题收录选择、路由/轮换及题型等完整恢复元数据，不能直接当作完整 UI 恢复格式。该段保留PLAN_482交付时的边界；当前Windows恢复见PLAN_491–493/496与本节顶部摘要。

PLAN_487 已实现真实表的显式 `PracticeSessionWriter` / `NativePracticeSessionLedger` 组件，并通过备份前置、有界队列、持久题位回执和写入隔离测试；该切片交付时应用启动/答题页尚未获取writer（实际页面接线见下方PLAN_488）。获取前必须先排空并协调全部旧写入方，持有期间旧投影写入及安全备份/恢复会被拒绝，正常关闭后恢复。任务outbox尚无消费者，只有待办意图；会话队列当前保存ID/题位，尚非完整UI恢复格式。整进程崩溃的遗留lease不能自动抢占，仍需验证恢复所有权方案；writer退出后的同owner清理不等于整应用重启验收。

PLAN_488 已启用实际答题的持久提交：AppState屏障排空旧待写、延后设置变更、等待任务同步并拒绝冲突的同步旧答题入口；复用writer连接，答案窗口获取lease，结束释放。页面保存成功或同回执重放后才切题，失败原命令重试；存储确认丢失仍先读取已提交投影再放行设置，防止旧快照回写。备份/恢复和销毁协调关闭worker。任务outbox完整消费/确认、孤儿lease核实及重启续练未完成，仍需独立验收。

### 已确认的主要债务

PLAN_483 的 `SqlitePracticeCommitTrial` 仅用于独立测试库，显式初始化，不接应用启动 schema。原子提交包含题位答案、词级投影/事件、每日计数、checkpoint 和末题历史；支持相同草案重放及陈旧词级 revision 拒绝。新增 20 项回归含 DELETE/WAL 进程退出，不等同于运行时恢复接线。后续PLAN_485–488已完成真实dashboard集合、事务后发布与异步写入接线，仍需任务outbox消费与完整恢复格式；真实词书删除与页面退出/重启另验，禁止把试验计数表当作完整 dashboard 替代。

- `WordEntry` 同时承载旧字段、新动态字段、原始恢复字段和兼容序列化，数据职责过重。
- 单词内容在原始 JSON、兼容列、`word_fields` 子表、`extension_json` 和 `entry_json` 之间存在重复保存。
- 完整查询仍有 `SELECT *` 和 `100000` 默认限制；详情 hydrate 会解析历史 JSON。
- 大词库导入和搜索需要继续控制峰值内存、主 isolate 工作量和分页成本。
- `AppState`、练习页、练习会话页和错题本页仍超出项目建议文件规模，应按职责拆分，而不是机械移动文本。
- 现有 SM-2 反馈粒度较粗，尚无目标、计划、每日配额、会话恢复、诊断和长期进度中层。

PLAN_496提交采用answerVersion=2：quality取1/3/4/5，remembered表示回忆成功，objectiveCorrect独立且旧记录为未知；错因建议显式采纳/修改/忽略并冻结于原命令。SQL无需改表，既有事件quality字段直接承载四档，历史answerStatsVersion=2携带质量分布/客观统计；旧回执不重写、同题位冲突不覆盖。结果与报告使用“回忆达成率”，与客观正确数分开。快速模式仍默认Good/Again，不替换SM-2。F1已由下述PLAN_497交付；Android和设备性能仍独立验收。

PLAN_497已补可行动结果与内容策略：逐题位统计和唯一词/最后质量再练分开，新会话不继承原批次；结果继续同一今日计划，报告→筛选错题→再练→返回更新由Windows WAL正式应用三进程验过。跨书同词的本轮身份独立，shared collection reference成员仍保持原全局语义，但代表词优先用记录快照，防当前书遮蔽。题目不足明确降级，Unicode拼写保留字母/数字/组合符及变音差异，不猜别名、不做NFC/NFKC或改词库。详情锁定该词只读hydrate，不移动学习游标，跟读显式启动；实际语音硬件待验。最终全量1289项（另1 opt-in跳过）、Windows Release通过，新增12/更新1/退休3 key；详见[PLAN_497](../../plans/PLAN_497_可行动结果与练习内容降级.md)。下一项G1完整真实15k基线与定向优化，再H1跨端最终验收。

## 二、不可破坏的产品与技术约束

### 数据与行为

1. 保留用户已有学习记录、收藏、任务词、错题、练习历史、自定义词条和词本关系。
2. 旧词库 JSON 继续可导入；输入兼容不等于运行时继续保存冗余原始 payload。
3. 迁移必须有版本号、备份/失败恢复策略、迁移报告和回滚边界；禁止在启动时无条件执行大规模 `VACUUM`。
4. 未经独立计划和回归测试，不改变现有播放顺序、TTS 配置、判题结果、记忆进度含义和路由行为。
5. 调度算法应通过接口隔离。首轮可以在现有 SM-2 上层增加计划和统计，但不得悄悄替换算法。

### 移动端体验

- 基准宽度 375 dp，内容最大宽度 600 dp，关键触摸区域至少 48 dp。
- 首屏必须明确当前词本/学习状态/下一步操作；统计、导入高级选项和算法细节进入子页面或抽屉。
- 练习答题、下一题、播放和输入反馈不能等待全局 `AppState` 重建或同步的大量数据库写入。
- 大词库使用分页、游标或有界窗口；页面只保留当前页、当前词和少量相邻详情。
- 任何连续手势、横向切题或跟读舞台必须处理父级滚动和触摸边界，并做窄屏真机回归。

### 本地化与文档

- 所有用户可见文本走 `AppI18n.t(...)` 和七语言 catalog；本轮只做文档无需修改 catalog。
- 触达文案时必须执行 `audit_i18n_placeholders.js`、`maintain_i18n_catalog.js --limit 20` 和旧 helper 扫描。
- 每个实施切片先有 `plans/PLAN_*.md`，完成后更新 `changelogs/CHANGELOG.md`；必要时同步 `PROJECT_DOMAIN.md` 和模块 README。
- 新增文件和函数遵守 `AGENTS.md` 的规模约束：页面建议小于 200 行，组件小于 100 行，服务小于 300 行，单函数小于 100 行。

## 三、推荐目标架构

```text
词库输入/导入
    -> CanonicalWordbook（紧凑内容模型）
    -> WordbookRepository（分页、搜索、详情）

学习内容 + 学习记录
    -> LearningScheduler（到期与每日配额）
    -> PracticeSessionEngine（会话与题目生命周期）
    -> QuestionGenerator（题型策略）
    -> LearningAnalytics（统计、诊断、进度）

展示层
    -> Study / Practice stores
    -> 页面与小组件

可选 AI
    -> AiAssistantGateway
       -> Noop/LocalFallbackProvider（默认）
       -> OpenAICompatibleProvider（PLAN_470/503）
```

推荐的运行时数据边界如下：

- **词库内容**：词面、主释义、结构化词性/释义组、精选例句、发音、词形、关系词、词根词缀和必要标签。
- **学习卡片**：稳定度/难度或现有 SM-2 字段、状态、下次复习、算法版本和统计计数。
- **练习事件**：词条 ID、会话 ID、题型、回答质量、耗时、错误原因和时间。
- **会话**：目标范围、队列游标、当前题、暂停/完成状态和恢复时间。
- **AI 缓存**：能力、输入摘要哈希、模型信息、响应、过期时间和隐私级别；不得存 API key。

## 四、开发工作流

每个新会话按以下顺序执行：

1. **确认切片**：从 `PLAN_453` 选择一个未完成切片，写明目标、文件边界、不处理项和验收指标。若触及 schema、迁移或用户语义，先补 ADR 或计划审查记录。
2. **只读定位**：使用 `rg` 或 PowerShell 等价搜索入口、数据模型、仓库、状态和测试。先查看当前工作区状态，绝不覆盖用户未提交改动。
3. **先建证据**：性能问题先建立基准或失败测试；数据迁移先生成样本统计和迁移前体积；算法变化先固定旧行为测试。
4. **按边界改动**：优先新增接口/服务/仓库，再接入状态和 UI。不要在 `AppState` 或页面中继续堆积跨领域逻辑。
5. **验证最小闭环**：运行目标测试、目标分析、格式和 `git diff --check`；涉及 i18n、数据库或原生能力时追加对应专项检查。
6. **更新记录**：在计划中写执行结果、验证输出、风险和剩余项，再更新 changelog。代码、文档、测试保持同一切片可审查。

## 词库外部清理交接

远程词库清理属于内容质量工作，不等同于结构化脚本迁移。远程对象下载到 `L:\wordbook2.0` 后，必须保留原始副本；清理结果写入独立的 `cleaned/`，并在 `backups/`、`review_reports/` 中保留可追溯记录。下载范围、路径映射和重试规则由 [`PLAN_456`](../../plans/PLAN_456_远程词库下载与低模型清理交接.md) 约束。

脚本可以用于对象列举、SHA-256、字段统计、候选定位、重复检查、schema 校验和精确应用已人工决定的补丁，但不得批量决定词义、翻译、词性或例句质量。低能力模型采用“一份词库一个主会话、一次性启动”的方式：模型在主会话内部自动建立并连续执行子任务队列，默认每个内部子任务 20 条（长内容 5～10 条，上限 40 条），子任务粒度不是会话限制，也不要求用户逐批开启会话或确认。模型先识别实际 schema 和语言方向，再逐条编辑；保存后重新从磁盘读取每个子任务，第二轮逐条复读校正，包括未修改条目。抽样不能代替任何一轮。不确定的内容保留原值并标记 `needs_manual_review`；上下文不足时保存 `progress.json` 和 `CONTINUE_PROMPT.md`，不得把未处理范围冒充完成。可直接复制的交接文本见 [`WORD_BOOK_CLEANUP_HANDOFF_PROMPT`](./WORD_BOOK_CLEANUP_HANDOFF_PROMPT.md)。

本次下载完成 32 个词库、387,000 条、611,804,329 bytes（另有 1 个目录标记）；本地 `_handoff/` 保存 SHA-256、清单与 32 份独立启动提示词。工作输出统一位于 `_work/<task_id>/` 下的 backups、cleaned、review_reports 等子目录，逐子任务维护 progress、日志和接续提示词，并在主会话结束时提供整本词库的完成范围与缺口。下载验证不代表语言质量通过；远程 15k 版本也不同于仓库内已画像样本。

## 五、性能验收基线

没有真机测量时不得宣称性能已改善。每个性能切片至少记录设备、系统、词库规模、构建类型和操作步骤。

| 指标 | 目标 | 测量方式 |
|---|---:|---|
| 学习/练习首屏可交互 | < 300 ms（缓存命中） | Flutter profile + Stopwatch |
| 搜索首个结果 | p95 < 250 ms（15k 词） | 20 次同条件测量 |
| 下一题反馈 | p95 < 100 ms | 不含网络 AI |
| 答题写入 | 不阻塞主 isolate | profile 时间线 + 慢写日志 |
| 详情内存窗口 | 只保留有限 hydrate 条目 | heap snapshot/运行时计数 |
| 导入峰值内存 | 不超过设备可用内存安全余量 | 真实文件导入 profile |
| 滚动/切题帧率 | 无持续掉帧 | profile 真机手动回归 |

首轮建议使用 15,000 条和 50,000 条两档数据；低端 Android 设备优先于桌面验证。

PLAN_500提供默认关闭的`LEARNING_PERFORMANCE_TRACE`编译开关（Release恒关闭）。使用原生Profile采样时配合`--endless-trace-buffer`和`learning_trace_driver.dart`，再用`scripts/summarize_learning_trace.py`核实60事务/30轮等覆盖；截断样本不得用于结论。分段范围、静态标签隐私边界与前后证据见[追踪报告](LEARNING_TRACE_ANALYSIS_20261031.md)。普通答题只在任务成员/词书元数据实际变化时发布全局通知，练习revision仍按提交后真实投影发布。 消费学习进度的统计、预览排序和下一轮启动队列必须监听`practiceRevisionListenable`，不能依赖全局通知或页面返回碰巧触发重建；[PLAN_504](../../plans/PLAN_504_复习预览与答题进度同步.md)补齐复习预览接线及真实SQLite回归。

## 六、AI 实装规则（PLAN_503）

- 运行时以 `AiStudyController` 作为 `AiAssistantGateway`，通过 Riverpod 注入，AI 状态不进入 AppState 答题事务。默认返回本地化模板引用，在线开关默认 false。Noop 仍供隔离测试使用。
- AI 不参与本地判题、SM-2 调度、到期计算或用户数据迁移；AI 失败不能阻断学习流程。
- 上下文按最小必要原则裁剪为当前词、当前题、弱因和用户主动选择的统计摘要，不上传整本词库。
- Provider、endpoint、模型、key、超时、缓存和速率限制必须通过依赖注入；key 复用 secure storage slot，备份/导出剥离。
- AI 入口统一支持加载、取消、失败、离线降级和清空缓存；禁止在 build 中自动发起请求。

- 连接配置（endpoint/model）进入 settings KV，`ai_assistant.api_key.v1` 只走系统安全存储；保存先关闭旧授权并取消请求，安全存储失败保持关闭。首次生成前刷新 provider 可用性，禁止依赖未刷新的 availability cache。
- `buildAiStudyRequest` 仅接显式数据：词面120/主释义600/摘要600/主动问题1000个 Unicode 字符、最多4错因；隐藏的问题草稿不随其他能力发送。摘要仅在 userConsented 模式发送；无 database/state 引用。面板预览内容与发送范围一致。
- 每次请求独立 HTTP client，取消/配置变更/清空关闭连接，provider 竞速取消信号；gateway 超时20秒、HTTP 超时25秒，在线失败降为 localTextKey + params，由 UI AppI18n 渲染。
- 内存 LRU32项、TTL15分钟；SHA-256键隔离能力/语言/上下文/endpoint/model，配置变更清空。限流6次/分钟且只允许1次在途，缓存命中不扣次数；无持久缓存/聊天记录/自动重试。
- 当前使用非流式 Chat Completions 与 `max_completion_tokens: 800`，模型由用户配置。接口参考：[OpenAI Docs](https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/create)。第三方兼容服务需支持该参数；本切片不引入多协议兼容层。

## 七、禁止事项与审查清单

- 不以“兼容”为理由继续新增原始 payload、重复字段或第二套 fallback helper。
- 不以“性能优化”为理由修改业务判定、题目语义、播放顺序或记忆算法结果。
- 不把所有新能力继续塞进 `AppState`、`practice_session_page.dart` 或 `WordEntry`。
- 不在没有真机数据时写“卡顿已解决”；不把测试通过等同于性能通过。
- 不引入账号、云同步、排行榜服务或强制在线 AI，除非用户另行确认并创建独立计划。

完成一个切片前，审查人应能回答：数据是否更少、主线程是否更轻、用户行为是否保持、失败是否可恢复、移动端是否可用、文案和文档是否同步。


### 会话准备与入口可用性（PLAN_502）
新练习及重开一轮必须等preparePracticeRecovery确认后开放题目/输入/自动发音；准备中允许返回，失败可重试原session/队列，不支持保存时说明并返回。不得将准备异常只写日志、到答题提交才暴露。页面离开等待准备成功后再暂停，失败不重开writer；已完成结果不依赖新的准备。新入口优先复用PracticeSessionPage，不在不同入口复制保存能力判断。2026-11-01用户指示：当前不处理旧版本迁移与兼容，优先功能缺陷。

### 保存会话列表与结果再练（PLAN_505）

结果再练会替换路由，原push的Future会提前结束，不能以它作为整条练习链返回的唯一刷新信号。保存会话列表须消费practiceRevisionListenable并显式跟踪路由可见性，合并隐藏期间的进度变化；隐藏时不逐题查询列表，返回后读取已保存状态。记录读取起始revision，避免覆盖读取期间的新通知；读取失败保留手动重试，不能因revision变化无限重试。保持有界分页、原会话身份和提交成功后发布约束，验证见[PLAN_505](../../plans/PLAN_505_结果再练返回与保存会话列表同步.md)。

### 复习跟读的词条上下文（PLAN_506）

复习预览和错题本的跟读入口只读解析所选词条，使用wordDetailsForEntry并以sameEntryAs校验结果，保留原快照；不得先调用selectWordEntry再用currentWord决定跟读目标。同拼写词可能属于不同词书/词义，打开和返回跟读不应移动学习/播放游标，也不应增加答题记录。通用选词与既有录音/评分流程维持各自职责；真实语音硬件独立验收。跨书同词、同书词和预览临时词证据见[PLAN_506](../../plans/PLAN_506_复习跟读词条身份与游标隔离.md)。

### 待巩固词与到期展示（PLAN_507）

复习预览、错题本及进度页摘要通过展示层isPracticeReviewDue统一判断待复习状态：未曾答对或连续正确中断的词，即使保留未来nextReview也需巩固；无进度/无日期的词仍可复习，其他词按日期判定。统计、到期优先排序和实际启动词单须同源，并从practiceRevisionListenable消费已提交进度，失败不得提前呈现恢复。该状态不替代今日计划的唯一词扣额/已答排除规则，不改SM-2或持久投影。真实答题往返、事务失败重试与日期保护见[PLAN_507](../../plans/PLAN_507_复习待巩固状态与到期队列一致性.md)。

### 目标编辑的期限边界（PLAN_508）

目标向导按LearningGoal.remainingDays的自然日口径初始化展示天数。只改词数/配额、重复编辑或把天数改回初始值时，尚未过期的原deadline须原样保留，不能用剩余时长inDays向下取整再从保存时刻重算。明确改变天数、新建及已过期目标续期仍按所选天数保存；createdAt、scopeWordbookId和dailyReviewLimit不得被无关编辑重置。两个入口及SQLite往返证据见[PLAN_508](../../plans/PLAN_508_学习目标编辑保留截止时间.md)。

### 目标向导输入与摘要（PLAN_509）

下一步/保存前校验当前字段的十进制整数及既有范围（词数10–100000、天数1–3650、每日新词1–500）。空值、非整数或越界须保留原输入、显示七语言范围错误并留在当前步骤，不得静默截断或以旧值代替保存。控制器随向导管理，返回上一步保留草稿；合法配额即时更新摘要，非法配额隐藏旧摘要；取消不写入目标。输入校验不改变PLAN_508期限保留规则、目标范围、模型或调度。两个入口SQLite目标/今日队列及七语言横竖屏键盘回归见[PLAN_509](../../plans/PLAN_509_学习目标输入校验与摘要一致性.md)。

### 目标范围与取消（PLAN_512）

目标卡片消费learningGoalProgressReport，与今日计划使用同一完整已加载词书：scopeWordbookId为null时跟随当前书，有固定ID时必须匹配。掌握/到期/词道不混入跨书进度，也不受搜索筛选缩小；固定书不匹配、缺失或未加载须显示范围说明和选书/加载提示，不以全局报告或假0代替。learningProgressReport保留已跟踪词∪当前词书的既有全局语义；连续学习仍取全局会话习惯并明确标注。

首页/进度页共享目标编辑、取消和错误处理；当前书为空或目标书已删除也能取消。取消确认后仅清理目标settings，今日配额恢复默认，已有进度/事件/会话/任务不变。保存/清除先持久化成功再更新缓存及revision；失败保留旧目标，异步返回后检查页面/模块/busy/import与原目标身份，拒绝陈旧确认。确认框的标题、说明和动作一起滚动，覆盖横屏软键盘与放大文字，动作至少48dp。实际SQLite与七语言回归见[PLAN_512](../../plans/PLAN_512_学习目标范围一致性与取消入口.md)。

### Android真实进程验证（PLAN_510）

仅集成测试入口使用practiceProcessSetting：桌面继承测试进程环境，Android APK显式使用dart-define配置。路径必须为带标记的runId目录，凭据与HTTP隔离；Android控制器只接受指定模拟器，拒绝已有应用数据，核实包名/PID后才能终止。不得在终止和下一次正式启动之间从外部打开SQLite。

Android标记读取使用保留退出码的shell-v2；exec-out仅用于已确认存在的二进制数据。验证末尾关闭writer、写标记并等待evidence-collected，控制器先导出/核对快照再释放握手并要求测试退出0，避免Flutter测试器成功后卸载包时丢失证据。前两次有意终止的非零测试结果须与第三次正常通过及控制器整体通过分开记录。测试后重新构建lib/main.dart正式入口，核对APK入口、原生库和哈希，保留原始APK与缓存。三PID、四档、目标/报告再练和证据见[PLAN_510](../../plans/PLAN_510_Android隔离构建与练习进程恢复验收.md)；模拟器基础续练、Android事务故障和ARM64真机/性能分别验收。

[PLAN_511](../../plans/PLAN_511_Android保存锁失败与原答案重试验收.md)将真实SQLite写锁纳入Android首题确认：失败须保留原题和零回执/事件/任务/outbox/今日复习计数，宿主核对并截图后才释放锁，锁连接在finally回滚并关闭。Retry save保留原session/题位、质量与失败前的提交时间，只落一次；后续三进程及报告再练统计不能包含失败尝试。普通锁失败与事务中/COMMIT后确认丢失的精确故障分别测试。
