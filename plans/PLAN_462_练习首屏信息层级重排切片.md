# 计划 462：练习首屏信息层级重排切片

## 基本信息

- **创建日期**：2026-10-07
- **状态**：已完成
- **负责人**：Little Code Sauce
- **上游计划**：[`PLAN_453`](./PLAN_453_学习与练习深入优化执行计划.md)
- **阶段**：阶段 4 - 移动端 UX 与可访问性收口（第一刀：练习首屏重排）
- **开发基线**：[`LEARNING_PRACTICE_DEVELOPMENT_GUIDE`](../docs/learning/LEARNING_PRACTICE_DEVELOPMENT_GUIDE.md) 第二章移动端体验

## 目标

将练习首屏按「状态 → 下一步 → 主操作 → 辅助设置 → 详情」重排，让 375dp 首屏即可识别当前任务并触达主操作。本切片**只重排卡片顺序，不改任何逻辑、文案、状态来源、事件语义**。

## 诊断（当前顺序 → 问题）

当前卡片顺序：PageHeader → 词本状态条 → Next 卡 → Round 设置卡 → 词道卡 → 错题本卡 → 历史卡 → 统计快照卡 → **快速启动卡（4 主操作）** → 详细 SettingTile 列表。

问题：主操作（快速启动卡）位于第 9 位，375dp 首屏（可视约 600-700dp）只能看到头部 + 词本状态 + Next 卡顶部，主操作完全下沉，违背「主操作始终可触达」。

## 目标顺序

1. PageHeader（导航/标题）
2. 词本状态条（状态）
3. Next 卡（下一步）
4. **快速启动卡（主操作，前移）**
5. Round 设置卡（辅助设置）
6. 词道卡（辅助）
7. 错题本卡（辅助）
8. 历史卡（详情）
9. **统计快照卡（详情，后移）**
10. 详细 SettingTile 列表（辅助设置）

## 详细步骤

1. 在 `practice_page.dart` 的 `ListView.children` 中，把「快速启动卡」（含 4 个 `_buildQuickLaunchCard` 的 Card）整段移动到 `_buildNextPracticeCard(...)` 之后、`_buildPracticeRoundSetupCard(...)` 之前。
2. 把「统计快照卡」（含 `_buildStatBadge` 的内联 Card）整段移动到 `_buildRecentHistoryCard(...)` 之后、详细 SettingTile 列表之前。
3. 验证：widget smoke / 既有测试不受影响；`flutter analyze`、格式、`git diff --check`。
4. 不新增/删除任何 widget，不改 i18n key、事件、状态订阅。

## 风险评估

| 风险 | 影响 | 缓解 |
|---|---|---|
| 移动卡片时误删/误改子 widget | 中 | 整段原子移动；移动前后逐行 diff 核对子树不变 |
| 视觉回归（间距/SizedBox 错位） | 低 | 保持每个 `SizedBox(height: 16)` 与卡片成对移动 |

## 不处理项

- 不改任何逻辑、状态、文案、i18n、路由。
- 不拆子页/抽屉（后续切片）。
- 不动 selector/重建范围（已有 `_PracticePageRebuildToken` + `practiceRevisionListenable`，本切片不涉及）。
- 不做真机回归（无设备，记录为后续项）。

## 验收标准

- 卡片顺序符合「目标顺序」；子树零改动（diff 只体现移动）。
- 既有测试不受影响；`flutter analyze lib/src/ui/pages/practice_page.dart` 无 error。
- `dart format`、`git diff --check` 通过。

## 验证命令

```powershell
flutter analyze --no-pub lib/src/ui/pages/practice_page.dart
flutter test --no-pub test/app_state_practice_test.dart
dart format lib/src/ui/pages/practice_page.dart
git diff --check
```

## 执行记录

### 2026-10-07

- 创建本计划并完成重排。
- `practice_page.dart`：把「快速启动卡」（含 4 个 `_buildQuickLaunchCard` 的 Card，286 行移动）从原第 9 位（统计快照卡之后）整段原子移动到 `_buildNextPracticeCard` 之后、`_buildPracticeRoundSetupCard` 之前。统计快照卡随之位于历史卡之后（详情位置）。最终顺序：PageHeader → 词本状态条 → Next 卡 → **快速启动卡** → Round 设置卡 → 词道卡 → 错题本卡 → 历史卡 → **统计快照卡** → SettingTile 列表。
- 未新增/删除任何 widget，未改 i18n key、事件、状态订阅、文案。
- 测试适配（ListView 懒构建导致的位置敏感断言）：`ui_smoke_test.dart` 两个练习页测试改为「先验证首屏 Quick start（无需滚动），再滚动到 round-setup 卡」；中文版测试同步调整。这是位置变化导致的合理测试更新，非逻辑回归。
- 验证：完整 `test/ui_smoke_test.dart` 148 项全部通过；`flutter analyze lib/src/ui/pages/practice_page.dart` 无问题；`dart format`、`git diff --check` 通过。
- 真机窄屏回归无设备，记录为后续项。
