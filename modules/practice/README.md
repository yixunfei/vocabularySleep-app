# practice 模块说明

## 当前性能诊断边界（2026-11-06）

当前进度以[PLAN_453](../../plans/PLAN_453_学习与练习深入优化执行计划.md)为准。623学习入口今日计划已异步化；624两首页selector构造可由LEARNING_PERFORMANCE_TRACE在debug/profile显式采集，Release关闭，不包含相等比较或整页build。真实50k桌面首屏及四题型连续样本见[当前证据](../../docs/learning/performance_624/README.md)；真机/峰值、暂停迁移仍未完成，625已补窗口实例缓存诊断快照，见[计数契约](../../docs/learning/verification_625/README.md)。下文历史交付边界不代表当前缺少已完成能力。

## 模块概述
`practice` 模块承载练习会话、错题追踪、统计汇总与练习回顾展示。

## 架构设计（当前阶段）
- 当前仍由 `AppState` 承载主要练习状态与行为编排。
- 已完成模块开关接入：可通过模块管理页控制入口可见性与访问性。
- 已完成仓库首刀接入：练习域数据库读写通过 `PracticeRepository` 进入数据层。
- 后续阶段将继续拆分为独立状态容器与用例层。

## 学习/练习深入优化能力清单（PLAN_453）

以下列出 PLAN_457–462 的首批能力及后续接入状态；最新进度以 PLAN_453 顶部摘要为准：

- **查询性能（PLAN_457）**：词库热路径 `SELECT *` 改为显式列；`getWords`/`getWordsLite`/`searchWords(Lite)` 默认 limit 100000 → 100；`_inflateWordEntry` 在字段已从 `entry_json` 解析时跳过 `word_fields` 重复查询；`getWords` 慢查询日志（>50ms）。
- **练习事件队列（2026-10-07）**：`_pendingPracticeMemoryEvents` 由 `List.removeAt(0)`（O(n)，flush 内 O(n²)）改为 `Queue(ListQueue).removeFirst()`（O(1)）；批量写入在 debounce Timer 中异步执行。
- **hydrate 缓存（2026-10-07）**：`_hydratedWordCache` 由 `Map`+`List` 改为单个 `LinkedHashMap`，touch/evict 降为 O(1)；64 条 LRU 上限与失效点不变。
- **AI 辅助接口层（PLAN_458）**：`lib/src/services/ai/` 定义 `AiAssistantGateway`/`AiAssistantProvider`/`AiCapability`/`AiCancellationToken` 与降级链 `AiAssistantService`；默认关闭，离线降级 `LocalTemplateAiProvider`；PLAN_470–471 已接 provider/DI；PLAN_503 已实装授权设置、上下文面板、讲解/例句/自测/总结/问答，见下方。
- **学习闭环服务层（PLAN_459-461）**：`lib/src/services/learning/` 提供——
  - `LearningScheduler`/`Sm2LearningScheduler`：到期/逾期复习队列、新词配额、每日上限溢出、未来 7 日到期分桶（只读，复用 `MemoryLaneSelector` 语义）。
  - `PracticeSessionEngine`/`DefaultPracticeSessionEngine`：不可变会话快照、会话 ID 注入、暂停/恢复、内存快照恢复；PLAN_482 按会话 ID + 题位幂等并接实际答题页队列/游标/记住数量，同词不同题位分别计次、无 ID 词可作答，尚无磁盘恢复。
  - `QuestionGenerator`/`DefaultQuestionGenerator`：弱因→题型映射 + 确定性轮换，保留四题型。
  - `AnswerQuality`（PLAN_460）：again/hard/good/easy → SM-2 quality 1/3/4/5，旧 `remembered`/事件质量双向解释。
  - `WeakReasonAdvisor`/`LocalWeakReasonAdvisor`（PLAN_460）：只读错因规则建议（主导弱因/连续错误/弱因分散），不写入状态。
  - `LearningGoal`（PLAN_461）：目标词数/期限/每日配额模型，`dailyNewTarget`/`isAchievable`/storage。
  - `LearningProgressService`/`DefaultLearningProgressService`（PLAN_461）：词道分布、未来 7 日到期、连续学习天数、今日已复习、目标 mastered 计数（只读聚合）。
- **练习首屏重排（PLAN_462）**：首屏按「状态 → 下一步 → 主操作 → 辅助设置 → 详情」重排，快速启动卡（4 主操作）前移至 Next 卡后，统计快照卡后移至历史卡后；纯 UI 移动，零逻辑改动。

**接入边界**：PLAN_467–469 已接目标持久化及向导 UI，PLAN_481 固定旧答题基线，PLAN_482 接入内存会话引擎；未替换 SM-2 或迁移数据库。该首批交付时质量四档和错因建议未接答题流；当前已由PLAN_496接入，见下方；磁盘会话恢复须先统一统计/记忆事件/快照的事务与幂等边界，不能仅靠内存快照恢复测试验收。

PLAN_483 新增显式 SQLite 试验仓库 `SqlitePracticeCommitTrial` 与不可变 `PracticeAnswerCommit`：只在测试库验证原子提交/重放，未接 AppDatabaseService、AppState 或页面。20 项测试包含 DELETE/WAL 独立进程退出；不能据此认定真实词书删除、dashboard 完整持久化或应用重启恢复已完成。后续接线边界见 [PLAN_483](../../plans/PLAN_483_会话原子提交测试库闭环.md)。

## 今日计划（PLAN_494）

- 练习首页采用完整当前词书，与搜索/收藏/任务筛选无关；默认每日10新词、100复习，有目标时遵循目标每日配额。指定其他目标词书时须切书或改目标。
- 到期复习优先，每个当天已提交词只扣一次额度；重复题位仍分别计答案。已在当天练过的词不再次排入今日计划，可从自由练习重练。超额复习显示待安排数量。
- 计划对象同时作为预览和启动载荷；启动核对日期/修订/范围/队列，变化先刷新。保存会话入口优先，续练仍沿用原队列，不被新计划覆盖。
- 目标词数/期限属于目标进度，今日新词采用固定每日配额；全局报告和当前词书今日计划是不同统计范围。旧进度缺少事件时保守按复习扣额。
- 最新持久保存/恢复状态见PLAN_453；上述早期试验描述保留其交付时边界。PLAN_495已补齐学习Tab入口协同与首页辅助区收拢，设备性能未新增验收。

## 首页与学习入口（PLAN_495）

当前目标规划补全见[PLAN_513](../../plans/PLAN_513_目标建议计划设置与七日预览.md)：首页和进度页的三步向导可设置词书范围/复习上限/暂停新词，提供可主动采纳的配额估算；进度页展示同范围七日已排定到期量。建议不保证掌握，预览不推测未来回答；今日实际启动仍沿用原LearningTodayPlan。取消、失败和陈旧范围不写入错误目标，既有期限和学习记录保持。

- 学习Tab左侧历史按钮进入保存会话列表，今日计划按钮切到练习首页核对数量后启动；播放/词库入口保持可达。
- 练习首页保留词书、今日计划及目标设置；自由练习与设置子页保留快捷/专项/轮换，进度与详情子页保留目标进度/词道/错题/历史/统计，返回仍回原首页。
- 切书与修改目标会刷新新计划，不覆盖保存会话的ID/队列/游标；导入期间禁用新操作并推迟自动加载。目标向导支持键盘与放大文字下滚动/按钮换行。
- 本轮完成D1自动化功能；E1已由PLAN_496、F1已由PLAN_497交付自动化与Windows子项，下一项G1完整性能基线，移动设备触控及性能继续待验。

## 回忆质量与错因建议（PLAN_496）

- 详细反馈提供再学/困难/良好/轻松（SM-2 1/3/4/5），Windows inline与移动端dialog共用同一控件；关闭详细反馈保留快速Good/Again默认提交，说明可见于设置。
- remembered统计回忆成功（Hard/Good/Easy），客观题对错另存objectiveCorrect；猜对可选Again，答错本次固定Again。结果/报告分别显示质量分布和客观正确数，旧记录不推测客观正确性。
- 最近50条该词事件只作为本地建议证据，无主导历史时说明本题依据；采纳/修改/忽略由用户确认，实际标签与建议决策冻结进v2回执，建议不自动改配额或标签。
- 事件、SM-2、快照、数据库重开与会话恢复保留实际质量，历史answerStatsVersion=2；旧回执原字节重放，不因升级质量模型而重写历史。
- Windows WAL真实三进程验过四档保存/恢复/完成结果；Android这里只验证平台反馈Widget，设备性能/触控仍待。详见[PLAN_496](../../plans/PLAN_496_四档回答质量与错因建议接入.md)。

## 使用指南
- 入口来自底部导航 `practice` tab。
- 依赖词本可见范围与练习设置，支持错题本联动。

## 当前优化执行基线

- 学习与练习深入优化由 [`PLAN_453`](../../plans/PLAN_453_学习与练习深入优化执行计划.md) 统筹，阶段 0 离线切片见 [`PLAN_454`](../../plans/PLAN_454_学习练习阶段0基线与数据画像.md)。
- 15k 内置词库静态画像见 [`LEARNING_PRACTICE_BASELINE_20260927`](../../docs/learning/LEARNING_PRACTICE_BASELINE_20260927.md)；该报告不替代真机性能数据，也不改变练习语义。
- canonical 映射统计见 [`LEARNING_PRACTICE_CANONICAL_MAPPING_20260927`](../../docs/learning/LEARNING_PRACTICE_CANONICAL_MAPPING_20260927.md)；候选 UID 不能直接用于已有学习记录迁移。

## 注意事项
- 本模块是 `PLAN_024` 阶段 2 的优先试点域。
- 拆分时需优先保证判题、会话切题性能与统计一致性不回退。

## 更新历史
- 2026-04-13：纳入模块化重构路线，完成首批入口级可插拔接入。
- 2026-04-13：接入 `PracticeRepository`，练习域数据读写从 `AppState` 直连数据库改为仓库分层。
- 2026-09-27：接入 PLAN_453 执行入口；完成 15k 词库静态画像和 63 项目标 Flutter 回归，50k、SQLite 和真机采样保留待办。
- 2026-09-27：完成 PLAN_455 离线 canonical 映射统计；未修改运行时数据和练习语义。
- 2026-10-07：完成 PLAN_457-462 六个切片——词库查询显式列与分页、练习事件队列 O(1)、hydrate 缓存 LinkedHashMap LRU、AI 辅助接口层（`lib/src/services/ai/`）、学习闭环服务层三件套 + 质量/错因/目标/进度（`lib/src/services/learning/`、`AnswerQuality`、`LearningGoal`）、练习首屏信息层级重排；服务层能力均未接 `AppState`/UI，接入切片另建计划。

- 2026-10-30：PLAN_482 完成会话题位身份、快照一致性校验和实际答题接线；桌面反馈绑定题位与尝试身份，磁盘恢复仍待事务化提交切片。

- 2026-10-30：PLAN_487 增加真实表的显式isolate writer/持久题位回执、任务outbox意图和旧写入隔离；默认入口未启用，仍需协调旧写入方、提交后发布和恢复流程。

- 2026-10-30：PLAN_488 实际页面启用持久提交和保存反馈，AppState提交屏障协调旧写入，成功后切题；完整outbox消费及退出/重启恢复仍待实现。

## 可行动结果与内容可用性（PLAN_497）
- `PracticeRoundOutcome` 按稳定词条身份取最后一次已提交质量，逐题位回答数/回忆率与唯一词/加强词分开；Again/Hard再练使用独立新会话，不带原rotation。结果可同源继续当前词书今日计划、打开报告和错题本。
- 报告/错题本订阅practice revision，错因可直达预选筛选；词书/到期/错因/搜索取交集，空筛选禁用开始。shared collection reference仍保留原全局成员语义，投影优先记录代表词，不受当前书副本遮蔽；本轮统计不合并跨书词条。
- `PracticeContentPolicy` 统一四题型要求，释义/干扰项/拼写不足明确降级，mixed只轮换可用类型。Unicode字母/数字/组合符不归空，保留变音差异；忽略大小写/空白/标点，不猜测别名，不做NFC/NFKC或词库内容修改。
- 只读详情锁定原词、hydrate不移动游标，重听复用既有语音设置，跟读显式启动；无录音可继续自评，实际声音/设备未验。
- 新增25项，联合38项/全量1289项通过（1 opt-in跳过）、Windows Release及三进程恢复后报告再练闭环通过；英/德渲染、七语言375dp/1.5倍和德语键盘回归已验。命令/边界见[PLAN_497](../../plans/PLAN_497_可行动结果与练习内容降级.md)。下一项G1性能治理，Android/50k/真实音频设备保持待验。

## AI 辅助学习（PLAN_503）

- 全局入口：更多页「AI 辅助学习」；配置入口：设置中心「AI 设置」，面板右上角也可进入。
- 上下文入口：单词详情右上角、答题反馈（内联/弹窗）、本轮结果、练习回顾。详情只携带当前词/主释义，反馈另带主动选择的错因；结果/回顾只携带可见的统计汇总。面板打开不会发请求，用户选择能力并点击生成后才执行。
- 在线默认关闭；用户阅读授权说明，填写完整 HTTPS chat completions URL、模型与 API key 后保存。密钥留空保留，勾选删除会同时关闭在线能力；失败有可见提示，禁止明文落 settings。
- 关闭/无密钥/离线/服务失败返回七语言本地练习建议，并独立标注来源。在线生成的例句/自测/建议不自动写入词条、答案、任务或复习调度。
- 内存缓存最多32项，15分钟过期，键含能力/语言/上下文/连接配置的哈希；每分钟最多6次远程尝试、全局一次在途请求。离开/取消/修改配置/清空缓存使在途结果失效。取消不能保证服务商不计费。
- 不保存聊天历史，无批量上传词库或逐条练习记录的入口。技术与验证记录：[PLAN_503](../../plans/PLAN_503_AI辅助学习实装与验证.md)。

## 已提交学习日与未完成会话（PLAN_514）

- 全局及目标报告的学习习惯读取既有每日事务台账，部分练习或结束会话中的成功答案仍计入连续天数及今日已答次数；跨日按各自date_key计数，重复题位按答题次数计，区别于今日计划的唯一词扣额。
- 目标卡连续学习随局部revision刷新；临时词没有词级事件也能计学习日，跨书习惯全局但目标词道/掌握/到期仍按当前目标范围。
- 同日台账优先于完成历史，避免跨日整轮重复归账；未来记录和0答题日不延长当前连续天数。查询不建模块表、不迁移或新增写入，失败/重试/重放与备份恢复证据见[PLAN_514](../../plans/PLAN_514_未完成练习学习日与今日统计接入.md)。
