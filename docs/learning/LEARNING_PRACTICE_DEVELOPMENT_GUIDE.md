# 学习与练习模块开发指导方案

## 文档信息

- **版本**：v1.0.0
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
- 应用遵循本地优先；PLAN_470/471 已实现 OpenAI 兼容 provider 和 DI，默认关闭。尚无授权设置 UI 或实际答题上下文入口，学习与判题不依赖 AI。

### 学习闭环接入状态（2026-10-30 核对）

- `lib/src/services/learning/`：`LearningScheduler`（到期/逾期队列、新词配额、每日上限、7 日到期分桶）、`PracticeSessionEngine`（会话快照、暂停/恢复、快照恢复、同词幂等）、`QuestionGenerator`（弱因→题型 + 轮换）、`WeakReasonAdvisor`（错因规则建议）、`LearningProgressService`（词道分布、连续天数、今日复习、目标 mastered）。
- `lib/src/models/answer_quality.dart`：again/hard/good/easy 四档与 SM-2 quality 1/3/4/5 映射，旧 `remembered ? 4 : 1` 双向解释。
- `lib/src/models/learning_goal.dart`：目标词数/期限/每日配额模型与 `dailyNewTarget`/`isAchievable`。
- `lib/src/services/ai/`：gateway/provider/取消/降级链已具备，`AppDependencies.aiAssistantGateway` 已接远程 provider 与本地模板；开关默认 false，key 从 secure storage 惰性读取。此能力尚未接授权 UI，不能把构造 provider 视为用户授权。
- PLAN_467–469 已将进度/调度只读派生 getter、`learning_goal_v1` settings 持久化和目标卡片/三步向导接入 AppState/UI；会话引擎快照、质量四档与错因建议尚未接入实际答题流程。
- 查询/内存性能：词库热路径显式列、默认 limit 100、`_inflateWordEntry` 去重、慢查询日志；练习事件队列 O(1)；hydrate 缓存 LinkedHashMap LRU。
- 练习首屏已按「状态 → 下一步 → 主操作 → 辅助设置 → 详情」重排（PLAN_462）。

**接入约束**：已有目标接入修改了 AppState 与 i18n（23 key），未迁移数据库 schema 或替换 SM-2。后续答题流接入须另建切片并先固定旧练习行为回归；纯逻辑快照测试不能替代应用退出/重启恢复验收。

### 已确认的主要债务

- `WordEntry` 同时承载旧字段、新动态字段、原始恢复字段和兼容序列化，数据职责过重。
- 单词内容在原始 JSON、兼容列、`word_fields` 子表、`extension_json` 和 `entry_json` 之间存在重复保存。
- 完整查询仍有 `SELECT *` 和 `100000` 默认限制；详情 hydrate 会解析历史 JSON。
- 大词库导入和搜索需要继续控制峰值内存、主 isolate 工作量和分页成本。
- `AppState`、练习页、练习会话页和错题本页仍超出项目建议文件规模，应按职责拆分，而不是机械移动文本。
- 现有 SM-2 反馈粒度较粗，尚无目标、计划、每日配额、会话恢复、诊断和长期进度中层。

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
       -> OpenAICompatibleProvider（后续）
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

## 六、AI 预留规则

- 第一阶段只定义 `AiAssistantGateway`、请求/响应模型、能力枚举、取消和错误类型，默认使用 `NoopAiProvider`。
- AI 不参与本地判题、SM-2 调度、到期计算或用户数据迁移；AI 失败不能阻断学习流程。
- 上下文按最小必要原则裁剪为当前词、当前题、弱因和用户主动选择的统计摘要，不上传整本词库。
- Provider、endpoint、模型、key、超时、缓存和速率限制必须通过依赖注入；key 复用 secure storage slot，备份/导出剥离。
- AI 入口统一支持加载、取消、失败、离线降级和清空缓存；禁止在 build 中自动发起请求。

## 七、禁止事项与审查清单

- 不以“兼容”为理由继续新增原始 payload、重复字段或第二套 fallback helper。
- 不以“性能优化”为理由修改业务判定、题目语义、播放顺序或记忆算法结果。
- 不把所有新能力继续塞进 `AppState`、`practice_session_page.dart` 或 `WordEntry`。
- 不在没有真机数据时写“卡顿已解决”；不把测试通过等同于性能通过。
- 不引入账号、云同步、排行榜服务或强制在线 AI，除非用户另行确认并创建独立计划。

完成一个切片前，审查人应能回答：数据是否更少、主线程是否更轻、用户行为是否保持、失败是否可恢复、移动端是否可用、文案和文档是否同步。
