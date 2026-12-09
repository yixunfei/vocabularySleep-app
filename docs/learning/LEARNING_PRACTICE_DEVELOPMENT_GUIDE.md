# 学习与练习开发指南

## 数据与会话

- 词本支持 `wordbook.v1`、动态字段、内置词本懒加载、轻量列表和详情 hydrate。
- 学习侧已有词本浏览、搜索、词条详情、TTS 连续播放、字段播放配置和跟读评分。
- 练习侧已有 flashcard、释义选择、拼写、mixed，会话、错题本、统计、历史和词级 SM-2 记忆进度。
- 练习域已有 `PracticeRepository`，高频答题状态使用独立 revision，部分页面使用 Riverpod selector 降低无关重建。

- `lib/src/services/learning/`：`LearningScheduler`（到期/逾期队列、新词配额、每日上限、7 日到期分桶）、`PracticeSessionEngine`（会话快照、暂停/恢复、内存快照恢复、会话 ID + 题位幂等）、`QuestionGenerator`（弱因→题型 + 轮换）、`WeakReasonAdvisor`（错因规则建议）、`LearningProgressService`（词道分布、连续天数、今日复习、目标 mastered）。
- `lib/src/models/answer_quality.dart`：again/hard/good/easy 四档与 SM-2 quality 1/3/4/5 映射，旧 `remembered ? 4 : 1` 双向解释。
- `lib/src/models/learning_goal.dart`：目标词数/期限/每日配额模型与 `dailyNewTarget`/`isAchievable`。

每次答题按会话 ID 和题位记录回执。回执、游标、统计与记忆投影在同一事务提交，页面在保存成功后切题。同一回执重放沿用已保存的结果。

恢复队列的预算由 `practice_session_limits.dart` 定义。队列最多 50,000 题，UTF-8 编码后的恢复定义最多 16 MiB，临时词条最多 16 KiB。写入与恢复使用同一组限制。

## 词库分页与今日计划

`getVisibleWordsPage` 单次最多读取 100 条。超过上限抛出 `RangeError`，非正数量返回空页。负偏移归零，超过实际词数返回空页。`LibraryPage` 按每页 60 条读取，最多保留 4 页。查询、词书或内容版本变化后使游标和窗口缓存失效。

学习入口通过 `LearningTodayPlanLoader` 异步加载计划。日期、词书或练习版本变化后重新加载，页面隐藏后丢弃旧请求的结果。启动今日练习前核对预览的日期、版本、范围和队列。

## 数据迁移与界面

1. 保留用户已有学习记录、收藏、任务词、错题、练习历史、自定义词条和词本关系。
2. 旧词库 JSON 继续可导入；输入兼容不等于运行时继续保存冗余原始 payload。
3. 迁移必须有版本号、备份/失败恢复策略、迁移报告和回滚边界；禁止在启动时无条件执行大规模 `VACUUM`。
4. 未经独立计划和回归测试，不改变现有播放顺序、TTS 配置、判题结果、记忆进度含义和路由行为。
5. 调度算法应通过接口隔离。首轮可以在现有 SM-2 上层增加计划和统计，但不得悄悄替换算法。

- 基准宽度 375 dp，内容最大宽度 600 dp，关键触摸区域至少 48 dp。
- 首屏必须明确当前词本/学习状态/下一步操作；统计、导入高级选项和算法细节进入子页面或抽屉。
- 练习答题、下一题、播放和输入反馈不能等待全局 `AppState` 重建或同步的大量数据库写入。
- 大词库使用分页、游标或有界窗口；页面只保留当前页、当前词和少量相邻详情。
- 任何连续手势、横向切题或跟读舞台必须处理父级滚动和触摸边界，并做窄屏真机回归。

## AI 辅助

- 运行时以 `AiStudyController` 作为 `AiAssistantGateway`，通过 Riverpod 注入，AI 状态不进入 AppState 答题事务。默认返回本地化模板引用，在线开关默认 false。Noop 仍供隔离测试使用。
- AI 不参与本地判题、SM-2 调度、到期计算或用户数据迁移；AI 失败不能阻断学习流程。
- 上下文按最小必要原则裁剪为当前词、当前题、弱因和用户主动选择的统计摘要，不上传整本词库。
- Provider、endpoint、模型、key、超时、缓存和速率限制必须通过依赖注入；key 复用 secure storage slot，备份/导出剥离。
- AI 入口统一支持加载、取消、失败、离线降级和清空缓存；禁止在 build 中自动发起请求。

## 性能采样

使用 `LEARNING_PERFORMANCE_TRACE=true` 在 Debug 或 Profile 构建中开启诊断。`scripts/summarize_learning_trace.py` 汇总追踪事件，`WordEntryWindow.diagnostics` 提供窗口实例的缓存计数。设备、词库与计时边界见[真机采样步骤](LEARNING_PRACTICE_DEVICE_PROFILING_SOP.md)。
