# 计划 474：entry_uid 稳定生成离线验证切片

## 基本信息

- **创建日期**：2026-10-07
- **状态**：已完成
- **负责人**：Little Code Sauce
- **上游计划**：[`PLAN_453`](./PLAN_453_学习与练习深入优化执行计划.md)
- **阶段**：阶段 1 - 词库 canonical schema v2（离线算法验证）
- **设计基础**：PLAN_472 字段规范/映射规则、ADR_473 迁移策略、PLAN_455 映射统计

## 目标

在 15k 样本上离线验证 PLAN_472 建议的 entry_uid 稳定生成算法（`normalized_lemma + wordbook_scope + primary_gloss` 内容哈希），量化：确定性（与 index 无关）、冲突率/映射率、与 PLAN_455 候选 UID 的差异、同词面多义词条的区分度。**纯只读脚本验证，不改运行时、不改词库、不是迁移实施。**

## 详细步骤

1. 新增 `scripts/verify_stable_entry_uid.js`：对输入词库用新算法生成 uid，统计确定性（乱序输入同输出）、唯一性、冲突组、空 primary_gloss 兜底、与候选 UID 的一致/差异。
2. 新增 `scripts/tests/verify_stable_entry_uid.test.js`：小样本覆盖确定性、冲突、空 gloss、乱序稳定、多义区分。
3. 对 15k 词库运行，产出报告到 `build/`。
4. 更新 PLAN_453 阶段 1 与 changelog。

## 风险评估

| 风险 | 影响 | 缓解 |
|---|---|---|
| 新算法冲突率过高 | 中 | 报告量化冲突组并分析原因；冲突多时回退到加 disambiguator（非 index） |
| 误当迁移实施 | 高 | 脚本只读、输出到新文件、不写回词库；文档明确「算法验证非迁移」 |

## 不处理项

- 不改运行时/schema/词库/迁移脚本；不做真实用户库迁移。
- 不做用户进度 old→new word_id 实际重指向（需复制数据库，后续切片）。

## 验收标准

- Node 测试通过；15k 报告量化确定性/冲突率/映射率；明确「算法验证非迁移」边界。

## 执行记录

### 2026-10-07

- 创建本计划并完成离线算法验证。
- 新增 `scripts/verify_stable_entry_uid.js`：`stableEntryUid = sha256(normalized_lemma|scope|primary_gloss)`（24 hex 截断），**index 无关**；`buildReport` 统计确定性（乱序同输出）、唯一性、冲突组（含成员明细）、空 gloss/空 lemma、与 PLAN_455 候选 UID 差异；只读、输出到新文件（拒绝覆盖）。
- 新增 `scripts/tests/verify_stable_entry_uid.test.js` 10 项：确定性/index 无关、多义词条 gloss 区分、同 gloss 同词面按设计冲突、scope 隔离、空 lemma 丢弃、gloss 三级回退、normalize 小写、乱序确定性+冲突报告、完美映射率、空输入。
- 对 15k 词库运行（`build/stable-entry-uid-20261007.json`）：**15,000 词条全部生成、全部唯一（mappingRate = 1.0）、确定性 true、0 冲突组、0 缺失 primary_gloss、0 缺失 lemma**；`divergentFromCandidateUid=15000` 为预期（新算法与含 index 的候选 UID 完全不同）。
- 结论：PLAN_472/ADR_473 建议的 entry_uid 稳定生成算法在 15k 样本上验证通过，可作为后续测试库迁移验证的算法基线。
- 边界确认：纯只读脚本验证，未改运行时/schema/词库/迁移脚本；未做用户进度 old→new word_id 实际重指向（需复制数据库，后续切片）。
