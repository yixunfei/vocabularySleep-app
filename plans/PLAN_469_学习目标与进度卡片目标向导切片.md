# 计划 469：学习目标与进度卡片 + 目标向导切片

## 基本信息

- **创建日期**：2026-10-07
- **状态**：已完成
- **负责人**：Little Code Sauce
- **上游计划**：[`PLAN_453`](./PLAN_453_学习与练习深入优化执行计划.md)
- **阶段**：阶段 3 - 学习闭环与会话引擎（接入第三刀：报告卡 + 目标向导 UI）

## 目标

把已接入的 `learningGoal`/`learningProgressReport`/`learningDailySchedule` 渲染为练习页的一张「学习目标与进度」卡片，并提供 3 步目标向导。这是 PLAN_453 阶段 3 验收（「3 步内建立一个可执行目标」）的最后一步，也是第一个新增 i18n key 的切片。

## 体验设计（ui-ux-governance）

- **用户任务**：用户想「知道自己今天该学什么、离目标多远」并能快速设定目标。
- **User effort**：3 步向导（词数 → 期限 → 每日新词配额），每步提供合理默认值（词数默认 600、期限默认 30 天、配额按 `dailyNewTarget` 推导），减少输入；可取消、可返回上一步、保存前可回看。
- **Visual hierarchy**：复用 `Card`/`titleLarge`/`bodySmall`/`FilledButton`/`OutlinedButton`/`_buildStatBadge` 设计 token；卡片插在 Next 卡后、快速启动卡前（延续 PLAN_462「状态→下一步→主操作」）。
- **Interaction states**：空目标态（引导设定）/进度态（完成度、连续天数、今日到期、词道分布）/保存后即时刷新；损坏容错已由 PLAN_468 覆盖。
- **Inclusive**：375dp 基准、48dp 触摸区、文本可换行、进度用 `LinearProgressIndicator` + 文本双通道（不依赖颜色）。

## 详细步骤

1. 新增 i18n key（约 18 个，域 `practice.learning.*`），同步 `app_texts.csv`（7 语言）与 `app_text_registry.json`。
2. 新增 `lib/src/ui/pages/practice_learning_goal_card.dart`：报告卡片（目标进度条 + 连续天数/今日到期/词道分布 badges + 空目标引导按钮）。
3. 新增 `lib/src/ui/pages/learning_goal_setup_sheet.dart`：3 步目标向导 bottom sheet（词数 → 期限 → 每日新词配额 → 保存）。
4. 在 `practice_page.dart` 把卡片插入 Next 卡后（纯 UI 接线，不改卡片自身逻辑）。
5. 新增 `test/practice_learning_goal_card_test.dart`（widget 测试：空目标态、进度态、向导 3 步保存）。
6. 运行 i18n 审计、维护报告、UI smoke、既有测试。

## 风险评估

| 风险 | 影响 | 缓解 |
|---|---|---|
| 新增 i18n key 不同步导致审计失败 | 中 | CSV + registry 同步后跑 `audit_i18n_placeholders.js` + `maintain_i18n_catalog.js` |
| 向导表单状态丢失 | 中 | sheet 内 `StatefulWidget` 自持有表单状态；取消不保存；保存前显示摘要 |
| 卡片破坏首屏布局 | 中 | 复用既有 Card 设计语言；插入位置延续 PLAN_462；UI smoke 验证 |

## 不处理项

- 不改判题、SM-2、练习写入、数据库 schema。
- 不做里程碑/徽章/分享/AI 讲解接入。
- 不修改既有卡片逻辑（仅插入新卡）。

## 验收标准

- 3 步向导可建立目标并即时显示进度；空目标态有引导；375dp 布局无溢出。
- i18n 审计与维护报告通过；新 widget 测试通过；既有测试不受影响。

## 执行记录

### 2026-10-07

- 创建本计划并完成报告卡 + 目标向导 UI。
- **i18n**：新增 23 个 `practice.learning.*` key（7 语言），同步 `app_texts.csv` 与 `app_text_registry.json`；`audit_i18n_placeholders.js`（missing=0/mismatch=0）与 `maintain_i18n_catalog.js`（fatal 全 0、23 key 全被引用）通过。临时追加脚本用后已删除。
- **新增组件**：`practice_learning_goal_card.dart`（报告卡：空目标引导/进度条/连续天数/今日到期/每日新词目标 badges/词道分布摘要，复用 Card/titleLarge/badge 设计语言）与 `learning_goal_setup_sheet.dart`（3 步向导 bottom sheet：词数→期限→每日新词配额→摘要保存，默认值 + 上一步/取消）。
- **接线**：`practice_page.dart` 把卡片插入快速启动卡**之后**（Round 设置卡前）。**实现中修正位置**：初版插在 Next 卡后，把 Quick start 挤出首屏导致 smoke 失败——移到快速启动卡后，保持 PLAN_462「状态→下一步→主操作」首屏不变，目标卡作为主操作后的进度反馈。
- **测试**：新增 `practice_learning_goal_card_test.dart` 5 项 widget 测试（空态、进度态、向导 3 步保存、上一步、取消）；`_FakeAppState` 补 5 个新成员 fake 实现。
- 验证：5 项 widget 测试 + 16 项目标相关测试通过；4 项练习页 smoke 通过；i18n 审计/维护报告通过；`flutter analyze` 0 error；`dart format`、`git diff --check` 通过。
- 未改判题/SM-2/练习写入/schema。
