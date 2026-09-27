# 学习与练习阶段 1 canonical 映射统计

## 采集信息

- **采集日期**：2026-09-27
- **分支**：`codex/plan-453-execution`
- **样本**：`assets/en_zh_15000_wordbook.json`
- **工具**：`scripts/profile_wordbook_canonical_mapping.js`
- **候选格式**：`wordbook.v2-draft`
- **性质**：离线映射估算，不是迁移结果

## 体积与映射结果

| 指标 | 结果 |
| --- | ---: |
| source JSON | 32,480,966 bytes |
| candidate entry JSON | 8,562,643 bytes |
| 估算减少 | 23,918,323 bytes |
| 估算减少比例 | 73.64% |
| 条目数 | 15,000 -> 15,000 |
| 缺少词面 | 0 |
| 缺少 normalized word | 0 |
| 缺少释义 | 0 |
| 候选 UID 冲突组 | 0 |

候选结构保留 `entry_uid`、`lemma`、`glosses`、`parts_of_speech` 和 `extra`。`meanings_zh` 与词性内部的重复释义投影为去重后的 `glosses`；空数组不写入候选 `extra`。`forms`、`examples`、`synonyms`、`antonyms`、`related`、`derived`、`phrases` 和 `similar_words` 的非空条目分别为 4,317、1,959、1,266、333、937、1,347、938、1,774。

## 风险与限制

- 候选 UID 由 `normalized_word + word + index` 哈希生成，只能用于统计和冲突检查，不能当作用户进度映射键。
- 候选字节数不包含 book metadata、SQLite 列、索引、`word_fields` 子表和用户记录，因此不能直接当作数据库节省量。
- 本轮未删除、合并或写回任何词条；未修改 Dart 模型、数据库 schema、学习语义和 i18n catalog。
- 真正迁移前必须复制数据库、定义稳定 UID 映射、生成逐条保留/合并/丢弃报告，并提供事务回滚和失败恢复。

## 后续动作

1. 在复制的 `wordbook.v1` 样本上验证稳定 `entry_uid` 生成和用户进度映射率。
2. 把 source/candidate 统计扩展到 book metadata、SQLite 列和动态字段子表。
3. 设计可回滚的 schema 版本与迁移状态，不在启动阶段执行无界 `VACUUM`。
