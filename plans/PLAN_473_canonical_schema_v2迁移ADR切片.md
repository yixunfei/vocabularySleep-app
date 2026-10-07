# 计划 473：canonical schema v2 迁移 ADR 切片

## 基本信息

- **创建日期**：2026-10-07
- **状态**：已完成
- **负责人**：Little Code Sauce
- **上游计划**：[`PLAN_453`](./PLAN_453_学习与练习深入优化执行计划.md)
- **阶段**：阶段 1 - 词库 canonical schema v2（迁移决策 ADR）
- **设计基础**：[`LEARNING_PRACTICE_CANONICAL_V2_FIELD_SPEC`](../docs/learning/LEARNING_PRACTICE_CANONICAL_V2_FIELD_SPEC.md)、[`LEARNING_PRACTICE_CANONICAL_V2_MAPPING_RULES`](../docs/learning/LEARNING_PRACTICE_CANONICAL_V2_MAPPING_RULES.md)（PLAN_472）

## 目标

产出词库 canonical schema v2 迁移的架构决策记录（ADR），明确 schema 版本策略、备份/回滚、事务边界、失败恢复、迁移状态机与验收门槛。**纯决策文档，不实施迁移。**

## 详细步骤

1. 复盘现有 new-only baseline schema 策略（`_currentSchemaVersion=10`）与 ADR_070 分层先例。
2. 产出 `decisions/ADR_473_wordbook_canonical_schema_v2_migration.md`。
3. 更新 PLAN_453 阶段 1 与阶段 6（必要 ADR）对应记录。

## 不处理项

- 不实施迁移、不改代码/schema/数据/迁移脚本。
- 不做测试库验证（需复制数据库，后续切片）。

## 验收标准

- ADR 含背景、决策、备选方案、后果、迁移状态机、回滚策略、验收门槛；与 PLAN_472 设计一致；明确「未实施」边界。

## 执行记录

### 2026-10-07

- 创建本计划并完成迁移 ADR。
- 产出 [`ADR_473_wordbook_canonical_schema_v2_migration`](../decisions/ADR_473_wordbook_canonical_schema_v2_migration.md)（状态：提议中）。核心决策：**双库影子迁移 + 显式切换**——不动现有表运行时 schema，v2 以影子库/影子表承载；schema 版本提升（v2 表 CREATE IF NOT EXISTS + 列断言，v1 表不变）；备份先行（复用 `_backupFilePattern`）；分批事务（每词本一事务，单批失败回滚该批）；迁移状态机（pending/in_progress/paused/completed/failed，幂等续跑）；进度 old→new word_id 映射率可测量、unmapped 标记不静默丢弃；三重校验（行数一致/抽样一致/映射率达标）后才切换读路径且可回退；entry_uid 用 PLAN_472 稳定算法不用候选 UID。
- 备选方案评估并否决：就地 ALTER（破坏 new-only baseline、失败毁库）、独立 v2 库文件（跨库一致性难）、只导入层读 v2（达不到去冗余目标）。
- 明确回滚策略（批级/整体/切换后三级）与验收门槛 5 条。
- 边界确认：纯决策文档，未实施迁移/代码/schema/数据；测试库验证与真实用户库迁移留后续切片（需 ADR 转「已接受」+ 测试库验证）。
