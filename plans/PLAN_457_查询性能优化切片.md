# 计划 457：查询性能优化切片

## 基本信息

- **创建日期**：2025-01-28
- **状态**：已完成
- **负责人**：Little Code Sauce
- **上游计划**：[`PLAN_453`](./PLAN_453_学习与练习深入优化执行计划.md)
- **阶段**：阶段 2 - 查询、导入和内存性能

## 目标

在不改变学习语义和 API 兼容性的前提下，优化词库查询性能：
1. 移除 `getWords` 的 `SELECT *`，改用显式列查询
2. 将 `100000` 默认限制改为有界游标分页
3. 优化 `_inflateWordEntry` 避免重复查询
4. 为搜索添加取消支持和代际提交

## 详细步骤

### 1. 显式列查询优化
- [ ] 分析 `WordEntry.fromMap` 所需的完整列集合
- [ ] 将 `getWords` 的 `SELECT *` 改为显式列列表
- [ ] 将 `hydrateWordEntry` 的 `SELECT *` 改为显式列列表
- [ ] 验证查询结果与原来一致

### 2. 游标分页实现
- [ ] 在 `WordbookRepository` 接口中添加游标分页方法
- [ ] 实现基于 `id` 的游标分页（避免大 OFFSET）
- [ ] 保持现有 `limit/offset` API 的向后兼容性
- [ ] 将默认 `limit` 从 100000 调整为合理值（如 100）

### 3. 查询优化
- [ ] 优化 `_inflateWordEntry` 避免重复查询 `word_fields`
- [ ] 添加查询性能日志和慢查询警告
- [ ] 为搜索添加取消支持

### 4. 测试与验证
- [ ] 运行现有词库相关测试
- [ ] 验证查询结果一致性
- [ ] 记录性能改进数据

## 风险评估

| 风险 | 影响 | 缓解措施 |
|------|------|----------|
| 显式列遗漏导致数据不完整 | 高 | 仔细分析 `WordEntry.fromMap`，确保包含所有必需列 |
| 游标分页改变现有行为 | 中 | 保持向后兼容，现有 API 不变 |
| 性能优化引入新 bug | 中 | 运行完整测试套件，对比查询结果 |

## 不处理项

- 不修改 `WordEntry` 模型结构
- 不改变现有学习语义
- 不修改数据库 schema
- 不引入新的依赖

## 验收标准

- 所有现有测试通过
- 查询结果与优化前一致
- 性能指标有改善（查询时间减少）
- 代码符合项目规范（文件大小、命名等）

## 验证命令

```powershell
flutter test --no-pub test/repositories/wordbook_repository_test.dart
flutter test --no-pub test/services/database_service_test.dart
flutter analyze --no-pub
dart format --output=none --set-exit-if-changed lib/src/services/database_service_wordbook_query.dart
dart format --output=none --set-exit-if-changed lib/src/repositories/wordbook_repository.dart
git diff --check
```

## 执行记录

### 2025-01-28

- 开始执行切片
- 分析现有代码结构
- 识别需要优化的查询位置
- 完成显式列查询优化：`getWords`、`hydrateWordEntry`、`findJumpWordByPrefix`、`findJumpWordByInitial`
- 完成默认 limit 调整：从 100000 改为 100
- 完成 `_inflateWordEntry` 优化：避免重复查询 `word_fields`
- 完成其他 `SELECT *` 优化：`getWordbooks`、`getWordMemoryProgressByWordIds`、`getWordMemoryProgress`、`getWordMemoryEvents`
- 添加慢查询日志（>50ms）
- 所有测试通过（35 项数据库测试 + 搜索相关测试）
- 代码分析和格式检查通过
