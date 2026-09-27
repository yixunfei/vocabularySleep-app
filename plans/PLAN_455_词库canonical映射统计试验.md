# 计划 455：词库 canonical 映射统计试验

## 基本信息

- **创建日期**：2026-09-27
- **状态**：已完成（离线映射统计；真实迁移未开始）
- **负责人**：Codex
- **上游计划**：[`PLAN_453`](./PLAN_453_学习与练习深入优化执行计划.md)
- **前置切片**：[`PLAN_454`](./PLAN_454_学习练习阶段0基线与数据画像.md)

## 目标

在不修改词库、数据库和运行时模型的前提下，对现有 legacy flat JSON 生成 canonical `wordbook.v2-draft` 的映射统计，量化字段保留、空数组去除、释义去重、候选 UID 风险和估算体积变化。

## 详细步骤

1. 将词面、标准化词面、释义、词性、发音、例句和非空扩展字段投影到候选结构。
2. 生成 source/candidate 字节数、字段丢弃计数、缺失必需字段、候选 UID 冲突和数组状态报告。
3. 增加小样本测试，覆盖释义去重、空数组、缺失字段、错误输入和参数边界。
4. 运行 15k 词库报告，更新 PLAN_453、开发指导、PROJECT_DOMAIN、practice README 和 changelog。

## 不处理边界

- 不写回任何 JSON，不删除或合并词条，不修改 SQLite schema，不迁移用户学习记录。
- 不把候选 UID 当作稳定 `entry_uid`；真实映射需复制数据库、冲突报告和回滚策略。
- 不宣称 candidate 字节数等同数据库体积或移动端内存收益。

## 验收与验证

- `node --check scripts/profile_wordbook_canonical_mapping.js`
- `node --test scripts/tests/profile_wordbook_canonical_mapping.test.js`
- `node scripts/profile_wordbook_canonical_mapping.js assets/en_zh_15000_wordbook.json --output build/wordbook-canonical-profile-20260927.json`
- `git diff --check`

## 执行记录

### 2026-09-27

- 已完成脚本和 3 项小样本测试；15k 报告通过，候选 JSON 8,562,643 bytes，估算减少 73.64%。
- 必需词面/释义缺失为 0，候选 UID 冲突为 0；候选 UID 仍不具备用户进度迁移资格。
- 未修改词库、数据库、Dart 运行时和 i18n；后续先用复制数据库验证稳定 UID 映射与回滚方案。
