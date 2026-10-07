# canonical schema v2：wordbook.v1 → v2 映射规则与冲突报告

## 文档信息

- **日期**：2026-10-07
- **配套计划**：[`PLAN_472`](../../plans/PLAN_472_canonical_schema_v2字段集合与映射规则设计切片.md)
- **上游计划**：[`PLAN_453`](../../plans/PLAN_453_学习与练习深入优化执行计划.md) 阶段 1
- **字段定义**：[`LEARNING_PRACTICE_CANONICAL_V2_FIELD_SPEC`](./LEARNING_PRACTICE_CANONICAL_V2_FIELD_SPEC.md)
- **数据基础**：[`LEARNING_PRACTICE_CANONICAL_MAPPING_20260927`](./LEARNING_PRACTICE_CANONICAL_MAPPING_20260927.md)（PLAN_455）
- **性质**：**设计文档，未实施**。未改代码/schema/数据。

## 一、映射总览

v1 输入三种形态均需映射到 v2 最小字段集合：
1. 原始 JSON 词库（`wordbook.v1`，如 `assets/en_zh_15000_wordbook.json`）。
2. 运行时兼容列（`words` 表的 legacy 列 + `fields_json`/`extension_json`/`entry_json`/`raw_content`）。
3. `word_fields` 子表（结构化动态字段）。

## 二、字段映射规则

### 词面与标识

- `lemma` ← `word`（v1 `word` 字段 / `words.word` 列）。空词面词条**丢弃并计入冲突报告**。
- `normalized_lemma` ← `normalizeSearchText(lemma)`（复用 `search_text_normalizer`；对应 `words.search_word`/`search_word_compact` 的生成逻辑）。
- `entry_uid` ← 见「entry_uid 映射」节。
- `primary_gloss` ← v1 `primaryGloss`/`primary_gloss`，或 `meanings_zh[0]`/`glosses[0]` 的首条主释义。
- `sort_index` ← v1 `sortIndex`/`sort_index`，缺省按输入顺序。

### 释义与词性

- `glosses` ← 合并 `meaning`（legacy 列）、`meanings_zh`、`parts_of_speech[].glosses[]`，**去重**（PLAN_455 已验证去重逻辑：同词性内部重复释义投影为去重后的 glosses）。空数组不写入。
- `parts_of_speech` ← v1 `partsOfSpeech`/`parts_of_speech` 字段或 `WordFieldItem(key='parts_of_speech')`，每项 `{pos, glosses[]}`；空 glosses 的 POS 项保留 pos 标签、丢弃空 glosses。

### 例句与词形

- `examples` ← v1 `examples` 或 `WordFieldItem(key='examples')`；**精选**（去重、去空串、长度上限，具体阈值见 PLAN_455 候选逻辑）。空数组不写入。
- `forms` ← `variations`/`forms`/`morphology`（`WordFieldItem(key='variations'/'forms'/'morphology')`）。空数组不写入。

### 关系词

- `relations.synonyms`/`antonyms`/`related`/`derived`/`similar_words` ← 对应 `WordFieldItem` key；空子键不写入。

### 检索投影（派生，不直接映射）

- `search_text`/`search_compact` 由 `glosses`/`parts_of_speech`/`examples` 派生（复用现有 `search_meaning`/`search_details`/`search_details_compact` 生成逻辑），不从 v1 原样复制。

### 媒体与用户扩展

- `media` ← `WordFieldMediaItem`（`word_field_media` 子表）：type/source/label/mime；仅存引用。
- `extra` ← `WordFieldItem` 中 key 不在核心集合（meaning/meanings_zh/pronunciations/parts_of_speech/examples/variations/forms/morphology/synonyms/antonyms/related/derived/similar_words）的项；**空数组字段不写入 `extra`**（PLAN_455 已验证）。
- legacy 独立列（`etymology`/`roots`/`affixes`/`memory`/`culture`/`story`）→ `extra` 对应键；空则不写入。
- `style`/`tags` ← `word_field_styles`/`word_field_tags` 子表。

## 三、重复去除规则

1. **词条级**：`normalized_lemma` 去首尾空白后精确重复（保留大小写差异）视为重复组。PLAN_455 对仓库 15k 词库的统计为 0 重复组。
2. **释义级**：同 entry 内 glosses 去重；同 POS 内部重复释义合并。
3. **不自动合并词条**：重复组只标记不合并，交由人工/迁移报告决策（风险缓解：去重导致释义/例句丢失为高，只合并确定重复，保留无法判定项并标记）。

## 四、空字段规则

- 空数组（`[]`）、空对象（`{}`）、空字符串（`''`/`null`）字段**一律不写入** v2。
- 这是 PLAN_455 估算减少 73.64% 体积的主要来源（15k 词库大量空数组）。

## 五、内容保留规则

- **全部保留**：glosses、parts_of_speech、pronunciations、examples（精选内）、forms、relations、media、style、tags、非空 extra。
- **转换保留**：legacy 独立列 → extra；`word_fields` 子表 → 结构化详情/扩展。
- **不再保留为运行时存储**：`source_payload_json`、`entry_json`、`extension_json`（导入解析后即弃，内容已并入上述字段）。
- **无法判定项**：标记 `needs_manual_review`，保留原值，不丢弃。

## 六、entry_uid 映射与学习记录冲突报告

### entry_uid 生成

- v1 已有 `entry_uid`（`words.entry_uid` 列）则沿用；缺失时按稳定算法生成（**不得**使用 PLAN_455 的候选 UID——其 `normalized_word + word + index` 哈希含 index，词库内容变化时不稳定）。
- 稳定算法建议（设计，未实施）：`normalized_lemma + wordbook_scope + primary_gloss` 的内容哈希；同词面同词本多义词条以 `primary_gloss` 区分。

### 学习记录映射

- 用户进度（`progress.word_id`）、收藏、任务词、错题、练习事件（`word_memory_events.word_id`）以 `word_id` 关联；迁移若重建 `words.id`，必须建立 `old_word_id → new_word_id` 映射表。
- **映射率必须可测量**：迁移报告输出 `total / mapped / unmapped` 计数；unmapped 进度不得静默丢弃。

### 冲突报告要求

迁移工具必须逐条输出四类：
1. **保留**：字段 → v2 字段的成功映射。
2. **合并**：去重合并的释义/POS（附合并前后值）。
3. **丢弃**：空字段、原始 payload 冗余、无法识别的字段（附原因）。
4. **无法映射**：entry_uid 冲突、学习记录找不到新 word_id、结构无法解析（附原值与 `needs_manual_review` 标记）。

## 七、本设计未做的事

- 未实现 entry_uid 稳定生成算法与用户进度映射验证（需复制数据库，后续切片）。
- 未定义 SQLite schema 版本、备份、事务、迁移状态、回滚（后续切片）。
- 未实施任何迁移；未改代码/schema/数据。
