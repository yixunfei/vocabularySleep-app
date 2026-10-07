# 计划 475：canonical v2 schema 临时库最小闭环验证切片

## 基本信息

- **创建日期**：2026-10-07
- **状态**：已完成
- **负责人**：Little Code Sauce
- **上游计划**：[`PLAN_453`](./PLAN_453_学习与练习深入优化执行计划.md)
- **阶段**：阶段 1 - 词库 canonical schema v2（测试库最小闭环验证）
- **设计基础**：PLAN_472 字段规范/映射规则、ADR_473 迁移策略、PLAN_474 entry_uid 算法（已验证 mappingRate=1.0）

## 目标

在**临时内存/临时文件 SQLite 库**（非真实用户库）上，验证 ADR_473 核心机制的最小闭环：v2 影子表建表 → 从 15k JSON 经映射规则写入 v2 → 行数一致性 + entry_uid 映射率校验 + old→new 映射记录。**纯离线临时库验证，不触碰真实用户库、不改运行时、不是迁移实施。**

## 安全边界

- 只用 `sqlite3.openInMemory()` 或 `build/` 下临时文件库，用完即弃；不触碰任何真实用户数据库。
- v2 schema 用 PLAN_472 字段规范的简化影子表（`v2_words`/`v2_word_details`/`v2_word_relations` + `v2_id_map`）。
- 复用 PLAN_474 已验证的 `stableEntryUid`（mappingRate=1.0）与 PLAN_455 的 canonicalize 逻辑。
- 输出校验报告到 `build/` 新文件；不改代码运行时。

## 详细步骤

1. 新增 `scripts/verify_canonical_v2_minimal_loop.js`：内存库建 v2 影子表 → 读 15k JSON → 按映射规则写入 → 校验行数/uid 唯一性/映射记录完整 → 抽样内容一致性。
2. 新增 `scripts/tests/verify_canonical_v2_minimal_loop.test.js`：小样本覆盖建表、写入、行数一致、uid 唯一、空字段不写入、映射记录。
3. 对 15k 词库运行，产出报告。
4. 更新 PLAN_453 阶段 1 与 changelog。

## 风险评估

| 风险 | 影响 | 缓解 |
|---|---|---|
| 误当迁移实施 | 高 | 临时内存库、用完即弃；文档明确「机制验证非迁移」 |
| v2 schema 与 PLAN_472 不一致 | 中 | 字段逐项对照字段规范；测试固定 |

## 不处理项

- 不触碰真实用户数据库；不改运行时 schema/代码。
- 不做完整迁移（备份/状态机/进度重指向/读路径切换），那些需 ADR 接受。

## 验收标准

- Node 测试通过；15k 报告行数一致率 100%、uid 映射率 1.0、抽样内容一致；明确「机制验证非迁移」边界。

## 执行记录

### 2026-10-07

- 创建本计划并完成临时库最小闭环验证。
- 新增 `scripts/verify_canonical_v2_minimal_loop.dart`：内存库建 v2 影子表（`v2_words`/`v2_word_details`/`v2_id_map`）→ 读词库 JSON → 按映射规则写入（事务，失败回滚）→ 校验行数一致性、entry_uid 唯一性、id_map 完整性、抽样内容有效性。复用 PLAN_474 `stableEntryUid`。
- 新增 `test/canonical_v2_minimal_loop_test.dart` 6 项：uid 确定性/gloss 区分、空 lemma 丢弃、行数/id_map 一致、唯一约束下重复 uid 回滚、空输入。
- 对 15k 词库运行（`build/canonical-v2-minimal-loop-20261007.json`）：**15,000 词条全部写入三表（各 15,000 行）、rowParity=true、detailParity=true、mappingRate=1.0、50 抽样内容全有效**。
- 结论：ADR_473 核心机制（影子表 + 映射 + id_map + 校验）在临时内存库上验证通过，为测试库迁移验证切片提供机制基线。
- 验证：6 项测试通过；`flutter analyze` 0 error；`dart format`、`git diff --check` 通过。
- 边界确认：临时内存库用完即弃，未触碰真实用户库/运行时/schema；不做完整迁移（备份/状态机/进度重指向/读路径切换需 ADR 接受）。
