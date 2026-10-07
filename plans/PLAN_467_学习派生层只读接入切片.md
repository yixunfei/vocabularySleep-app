# 计划 467：学习派生层只读接入切片

## 基本信息

- **创建日期**：2026-10-07
- **状态**：已完成
- **负责人**：Little Code Sauce
- **上游计划**：[`PLAN_453`](./PLAN_453_学习与练习深入优化执行计划.md)
- **阶段**：阶段 3 - 学习闭环与会话引擎（接入第一刀：只读派生层）

## 目标

把 PLAN_459/461 的**只读**服务（`Sm2LearningScheduler`、`DefaultLearningProgressService`）以**派生只读 getter** 形式接入 `AppState`，作用于当前词本范围。**不新增任何写入路径、不持久化、不改 UI、不改判题/调度/SM-2/数据库**。

## 接入边界（风险控制）

- 只调用纯服务：输入 `_practiceStore.wordMemoryProgressByWordId` 与 `_practiceStore.sessionHistory`（均为已存在的内存数据），输出派生报告/队列。
- 不调用任何 `upsert`/`persist`/`notify`；不改变既有 getter 行为。
- 复用现有 `_practiceStore.wordMemoryProgressRevision` 与 revision 机制，不新增订阅通道。

## 详细步骤

1. `AppState` 新增只读 getter `learningProgressReport`（`LearningProgressReport`）：以当前词本 `_words` 的 id 为范围，调用 `DefaultLearningProgressService.buildReport`。
2. `AppState` 新增只读方法 `learningDailySchedule({int dailyReviewLimit, int newWordQuota})`（`LearningSchedule`）：调用 `Sm2LearningScheduler.buildDailySchedule`。
3. 新增 `test/app_state_learning_derived_test.dart`：用既有测试 double 构造带进度/会话历史的 AppState，断言派生报告与队列正确且**不改变**既有练习 getter。
4. 抽查既有练习测试不受影响。

## 风险评估

| 风险 | 影响 | 缓解 |
|---|---|---|
| 派生 getter 拖慢高频重建 | 中 | 只读 getter 按需调用（UI 触发），不在 build/notify 链路自动计算；文档标注「勿在 build 中每帧调用」 |
| 与既有练习 getter 语义分叉 | 高 | 服务输入直接复用 `_practiceStore` 同源数据；词道/到期语义与 `MemoryLaneSelector` 对齐（服务层已保证） |

## 不处理项

- 不持久化 `LearningGoal`（repository/DB schema 是另一高风险子切片）。
- 不接 UI（报告页/目标向导是后续切片）。
- 不改任何写入路径、判题、SM-2、调度、i18n。

## 验收标准

- 新测试通过；既有练习/调度/引擎测试不受影响。
- `flutter analyze` 改动文件无 error；`dart format`、`git diff --check` 通过。

## 执行记录

### 2026-10-07

- 创建本计划并完成只读派生层接入。
- `AppState` 新增两个只读派生成员（不改任何写入路径）：
  - `learningProgressReport`（getter）：范围为「已跟踪进度词」∪「当前词本词」的并集 id，调用 `DefaultLearningProgressService.buildReport`。
  - `learningDailySchedule({dailyReviewLimit, newWordQuota})`（方法）：范围 `_words`，调用 `Sm2LearningScheduler.buildDailySchedule`。
  - 两个服务实例为 `static const`，附注释标注「只读派生、勿在 build/notify 链路每帧调用」。
- 实现中修正一处设计：`learningProgressReport` 范围由「仅当前词本」改为「已跟踪词 ∪ 当前词本」，避免依赖词本加载状态（全局报告语义，已跟踪词即使不在当前词本也计入），测试/生产都更稳健。
- 新增 `test/app_state_learning_derived_test.dart` 5 项测试：空状态报告、跟踪进度词道分布、今日会话计入 reviewedToday/streak、空词本空队列、派生调用不改变既有练习 getter。
- 验证：5 项新测试通过；27 项既有测试（practice + scheduler + progress）不受影响；`flutter analyze` 改动文件 0 error（仅 5 条既有 initializing-formals info）；`dart format`、`git diff --check` 通过。
- 未新增写入路径、未持久化、未改 UI/判题/SM-2/数据库/i18n。
