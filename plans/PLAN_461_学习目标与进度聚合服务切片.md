# 计划 461：学习目标与进度聚合服务切片

## 基本信息

- **创建日期**：2026-10-07
- **状态**：已完成
- **负责人**：Little Code Sauce
- **上游计划**：[`PLAN_453`](./PLAN_453_学习与练习深入优化执行计划.md)
- **阶段**：阶段 3 - 学习闭环与会话引擎（第三刀：目标模型 + 进度聚合纯服务）
- **开发基线**：[`LEARNING_PRACTICE_DEVELOPMENT_GUIDE`](../docs/learning/LEARNING_PRACTICE_DEVELOPMENT_GUIDE.md) 第二、三章

## 目标

1. 新增 `LearningGoal` 模型：目标词数、期限、每日新词/复习配额，含进度计算的纯方法。
2. 新增 `LearningProgressReport` 聚合服务：从既有 `WordMemoryProgress`、`PracticeSessionRecord` 只读推导连续学习天数、词道分布（learning/familiar/mastered/new）、未来 7 日到期、目标完成度。
3. 全部纯模型/服务层、单元测试固定；不接 AppState、不持久化、不改数据库/UI/i18n。

## 详细步骤

1. 新增 `lib/src/models/learning_goal.dart`：目标模型 + `isAchievable`/`dailyNewTarget`/`dailyReviewTarget` 纯推导 + storage 序列化。
2. 新增 `lib/src/services/learning/learning_progress_service.dart`：`LearningProgressService` 接口 + 默认实现。输入会话历史与进度 map，输出 `LearningProgressReport`（连续天数、词道分布、7 日到期、目标完成度、今日完成度）。
3. 新增 `test/learning_goal_test.dart` 与 `test/learning_progress_service_test.dart`。
4. 不修改 AppState、页面、数据库、i18n、SM-2；不引入持久化。

## 风险评估

| 风险 | 影响 | 缓解 |
|---|---|---|
| 连续天数与现有统计不一致 | 中 | 从 `PracticeSessionRecord.createdAt` 按自然日去重推导，规则单一且测试固定 |
| 词道分布与 SM-2 memoryState 分叉 | 高 | 分布直接读 `WordMemoryProgress.memoryState` 字段，不重新计算 |
| 目标模型过早绑定 UI 表单 | 中 | 模型只承载数据与纯推导，不含任何展示文案 |

## 不处理项

- 不持久化目标（repository/DB schema 留后续切片）。
- 不接 AppState/UI；不做里程碑/徽章/分享。
- 不改 SM-2、会话历史结构、i18n。

## 验收标准

- 两个新测试文件全部通过；既有测试不受影响。
- `flutter analyze --no-pub` 新文件无 error；文件规模合规（模型 < 150 行，服务 < 300 行）。
- `dart format`、`git diff --check` 通过。

## 验证命令

```powershell
flutter test --no-pub test/learning_goal_test.dart test/learning_progress_service_test.dart
flutter test --no-pub test/learning_scheduler_test.dart test/app_state_practice_test.dart
flutter analyze --no-pub lib/src/models/learning_goal.dart lib/src/services/learning/learning_progress_service.dart
dart format lib/src/models/learning_goal.dart lib/src/services/learning/learning_progress_service.dart test/learning_goal_test.dart test/learning_progress_service_test.dart
git diff --check
```

## 执行记录

### 2026-10-07

- 创建本计划并完成全部实现。
- 新增 `lib/src/models/learning_goal.dart`（113 行）：目标模型 + `isValid`/`remainingDays`/`dailyNewTarget`（均摊剩余词数且不超配额，过期积压到今天）/`completionRatio`/`isAchievable` + storage 序列化。
- 新增 `lib/src/services/learning/learning_progress_service.dart`（208 行）：`LearningProgressService` + `DefaultLearningProgressService`。从 `WordMemoryProgress` 与会话历史只读推导：`LaneDistribution`（new/learning/familiar/mastered，直接读 memoryState）、未来 7 日到期分桶（逾期归今天）、连续学习天数（今天或昨天起算、空会话不计）、今日已复习、目标 mastered 计数。
- 新增 22 项单元测试：目标有效性/剩余天数/每日新词目标/完成度/可达成性/storage round-trip 与缺省；词道分布、到期计数、streak 四种边界、今日复习求和。实现中修正一处测试构造：过期目标可达成性测试需 createdAt 早于 deadline（`isValid` 要求）。
- 验证：22 项新测试通过；25 项既有测试（practice + scheduler + engine）不受影响；`flutter analyze` 四个新文件无问题；`dart format`、`git diff --check` 通过。
- 未修改 AppState、页面、数据库、i18n、SM-2；未引入持久化。
