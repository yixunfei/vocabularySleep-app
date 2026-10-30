# 学习与练习深入优化整体验收证据记录（PLAN_453）

## 文档信息

- **日期**：2026-10-07
- **配套计划**：[`PLAN_453`](../../plans/PLAN_453_学习与练习深入优化执行计划.md)
- **性质**：整体验收证据固化（阶段 6 收尾）。本记录汇总各阶段的可复现验证证据，不构成真机性能结论。

## 一、整体验证命令结果（2026-10-07 复核）

> 2026-10-30 复核说明：下文保留 10-07 的原始交付记录与计数，当前状态以 [PLAN_453](../../plans/PLAN_453_学习与练习深入优化执行计划.md) 顶部摘要为准。阶段 0 的真机模板未填，阶段 3 的快照恢复仅在服务层验证、尚未接实际会话页；阶段 4 原“5/6”标题与两项未完成清单不一致，不能用于计算验收完成率。本机新验证见 [PLAN_479](../../plans/PLAN_479_重装后复核与练习生命周期收尾.md)。

| 验证项 | 命令 | 结果 |
|---|---|---|
| Flutter 全量测试 | `flutter test --no-pub` | **1048 项全部通过** |
| Node 脚本测试 | `node --test scripts/tests/*.test.js` | **24 项全部通过** |
| i18n placeholder 审计 | `node scripts/audit_i18n_placeholders.js` | missing=0、mismatch=0、missingParams=0 |
| 完整代码分析 | `flutter analyze --no-pub` | **0 error**；4 warning（未跟踪临时工具 `tool/list_s3_wordbooks.dart`，不属本计划范围）；131 info（既有风格 lint） |
| 格式与 diff | `dart format`、`git diff --check` | 通过 |

## 二、六阶段交付与证据索引

### 阶段 0：基线与数据画像（5/6）

- 15k 词库静态画像：[`LEARNING_PRACTICE_BASELINE_20260927`](./LEARNING_PRACTICE_BASELINE_20260927.md)（PLAN_454）
- 回归固定：63 项判题/SM-2/播放/迁移/搜索测试（PLAN_454）
- 桌面 Stopwatch 基线：9 操作 × 25 次（PLAN_476，`build/profile-learning-operations-20261007.json`，标注非真机）
- 真机采样 SOP：[`LEARNING_PRACTICE_DEVICE_PROFILING_SOP`](./LEARNING_PRACTICE_DEVICE_PROFILING_SOP.md)（PLAN_477）
- **未处理**：50k 采集（无 50k 真实样本，环境/资源依赖）。

### 阶段 1：canonical schema v2（4/6，设计+验证完整）

- 离线映射统计：[`LEARNING_PRACTICE_CANONICAL_MAPPING_20260927`](./LEARNING_PRACTICE_CANONICAL_MAPPING_20260927.md)（PLAN_455，估算减 73.64%）
- 字段规范：[`LEARNING_PRACTICE_CANONICAL_V2_FIELD_SPEC`](./LEARNING_PRACTICE_CANONICAL_V2_FIELD_SPEC.md)（PLAN_472）
- 映射规则：[`LEARNING_PRACTICE_CANONICAL_V2_MAPPING_RULES`](./LEARNING_PRACTICE_CANONICAL_V2_MAPPING_RULES.md)（PLAN_472）
- 迁移 ADR：[`ADR_473`](../../decisions/ADR_473_wordbook_canonical_schema_v2_migration.md)（PLAN_473，双库影子迁移，状态：提议中）
- entry_uid 算法验证：PLAN_474（15k mappingRate=1.0、确定性 true、0 冲突）
- v2 schema 最小闭环验证：PLAN_475（临时内存库三表 15,000 行、rowParity/detailParity=true、抽样全有效）
- **未处理**：schema 实施、完整真实结构库迁移验证（需 ADR 转「已接受」+ 复制数据库）。

### 阶段 2：查询、导入和内存性能（8/8 完成）

- 显式列查询 + 默认 limit 100 + `_inflateWordEntry` 去重 + 慢查询日志（PLAN_457）
- FTS5/前缀索引迁移成本评估：[`LEARNING_PRACTICE_SEARCH_INDEX_EVALUATION`](./LEARNING_PRACTICE_SEARCH_INDEX_EVALUATION.md)（PLAN_465，实测 FTS5 可用）
- hydrate 缓存 LinkedHashMap LRU O(1)（2026-10-07）
- 导入流式化现状评估（PLAN_466，当前架构已满足字面要求）
- 搜索取消/代际提交复核（既有机制满足）
- 练习事件队列 O(1)（`Queue.removeFirst()`）

### 阶段 3：学习闭环与会话引擎（7/7 + 验收达成）

- 接口抽离：`LearningScheduler`/`PracticeSessionEngine`/`QuestionGenerator`（PLAN_459）
- 质量四档 + 旧记录解释：`AnswerQuality`（PLAN_460）
- 错因规则建议：`LocalWeakReasonAdvisor`（PLAN_460）
- 目标模型 + 进度聚合：`LearningGoal`/`LearningProgressService`（PLAN_461）
- 只读派生层接入：`learningProgressReport`/`learningDailySchedule`（PLAN_467）
- 目标 settings 持久化：`learning_goal_v1` KV 通道（PLAN_468，零 schema 迁移）
- 3 步目标向导 UI：`PracticeLearningGoalCard`/`LearningGoalSetupSheet`（PLAN_469，23 个新 i18n key）

### 阶段 4：移动端 UX（5/6）

- 练习首屏重排：快速启动卡前移（PLAN_462）
- 详情/统计/导入高级选项/算法设置拆子页或抽屉（复核已满足）
- 切题/输入/TTS/错误反馈状态明确（复核已满足）
- selector/局部 ValueListenableBuilder 重建范围控制（复核已满足）
- **未处理**：文字/触摸/键盘/手势/横竖屏检查、低端 Android 真机回归（需真机/窄屏）。

### 阶段 5：全局 AI 辅助接口（6/6 完成）

- 接口层：`AiAssistantGateway`/`AiCapability`/取消/错误模型/`NoopAiProvider`/本地模板（PLAN_458）
- 真实 provider：`OpenAiCompatibleProvider`（PLAN_470，默认关闭、最小上下文、错误分类）
- DI 接线：`AppDependencies.aiAssistantGateway`（PLAN_471，默认 enabled=false，key 走 secure storage slot）
- **未处理**：设置页授权 UI（需用户决策，涉及隐私凭据）。

### 阶段 6：整体验收与文档闭环（6/6 完成）

- 测试全绿、analyze、i18n 专项、模块文档（PLAN_463/464）、必要 ADR（ADR_473）、真机限制与未处理项记录（本记录）。

## 三、剩余项与外部依赖（明确分类）

1. **50k 真实词库样本**（阶段 0）：本地/远程最大 15k，需另行获取。
2. **真机/窄屏环境**（阶段 0 真机型号、阶段 4 真机检查/回归、性能真机验收）：SOP 已备（PLAN_477），桌面基线已备（PLAN_476），待真机执行。
3. **真实迁移实施**（阶段 1 schema 实施 + 完整真实库验证）：设计/算法/机制验证完整（PLAN_472-475），需 ADR_473 转「已接受」+ 复制真实结构数据库。
4. **AI 设置页授权 UI**（阶段 5）：需用户授权决策（隐私凭据），provider/DI 已就绪（PLAN_470/471）。

## 四、结论边界

- 本记录的所有「性能」数据均为**桌面基线**（PLAN_476），不构成真机性能结论（开发指南第五章）。
- 所有「设计/验证」均为离线/临时库证据（PLAN_472-475），不构成已实施的迁移。
- 学习闭环已面向用户可用（PLAN_467-469）；AI 已具备可接线的真实 provider 与 DI（PLAN_470/471），默认关闭。
