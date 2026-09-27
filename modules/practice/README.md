# practice 模块说明

## 模块概述
`practice` 模块承载练习会话、错题追踪、统计汇总与练习回顾展示。

## 架构设计（当前阶段）
- 当前仍由 `AppState` 承载主要练习状态与行为编排。
- 已完成模块开关接入：可通过模块管理页控制入口可见性与访问性。
- 已完成仓库首刀接入：练习域数据库读写通过 `PracticeRepository` 进入数据层。
- 后续阶段将继续拆分为独立状态容器与用例层。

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
