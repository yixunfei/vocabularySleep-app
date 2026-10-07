# canonical schema v2 最小字段集合定义（wordbook.v2-draft）

## 文档信息

- **日期**：2026-10-07
- **配套计划**：[`PLAN_472`](../../plans/PLAN_472_canonical_schema_v2字段集合与映射规则设计切片.md)
- **上游计划**：[`PLAN_453`](../../plans/PLAN_453_学习与练习深入优化执行计划.md) 阶段 1
- **数据基础**：[`LEARNING_PRACTICE_CANONICAL_MAPPING_20260927`](./LEARNING_PRACTICE_CANONICAL_MAPPING_20260927.md)（PLAN_455）
- **性质**：**设计文档，未实施**。未改代码/schema/数据。

## 一、设计目标与边界

去掉运行时冗余（`WordEntry` 同时承载旧字段、动态字段、恢复内容与序列化兼容逻辑；词库在原始 JSON、兼容列、`word_fields` 子表、`extension_json`、`entry_json` 间重复保存），定义 canonical `wordbook.v2-draft` 的最小字段集合。

约束（开发指南第二、三章）：
- 保留用户学习记录、收藏、任务词、错题、自定义词条。
- 旧词库 JSON 继续可导入；输入兼容 ≠ 运行时继续保存冗余原始 payload。
- 词库内容边界：词面、主释义、结构化词性/释义组、精选例句、发音、词形、关系词、词根词缀、必要标签。

## 二、最小字段集合

### 1. 主词条（entry，必需）

| 字段 | 类型 | 必要性 | 来源/证据 | 空值规则 |
|---|---|---|---|---|
| `entry_uid` | string | 必需 | 稳定唯一键（PLAN_455 候选；当前运行时 `words.entry_uid` 列） | 生成后非空；缺失时按映射规则生成 |
| `lemma` | string | 必需 | 词面（`words.word`，`WordEntry.word`） | 非空；空词条丢弃 |
| `normalized_lemma` | string | 必需 | 检索归一化词面（`words.search_word`/`search_word_compact`，`search_text_normalizer`） | 由 `lemma` 派生，非空 |
| `primary_gloss` | string? | 可选 | 主释义（`words.primary_gloss`，`WordEntry.primaryGloss`） | 可空；空则不写入 |
| `sort_index` | int | 必需 | 词库内排序（`words.sort_index`，`_wordOrderClause`） | 缺省 0 |

### 2. 结构化详情（structured detail，可选组）

| 字段 | 类型 | 必要性 | 来源/证据 | 空值规则 |
|---|---|---|---|---|
| `glosses` | string[] | 核心 | 去重后释义组（PLAN_455 由 `meanings_zh` 与词性重复释义投影；`WordFieldItem(key='meaning'/'meanings_zh')`） | 空数组不写入 |
| `parts_of_speech` | object[] | 核心 | 词性组（`WordFieldItem(key='parts_of_speech')`；每项含 `pos` 与 `glosses[]`） | 空数组不写入 |
| `pronunciations` | object[] | 核心 | 发音（`WordFieldItem(key='pronunciations')`；音标/口音/音频引用） | 空数组不写入 |
| `examples` | object[] | 精选 | 例句（`WordFieldItem(key='examples')`；PLAN_455 非空 1,959 条） | 空数组不写入；精选上限见映射规则 |
| `forms` | object[] | 可选 | 词形变化（`WordFieldItem(key='variations'/'forms')`；PLAN_455 非空 4,317 条） | 空数组不写入 |
| `relations` | object | 可选 | 关系词（`synonyms`/`antonyms`/`related`/`derived`/`similar_words`；PLAN_455 非空 333-1,774 条） | 子键空则不写入 |

### 3. 检索投影（retrieval projection，派生）

| 字段 | 类型 | 必要性 | 来源/证据 | 空值规则 |
|---|---|---|---|---|
| `search_text` | string | 必需 | 全文检索归一化文本（`words.search_meaning`/`search_details` 派生） | 由 glosses/POS/examples 派生 |
| `search_compact` | string | 必需 | 模糊检索归一化文本（`words.search_details_compact` 派生） | 同上 |

### 4. 媒体引用（media reference，可选）

| 字段 | 类型 | 必要性 | 来源/证据 | 空值规则 |
|---|---|---|---|---|
| `media` | object[] | 可选 | 媒体项（`WordFieldMediaItem`；`word_field_media` 子表：type/source/label/mime） | 空数组不写入；仅存引用不存二进制 |

### 5. 用户扩展（user extension，可选）

| 字段 | 类型 | 必要性 | 来源/证据 | 空值规则 |
|---|---|---|---|---|
| `extra` | object | 可选 | 非核心扩展字段（`WordFieldItem` 中 key 不在核心集合的项；PLAN_455 候选 `extra`） | 空数组字段不写入 `extra` |
| `style` | object | 可选 | 展示样式（`WordFieldStyle`；`word_field_styles` 子表） | 空样式不写入 |
| `tags` | string[] | 可选 | 标签（`WordFieldItem.tags`；`word_field_tags` 子表） | 空数组不写入 |
| `etymology`/`roots`/`affixes`/`memory`/`culture`/`story` | string? | 可选 | 词源/词根/词缀/记忆/文化/故事（legacy 兼容列，`WordEntry.etymology` 等） | 空则不写入 |

## 三、明确去除的运行时冗余

以下为 v1 兼容产物，v2 **不再作为运行时存储**（导入时可读、运行时不存）：

- `source_payload_json`（原始 payload 冗余）：导入解析后即弃，不回写。
- `entry_json`（恢复内容冗余）：其结构化内容并入上述字段后不再单独保存。
- `extension_json`（动态字段冗余）：并入 `extra` 后不再单独保存。
- legacy 兼容列（`meaning`/`examples`/`etymology`/`roots`/`affixes`/`variations`/`memory`/`story` 独立列）：并入 `glosses`/`examples`/`extra`，不再逐列冗余（保留 `primary_gloss` 作为检索/展示主释义）。

## 四、与现有运行时的对应（验证依据）

- `WordEntry.fromMap` 读取的列 → 本规范字段：`id/wordbook_id/word/meaning/entry_uid/primary_gloss/schema_version/sort_index/etymology/roots/affixes/variations/memory/story/fields_json/extension_json/entry_json/raw_content/source_payload_json`（`database_service_wordbook_query.dart` `_wordEntryFullSelectColumns`）。
- `WordFieldItem` 结构（key/label/value/style/tags/media）→ 本规范的结构化详情 + 用户扩展。
- legacy key 集合与别名（`word_field.dart` `_legacyOrder`/`_legacyKeyAliases`）→ 映射规则的输入归一化依据。

## 五、本设计未做的事

- 未定义 entry_uid 的稳定生成算法（PLAN_455 候选 UID 仅用于统计，见映射规则文档）。
- 未定义 SQLite schema 版本、备份、事务、迁移状态（后续切片）。
- 未实施任何迁移；未改代码/schema/数据。
