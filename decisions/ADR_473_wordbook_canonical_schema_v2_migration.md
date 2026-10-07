# ADR-473: 词库 canonical schema v2 迁移策略

## 状态

提议中（设计已定，未实施；实施前需先补测试库验证切片）

## 背景

当前词库运行时存在三类冗余（PLAN_453 阶段 1、开发指南第一章）：

1. `WordEntry` 同时承载旧字段、动态字段、恢复内容与序列化兼容逻辑，数据职责过重。
2. 词库内容在原始 JSON（`source_payload_json`）、兼容列、`word_fields` 子表、`extension_json`、`entry_json` 之间重复保存。
3. PLAN_455 对 15k 词库的离线统计：候选 canonical 结构估算减少 73.64% 体积（32,480,966 → 8,562,643 bytes，不含 metadata/SQLite 列/索引/子表/用户记录），主要来源是大量空数组与词性重复释义。

PLAN_472 已定义 canonical v2 最小字段集合（[`LEARNING_PRACTICE_CANONICAL_V2_FIELD_SPEC`](../docs/learning/LEARNING_PRACTICE_CANONICAL_V2_FIELD_SPEC.md)）与 v1→v2 映射规则（[`LEARNING_PRACTICE_CANONICAL_V2_MAPPING_RULES`](../docs/learning/LEARNING_PRACTICE_CANONICAL_V2_MAPPING_RULES.md)）。本 ADR 决定**如何安全迁移**。

现有约束：

- schema 为 **new-only baseline**（`_currentSchemaVersion = 10`，`_applySchemaMigrations` 拒绝旧版本库，只做版本校验 + 列存在性断言，不做增量 ALTER）。任何加表/改表都与该策略冲突。
- 必须保留用户学习记录、收藏、任务词、错题、自定义词条与词本关系（开发指南第二章）。
- 迁移必须有版本号、备份/失败恢复、迁移报告和回滚边界；禁止启动时无条件 `VACUUM`。

## 决策

采用 **「双库影子迁移 + 显式切换」** 策略，而非就地 ALTER：

1. **不改动现有 `words`/词库相关表的运行时 schema**。v2 以**独立影子库**（或同库独立 v2 表前缀 `v2_words`/`v2_word_details`/`v2_word_relations`）承载 canonical 结构，避免与 new-only baseline 的就地 ALTER 冲突。
2. **schema 版本升级**：`_currentSchemaVersion` 提升一个主版本，新增 v2 表的 `CREATE TABLE IF NOT EXISTS` 与列存在性断言；v1 表结构保持不变（向后兼容，旧逻辑继续可读）。
3. **备份先行**：迁移入口第一步强制调用既有 `database backup` 能力生成带时间戳的备份文件（复用 `_backupFilePattern`），备份失败则中止迁移。
4. **分批事务迁移**：按词本分批（每词本一个事务），事务内完成 `v1 读取 → 映射 → v2 写入 → 进度 old→new word_id 映射记录`；单批失败回滚该批并记录，不污染已完成的其他批。**禁止启动时无界 VACUUM**；体积回收作为用户可选的显式后续操作。
5. **迁移状态机**：`settings` KV 记录迁移状态（`pending / in_progress / paused / completed / failed`，含已完成词本列表与进度映射表引用），支持中断后续跑（resume），不重复已完成的批。
6. **进度映射**：迁移产出 `old_word_id → new_word_id` 映射表（持久化于影子库或独立映射表），用户进度/收藏/任务词/错题/练习事件按映射表重指向；**映射率必须可测量**（输出 `total/mapped/unmapped`），unmapped 项标记 `needs_manual_review` 且**不得静默丢弃**。
7. **显式切换**：v2 写入与校验完成后，经「v1/v2 行数一致 + 抽样内容一致 + 进度映射率达标」三重校验，才将读路径切换到 v2；切换本身可回退（保留 v1 直到用户确认稳定后的显式清理）。
8. **entry_uid 稳定生成**：按 PLAN_472 建议（`normalized_lemma + wordbook_scope + primary_gloss` 内容哈希），不使用 PLAN_455 含 index 的候选 UID。

## 备选方案

1. **就地 ALTER 现有 `words` 表为 v2 结构**。
   - 优点：单库单表，无切换复杂度。
   - 缺点：与 new-only baseline 的就地 ALTER 冲突；失败即破坏原库，回滚成本高；无法保留 v1 作为回退。否决。
2. **新建独立 v2 数据库文件，迁完整体替换**。
   - 优点：原库零风险。
   - 缺点：用户进度/设置/其他域表需跨库迁移，复杂度更高；跨库一致性难保证。本决策的影子库/影子表方案在其间取平衡。
3. **只在导入层读 v2，运行时不迁移存量**。
   - 优点：无存量迁移风险。
   - 缺点：运行时冗余长期存在，达不到阶段 1「去掉运行时冗余」的目标。否决。

## 迁移状态机

```
pending → in_progress ⇄ paused
   in_progress → completed（全部词本 + 校验通过）
   in_progress → failed（任一批失败且无法续跑）
   failed → in_progress（修复后续跑）
```

- 每个词本迁移是幂等的：已完成词本在续跑时跳过。
- 状态与进度映射表引用持久化于 `settings` KV（`wordbook_v2_migration_state_v1`），崩溃后可恢复。

## 回滚策略

- **批级回滚**：单批事务失败仅回滚该批，v1 数据不受影响。
- **整体回退**：读路径未切换前，v2 影子数据可整体删除，v1 完全可用。
- **切换后回退**：切换读路径后若发现问题，可切回 v1（v1 在显式清理前保留）；显式清理（删除 v1/VACUUM）是独立的、需用户确认的后续操作，不属于本迁移。

## 后果

- 正面：v1 全程可读，失败不破坏原库；迁移可中断续跑；进度映射率与冲突报告可测量；回滚边界清晰。
- 正面：绕开 new-only baseline 的就地 ALTER 限制，向后兼容旧读路径。
- 负面：影子数据使迁移期数据库体积暂时增加（v1+v2 并存），直到显式清理。
- 负面：实现量较大（影子表、映射表、状态机、分批事务、三重校验、冲突报告）；必须先有测试库验证切片。
- 负面：检索投影（FTS5/前缀索引）若在 v2 落地，需与 PLAN_465 评估协调，属于后续独立决策。

## 验收门槛（实施切片必须满足）

1. 复制数据库 + 测试样本上完整跑通迁移，产出逐条保留/合并/丢弃/无法映射报告。
2. v1/v2 行数一致率 100%（除明确丢弃的空词条），抽样内容一致率达标。
3. 学习记录进度映射率可测量且 unmapped 项全部标记，无静默丢弃。
4. 批级失败可回滚、崩溃可续跑；启动不执行无界 VACUUM。
5. 旧练习行为 golden test 全绿；i18n、播放、判题、SM-2 语义不变。

## 本 ADR 未决定的事

- v2 是否同时落地 FTS5/前缀索引（PLAN_465 评估为独立决策，需 50k/真机 p95 数据）。
- 测试库验证的具体样本与执行（后续切片）。
- 真实用户库迁移的发布节奏（需 ADR 状态从「提议中」转「已接受」并完成测试库验证）。
