# 计划 476：学习/练习操作桌面 Stopwatch 基线切片

## 基本信息

- **创建日期**：2026-10-07
- **状态**：已完成
- **负责人**：Little Code Sauce
- **上游计划**：[`PLAN_453`](./PLAN_453_学习与练习深入优化执行计划.md)
- **阶段**：阶段 0 - 基线与数据画像（profile 数据采集）
- **开发基线**：[`LEARNING_PRACTICE_DEVELOPMENT_GUIDE`](../docs/learning/LEARNING_PRACTICE_DEVELOPMENT_GUIDE.md) 第五章

## 目标

用 `Stopwatch` + 同条件重复测量，建立学习首页、搜索、详情、练习切题（下一题）、答题写入的**桌面基线数据**（非真机）。填补阶段 0「记录 profile 数据」的桌面基线部分，为后续优化提供「同一设备、同一词库规模、同一操作步骤」的可比基线。

## 关键边界（开发指南第五章）

- **明确标注非真机**：桌面（Windows）测试环境，不代表真机性能；不宣称任何「性能已改善」。
- 测量方式遵循文档：`Stopwatch` + 同条件重复（≥20 次），报告 p50/p95/min/max。
- 用真实的 `AppDatabaseService`（内存/临时 SQLite）+ 15k 词库规模样本（或测试可控的等比样本），不用 fake。

## 详细步骤

1. 新增 `scripts/profile_learning_operations.dart`：对搜索（多种查询）、详情 hydrate、getWords/getWordsLite、练习切题推进、答题写入（upsert progress + insert event）做 ≥20 次 Stopwatch 测量，输出 p50/p95/min/max 到 `build/`。
2. 新增 `test/profile_learning_operations_test.dart`：小样本验证测量脚本结构（不验证具体数值）。
3. 对 15k 词库运行，产出基线报告。
4. 更新 PLAN_453 阶段 0 与 changelog。

## 风险评估

| 风险 | 影响 | 缓解 |
|---|---|---|
| 误当桌面数据为真机结论 | 高 | 报告与文档明确标注「桌面基线，非真机」；不写入任何「已改善」结论 |
| 测量环境噪声 | 中 | 同条件重复 + p50/p95/min/max；预热后测量 |

## 不处理项

- 不做真机测量（无设备）；不宣称性能改善。
- 不改运行时/查询/学习语义。

## 验收标准

- 报告含各操作 p50/p95/min/max 与样本规模、环境标注；明确「桌面基线，非真机」。

## 执行记录

### 2026-10-07

- 创建本计划并完成桌面 Stopwatch 基线。
- 新增 `scripts/profile_learning_operations.dart`：真实 `AppDatabaseService`（临时 SQLite，测试内经 path_provider mock）+ 可控词库样本，对 9 个操作（getWordsLite_100/getWords_100_full/search_all/search_word/search_fuzzy/hydrate_detail/advance_question_index/answer_progress_upsert/answer_event_insert）各做 25 次 Stopwatch 测量，输出 p50/p95/min/max；预热后测量。
- 新增 `test/profile_learning_operations_test.dart` 2 项：结构验证（9 操作、25 样本、min≤p50≤p95≤max 有序）+ 报告产物生成（1500 词等比样本，`build/profile-learning-operations-20261007.json`）。
- 15k 等比样本基线结果（桌面，1500 词）：search_all p95=461µs、search_word p95=151µs、search_fuzzy p95=1.3ms、hydrate_detail p95=66µs、answer_progress_upsert p95=78µs、answer_event_insert p95=88µs、getWordsLite_100 p95=941µs、getWords_100_full p95=6.5ms、advance_question_index≈0。
- 明确标注「桌面基线，非真机」；脚本/报告不宣称任何性能改善；真机 profile 仍需后续采集。
- 实现中修正：`database.dispose()` 返回 void 不可 await；脚本 main 依赖 path_provider 平台通道，故经测试环境（mock 通道）运行与产物生成，逻辑由测试覆盖。
- 验证：2 项测试通过；`flutter analyze` 0 error；`dart format`、`git diff --check` 通过。
