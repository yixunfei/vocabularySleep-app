# 计划 472：canonical schema v2 最小字段集合与映射规则设计切片

## 基本信息

- **创建日期**：2026-10-07
- **状态**：已完成
- **负责人**：Little Code Sauce
- **上游计划**：[`PLAN_453`](./PLAN_453_学习与练习深入优化执行计划.md)
- **阶段**：阶段 1 - 词库 canonical schema v2 设计（设计文档，不实施迁移）
- **数据基础**：[`LEARNING_PRACTICE_CANONICAL_MAPPING_20260927`](../docs/learning/LEARNING_PRACTICE_CANONICAL_MAPPING_20260927.md)（PLAN_455）

## 目标

产出两份正式设计文档，作为后续迁移实施的依据：
1. **最小字段集合定义**：主词条、结构化详情、检索投影、媒体引用、用户扩展的最小字段集合（含每字段的类型、必要性、来源、空值规则）。
2. **v1→v2 映射规则**：`wordbook.v1` 输入到 v2 的字段映射、重复去除规则、空字段规则、内容保留规则，以及 `entry_uid` 不稳定时的学习记录映射与冲突报告要求。

**纯设计文档，不实施迁移、不改代码、不改 schema、不改数据。**

## 详细步骤

1. 复盘 `WordEntry`/`WordFieldItem`/PLAN_455 候选结构与运行时数据边界（开发指南第三章）。
2. 产出 `docs/learning/LEARNING_PRACTICE_CANONICAL_V2_FIELD_SPEC.md`：最小字段集合定义。
3. 产出 `docs/learning/LEARNING_PRACTICE_CANONICAL_V2_MAPPING_RULES.md`：v1→v2 映射与冲突报告规则。
4. 更新 PLAN_453 阶段 1 对应勾选与执行记录。

## 风险评估

| 风险 | 影响 | 缓解 |
|---|---|---|
| 设计脱离运行时实际 | 中 | 字段定义逐项标注来源（`WordEntry.fromMap` 所需列、`word_fields` 子表、开发指南第三章） |
| 映射规则与 PLAN_455 候选不一致 | 中 | 以 PLAN_455 已验证的候选结构为基线，规则文档引用其统计数据 |

## 不处理项

- 不实施迁移、不改代码/schema/数据、不写迁移脚本。
- 不做 entry_uid 稳定映射的用户进度验证（需复制数据库，后续切片）。

## 验收标准

- 两份文档字段与规则有代码/数据证据支撑；明确「未实施」边界；PLAN_453 阶段 1 对应项勾选。

## 执行记录

### 2026-10-07

- 创建本计划并完成两份设计文档。
- 产出 [`LEARNING_PRACTICE_CANONICAL_V2_FIELD_SPEC`](../docs/learning/LEARNING_PRACTICE_CANONICAL_V2_FIELD_SPEC.md)：最小字段集合定义（主词条 5 字段、结构化详情 6 组、检索投影 2 派生、媒体引用 1、用户扩展 4 类），逐项标注类型/必要性/来源/空值规则；明确去除的运行时冗余（`source_payload_json`/`entry_json`/`extension_json`/legacy 独立列）；附与 `WordEntry.fromMap`/`WordFieldItem`/legacy key 别名的对应验证依据。
- 产出 [`LEARNING_PRACTICE_CANONICAL_V2_MAPPING_RULES`](../docs/learning/LEARNING_PRACTICE_CANONICAL_V2_MAPPING_RULES.md)：v1 三种输入形态的字段映射、词条/释义两级去重、空字段不写入、内容保留/转换保留/不再保留分类、entry_uid 稳定生成建议（明确不用 PLAN_455 候选 UID）、学习记录 old→new word_id 映射率可测量要求、四类冲突报告（保留/合并/丢弃/无法映射）。
- 边界确认：纯设计文档，未改代码/schema/数据/迁移脚本；entry_uid 稳定映射验证与 schema 版本/备份/事务/回滚留后续切片。
