# 计划 468：学习目标 settings 持久化接入切片

## 基本信息

- **创建日期**：2026-10-07
- **状态**：已完成
- **负责人**：Little Code Sauce
- **上游计划**：[`PLAN_453`](./PLAN_453_学习与练习深入优化执行计划.md)
- **阶段**：阶段 3 - 学习闭环与会话引擎（接入第二刀：目标 settings 持久化）

## 目标

把 `LearningGoal` 以 JSON 形式持久化到既有 `settings` 表（KV 存储），**零 schema 迁移**、不触碰 new-only baseline 约束，并在 `AppState` 提供读取/保存/清除路径。不接 UI（目标向导是后续切片）。

## 关键安全论证

- schema 为 new-only baseline（`_currentSchemaVersion=10`，拒绝旧版本库，新增表会破坏既有用户库）。
- `settings` 表是 KV 存储（`getSetting`/`setSetting`），**新增 setting key 不需要 schema 变更**——这是 LearningGoal 持久化的安全通道。
- 复用 PLAN_461 `LearningGoal.toMap/fromMap` 序列化，与 `practiceDashboard` 等既有 settings 持久化同模式。

## 详细步骤

1. `AppState` 新增：
   - `learningGoal`（getter）：从 settings 读取 `learning_goal_v1` key，`jsonDecode` → `LearningGoal.fromMap`，异常/缺失返回 null。
   - `saveLearningGoal(LearningGoal goal)`（写入路径）：`goal.toMap` → `jsonEncode` → `setSetting`；独立持久化，不触碰判题/SM-2/练习写入。
   - `clearLearningGoal()`：清除该 key。
2. 持久化走 `_practiceStore` revision 通知（复用既有通道，不新增订阅）。
3. 新增 `test/app_state_learning_goal_test.dart`：保存→读取 round-trip、清除、损坏 JSON 容错、不影响既有练习 getter。
4. 抽查既有练习测试不受影响。

## 风险评估

| 风险 | 影响 | 缓解 |
|---|---|---|
| 写入路径与练习持久化相互干扰 | 中 | 独立 setting key + 独立方法，复用 `_practiceStore.notifyChanged` 单一通道；测试固定不影响既有 getter |
| 损坏 JSON 导致启动崩溃 | 中 | getter 内 try/catch 返回 null；测试覆盖损坏数据 |

## 不处理项

- 不改数据库 schema、不加表、不动 new-only baseline。
- 不接 UI（目标向导/报告页后续切片）。
- 不改判题、SM-2、练习写入路径、i18n。

## 验收标准

- 新测试通过；既有练习/派生测试不受影响。
- `flutter analyze` 改动文件 0 error；`dart format`、`git diff --check` 通过。

## 执行记录

### 2026-10-07

- 创建本计划并完成目标 settings 持久化接入。
- `SettingsService` 新增 `learningGoalKey='learning_goal_v1'` + `loadLearningGoal()`（缺失/损坏返回 null，启动安全）/`saveLearningGoal(goal)`/`clearLearningGoal()`，复用 settings KV 通道与 `practiceDashboard` 同模式，零 schema 迁移。
- `AppState` 新增 `learningGoal`（getter，懒加载缓存）/`saveLearningGoal(goal)`/`clearLearningGoal()`，写入路径独立于判题/SM-2/练习写入，通知复用 `_practiceStore.notifyChanged()` 单一通道。
- 新增 `test/app_state_learning_goal_test.dart` 6 项测试：未设置时 null、保存 round-trip、重启后持久化（新 AppState 同 store）、清除、损坏 JSON 容错、不影响练习计数器。
- 验证：6 项新测试通过；23 项既有测试（practice + derived + goal）不受影响；`flutter analyze` 0 error；`dart format`、`git diff --check` 通过。
- 未改 schema、未加表、未接 UI、未改判题/SM-2/练习写入路径/i18n。
