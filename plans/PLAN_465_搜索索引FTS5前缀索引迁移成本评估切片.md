# 计划 465：搜索索引（FTS5/前缀索引）迁移成本评估切片

## 基本信息

- **创建日期**：2026-10-07
- **状态**：已完成
- **负责人**：Little Code Sauce
- **上游计划**：[`PLAN_453`](./PLAN_453_学习与练习深入优化执行计划.md)
- **阶段**：阶段 2 - 查询、导入和内存性能（评估项：FTS5/前缀索引迁移成本）

## 目标

产出 SQLite FTS5、前缀索引与当前包含搜索（`LIKE '%q%'`）的迁移成本评估文档。**只评估，不实施**——不创建虚拟表、不改 schema、不改查询。

## 现状事实（代码证据）

- 搜索 where 子句由 `wordbook_search_query.dart` 的 `buildWordbookSearchSqlPlan` 生成，4 种模式（all/word/meaning/fuzzy）全部使用 `_buildContainsLikePattern` 产出 `LIKE '%q%'` 前导通配符。
- B-tree 索引对前导 `%` 的 LIKE 无效：现有 6 个 `idx_words_search_*` 索引（`database_service_schema.dart` 204-216 行）在前导通配符下不参与查询，包含搜索必走全表扫描。
- schema 迁移为「new-only baseline」策略（`_currentSchemaVersion = 10`，`_applySchemaMigrations` 只做版本校验 + `_assertCurrentSchemaShape`，不做增量 ALTER）；新增结构需新建并回填。
- 搜索列已冗余存储 `search_word`/`search_meaning`/`search_details` 及 compact 变体，FTS5 可直接以这些列建外部内容表。

## 评估维度

1. 三条路径（保持 LIKE / 前缀索引 / FTS5）的适用场景、索引有效性、预期复杂度。
2. FTS5 迁移成本：虚拟表/外部内容表选择、回填成本、触发器同步、query 改写、降级路径（FTS5 不可用时回退 LIKE）。
3. 前缀索引的成本与局限（只覆盖前缀匹配，不能覆盖包含/模糊搜索）。
4. 风险与决策建议（不实施，仅给出后续切片的方向与前置条件）。

## 不处理项

- 不创建 FTS5 虚拟表、不改 schema、不改查询、不引入触发器。
- 不做真机性能测量（无设备/50k 基线）。

## 验收标准

- 产出 `docs/learning/LEARNING_PRACTICE_SEARCH_INDEX_EVALUATION.md`；结论有代码证据支撑；明确「未实施」边界。

## 执行记录

### 2026-10-07

- 创建本计划并完成评估。
- 实测 FTS5 可用性：`sqlite3: ^2.9.4` 捆绑 SQLite 3.43.2，临时探针创建 fts5 虚拟表成功（探针已删除）。
- 产出 [`LEARNING_PRACTICE_SEARCH_INDEX_EVALUATION`](../docs/learning/LEARNING_PRACTICE_SEARCH_INDEX_EVALUATION.md)：现状事实（4 模式全前导通配符、6 个搜索索引对前导 `%` 无效、搜索列已冗余可建外部内容表、new-only baseline 迁移策略）、三路径对比表、FTS5 迁移成本明细（建表/回填/触发器同步/查询改写/降级）与风险点（CJK 分词、fuzzy 等价、排序、baseline 协调）、前缀索引成本与「改变搜索结果」风险、决策建议与前置条件。
- 边界确认：未创建虚拟表、未改 schema/查询、未做真机测量；结论均有代码证据与实测（FTS5 可用性）支撑。
