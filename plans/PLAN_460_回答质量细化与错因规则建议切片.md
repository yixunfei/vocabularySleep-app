# 计划 460：回答质量细化与错因规则建议切片

## 基本信息

- **创建日期**：2026-10-07
- **状态**：已完成
- **负责人**：Little Code Sauce
- **上游计划**：[`PLAN_453`](./PLAN_453_学习与练习深入优化执行计划.md)
- **阶段**：阶段 3 - 学习闭环与会话引擎（第二刀：质量模型 + 错因规则）
- **开发基线**：[`LEARNING_PRACTICE_DEVELOPMENT_GUIDE`](../docs/learning/LEARNING_PRACTICE_DEVELOPMENT_GUIDE.md) 第二、三章

## 目标

1. 引入 `AnswerQuality` 四档（Again/Hard/Good/Easy）模型与 SM-2 quality(0-5) 的稳定映射，并与旧 `remembered`(bool) 双向兼容，保证旧记录可解释。
2. 提供错因本地规则建议：基于既有弱因标签历史的只读规则引擎，输出用户可采纳或忽略的建议（不自动写入）。
3. 全部纯模型/服务层，单元测试固定行为；不接 AppState、不改 SM-2、不改数据库、不改 UI。

## 详细步骤

1. 新增 `lib/src/models/answer_quality.dart`：四档枚举 + `toSm2Quality()`（again=1, hard=3, good=4, easy=5）+ `fromRemembered()`/`toRemembered()` 旧记录双向映射 + `fromSm2Quality()` 旧事件解释。
2. 新增 `lib/src/services/learning/weak_reason_advisor.dart`：只读规则引擎。输入单词的弱因历史计数与连续错误信息，输出排序后的建议（含依据），规则：某弱因占比 ≥ 60% 且 ≥ 2 次 → 建议主攻该弱因；连续 ≥ 2 次错误 → 建议降低每日新词；无数据 → 无建议。
3. 新增 `test/answer_quality_test.dart` 与 `test/weak_reason_advisor_test.dart`。
4. 不修改 `AppState`、页面、数据库、i18n、SM-2、`MemoryAlgorithm`。

## 风险评估

| 风险 | 影响 | 缓解 |
|---|---|---|
| 四档到 SM-2 的映射改变既有调度结果 | 高 | 本切片只定义映射，不改调用点；`MemoryAlgorithm.sm2` 的 quality 语义不变 |
| 旧记录解释不一致 | 中 | `fromRemembered`/`fromSm2Quality` 与现有 `remembered ? 4 : 1` 完全对齐，测试固定 |
| 规则建议被误当自动判题 | 中 | 输出为「建议 + 依据」，接口文档明确用户可采纳或忽略；不写入任何状态 |

## 不处理项

- 不把四档接入答题流（UI/状态切片再做）。
- 不改 `MemoryAlgorithm.sm2`、quality 调用点、数据库 schema、i18n。
- 不做 AI 错因讲解（PLAN_458 接口已预留，UI 切片再接）。

## 验收标准

- 两个新测试文件全部通过；既有测试不受影响。
- `flutter analyze --no-pub lib/src/models/answer_quality.dart lib/src/services/learning/weak_reason_advisor.dart` 无 error。
- 文件规模符合规范（模型 < 150 行，服务 < 300 行）。
- `dart format`、`git diff --check` 通过。

## 验证命令

```powershell
flutter test --no-pub test/answer_quality_test.dart test/weak_reason_advisor_test.dart
flutter test --no-pub test/app_state_practice_test.dart test/learning_scheduler_test.dart test/practice_session_engine_test.dart
flutter analyze --no-pub lib/src/models/answer_quality.dart lib/src/services/learning/weak_reason_advisor.dart
dart format lib/src/models/answer_quality.dart lib/src/services/learning/weak_reason_advisor.dart test/answer_quality_test.dart test/weak_reason_advisor_test.dart
git diff --check
```

## 执行记录

### 2026-10-07

- 创建本计划并完成全部实现。
- 新增 `lib/src/models/answer_quality.dart`（66 行）：四档枚举 + `toSm2Quality()`（again=1/hard=3/good=4/easy=5）+ `isRemembered` + `fromRemembered()`/`fromSm2Quality()` 旧记录双向解释 + storage 序列化。映射与现有 `remembered ? 4 : 1` 完全对齐，测试固定 round-trip。
- 新增 `lib/src/services/learning/weak_reason_advisor.dart`（157 行）：`WeakReasonAdvisor` + `LocalWeakReasonAdvisor` 只读规则引擎。规则：单词级某弱因占比 ≥60% 且 ≥2 次 → focusReason；连续 ≥2 次错误 → reduceNewWords；整体 ≥3 类弱因无主导 → spreadPractice。输出「建议 + 依据 + 优先级」，不写入任何状态。
- 新增 18 项单元测试：质量映射、isRemembered、旧记录双向一致、历史事件解释与 round-trip、storage 序列化；单词级主导/空史/阈值/分散/连续错误/优先级排序、整体空分布/主导/分散/双弱因无建议。
- 验证：18 项新测试通过；25 项既有测试（practice + scheduler + engine）不受影响；`flutter analyze` 四个新文件无问题；`dart format`、`git diff --check` 通过。
- 未修改 `AppState`、页面、数据库、i18n、SM-2、`MemoryAlgorithm` 与任何 quality 调用点。
