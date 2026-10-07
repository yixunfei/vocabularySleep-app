# 计划 459：学习调度与会话引擎接口抽离切片

## 基本信息

- **创建日期**：2026-10-07
- **状态**：已完成
- **负责人**：Little Code Sauce
- **上游计划**：[`PLAN_453`](./PLAN_453_学习与练习深入优化执行计划.md)
- **阶段**：阶段 3 - 学习闭环与会话引擎（第一刀：接口与纯服务层）
- **开发基线**：[`LEARNING_PRACTICE_DEVELOPMENT_GUIDE`](../docs/learning/LEARNING_PRACTICE_DEVELOPMENT_GUIDE.md) 第二、三章

## 目标

抽离 `LearningScheduler`、`PracticeSessionEngine`、`QuestionGenerator` 三个接口及纯逻辑默认实现，为后续「目标、计划、会话恢复、诊断、报告」中层提供稳定边界。本切片：

1. `LearningScheduler`：基于既有 `WordMemoryProgress` 的到期复习、新词配额、每日上限、范围筛选的纯函数式调度（在现有 SM-2 数据之上只读计算，不改算法）。
2. `PracticeSessionEngine`：会话生命周期（创建、当前题、提交答案、暂停/恢复、完成）的纯状态机，含会话 ID 与重复提交幂等。
3. `QuestionGenerator`：题型策略接口（保留 flashcard/释义选择/拼写/mixed），按词与弱因历史选题型的纯逻辑。
4. 全部接口由单元测试固定行为；不接 `AppState`、不改 UI、不改 SM-2、不改数据库。

## 详细步骤

1. 新增 `lib/src/services/learning/learning_scheduler.dart`：调度接口 + 默认实现（到期/逾期排序、新词配额、每日上限、范围筛选、未来 7 日到期计数）。
2. 新增 `lib/src/services/learning/practice_session_engine.dart`：会话状态机（`PracticeSessionSnapshot` 不可变快照 + engine 推进），会话 ID 注入、暂停/恢复、幂等提交（同一题重复提交只计一次）。
3. 新增 `lib/src/services/learning/question_generator.dart`：题型选择策略接口 + 默认实现（弱因历史 → 题型映射，无历史时按轮换）。
4. 新增 `test/learning_scheduler_test.dart`、`test/practice_session_engine_test.dart`、`test/question_generator_test.dart`。
5. 不修改 `AppState`、页面、数据库、i18n catalog、SM-2。

## 风险评估

| 风险 | 影响 | 缓解 |
|---|---|---|
| 接口设计与现有 AppState 行为分叉 | 中 | 接口只承载纯逻辑；默认实现排序规则复用 `MemoryLaneSelector` 语义；不改 AppState |
| 会话状态机与现有会话页语义不一致 | 中 | 引擎只建模通用生命周期（题序/已答/暂停/完成），不预设 UI 题型细节 |
| 调度结果与现有词道不一致 | 高 | recovery/due 判定直接复用 `MemoryLaneSelector` 的公开语义（tracked/timesCorrect/consecutiveCorrect/nextReview） |

## 不处理项

- 不改 SM-2 算法、quality 映射（仍是 remembered=4/weak=1）。
- 不接 `AppState`、页面、路由、数据库、i18n。
- 不实现目标/计划持久化、报告页、诊断规则（后续切片）。
- Again/Hard/Good/Easy 细化留到调度层接入切片（需保留旧记录解释，另建映射）。

## 验收标准

- 三个新测试文件全部通过。
- 既有测试不受影响（抽查 `test/app_state_practice_test.dart`、`test/database_service_test.dart`）。
- `flutter analyze --no-pub lib/src/services/learning/` 无 error。
- 文件规模符合规范（每个文件 < 300 行）。
- `dart format`、`git diff --check` 通过。

## 验证命令

```powershell
flutter test --no-pub test/learning_scheduler_test.dart test/practice_session_engine_test.dart test/question_generator_test.dart
flutter test --no-pub test/app_state_practice_test.dart
flutter analyze --no-pub lib/src/services/learning/
dart format lib/src/services/learning/ test/learning_scheduler_test.dart test/practice_session_engine_test.dart test/question_generator_test.dart
git diff --check
```

## 执行记录

### 2026-10-07

- 创建本计划并完成全部接口层实现。
- 新增 `lib/src/services/learning/`：`learning_scheduler.dart`（`LearningScheduler` + `Sm2LearningScheduler`，到期/逾期排序、新词配额、每日上限、未来 7 日到期计数，179 行）、`practice_session_engine.dart`（`PracticeSessionEngine` + `DefaultPracticeSessionEngine`，不可变快照、会话 ID 注入、暂停/恢复、同词幂等跳过，174 行）、`question_generator.dart`（`QuestionGenerator` + `DefaultQuestionGenerator`，弱因→题型映射 + 确定性轮换，52 行）。
- 新增 18 项单元测试：调度（到期/新词分离、最逾期优先、每日上限溢出、配额截断、空配额、7 日桶计数、无 nextReview 计今天）、会话（生命周期、推进完成、同词幂等、暂停/恢复阻断、完成态忽略、快照恢复继续）、题型（偏好优先、弱因映射、首个弱因决定、确定性轮换）。
- 实现过程中修正两处设计：调度排序对「连败无 nextReview」采用恢复优先（null-first）；会话幂等语义明确为「同一 wordId 一次会话只记录一次答案，重复出现时跳过并推进游标」，均以注释标注。
- 验证：18 项新测试通过；47 项既有测试（practice + database）不受影响；`flutter analyze lib/src/services/learning/` 无问题；`dart format`、`git diff --check` 通过。
- 未修改 `AppState`、页面、数据库、i18n catalog、SM-2 算法。
