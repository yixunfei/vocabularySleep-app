# 计划 458：全局 AI 辅助接口预留切片

## 基本信息

- **创建日期**：2026-10-07
- **状态**：已完成
- **负责人**：Little Code Sauce
- **上游计划**：[`PLAN_453`](./PLAN_453_学习与练习深入优化执行计划.md)
- **阶段**：阶段 5 - 全局 AI 辅助接口预留
- **开发基线**：[`LEARNING_PRACTICE_DEVELOPMENT_GUIDE`](../docs/learning/LEARNING_PRACTICE_DEVELOPMENT_GUIDE.md) 第六章

## 目标

在不接入任何真实 LLM provider、不发送任何网络请求的前提下，定义全局 AI 辅助的接口边界：

1. 新增 `AiAssistantGateway` 接口、`AiCapability` 能力枚举、请求/响应模型、取消与错误模型。
2. 提供 `NoopAiProvider`（默认，返回不可用）与本地模板 provider（离线降级）。
3. 预留上下文入口协议（当前词、练习反馈、报告、设置页）与隐私级别、缓存键模型。
4. 预留 secure storage key slot 读取路径，但没有用户授权与真实 provider 前不发起网络请求。
5. 接口可被 fake provider 测试；关闭 AI、无 key、离线、请求失败和取消时学习/练习全部可用。

## 详细步骤

1. 新增 `lib/src/services/ai/ai_assistant_models.dart`：能力枚举、请求/响应、错误、隐私级别、缓存键模型（纯数据，< 150 行）。
2. 新增 `lib/src/services/ai/ai_assistant_gateway.dart`：`AiAssistantGateway` 抽象 + `AiAssistantProvider` 抽象 + 取消 token（< 200 行）。
3. 新增 `lib/src/services/ai/noop_ai_provider.dart` 与 `lib/src/services/ai/local_template_ai_provider.dart`（各 < 100 行）。
4. 新增 `lib/src/services/ai/ai_assistant_service.dart`：gateway 默认实现，组合 provider、超时、取消、离线降级（< 200 行）。
5. 新增单元测试 `test/ai_assistant_service_test.dart`：覆盖 noop 默认、本地模板、取消、超时降级、失败不阻断。
6. 不修改 `AppState`、页面、数据库、i18n catalog；不接 DI 容器（后续切片再接线）。

## 风险评估

| 风险 | 影响 | 缓解 |
|---|---|---|
| 接口设计过早绑定具体 provider | 中 | 只定义 OpenAI 兼容范式无关的通用模型；provider 细节留到实现切片 |
| 误发网络请求 | 高 | 本切片不引入 dio/http；Noop 与本地模板 provider 均无网络依赖；测试断言无网络调用 |
| 上下文模型泄露整本词库 | 中 | 上下文模型只允许当前词/当前题/用户主动选择的摘要，不设词库批量字段 |

## 不处理项

- 不实现真实 OpenAI 兼容 HTTP provider（后续切片）。
- 不修改 `AppState`、页面、路由、数据库 schema、i18n catalog。
- 不在 build 中预取；不提供全局单例接线（DI 接线留给后续切片）。
- 不上传任何用户数据；secure storage 只定义读取协议，不写新 key。

## 验收标准

- `flutter test --no-pub test/ai_assistant_service_test.dart` 全部通过。
- `flutter analyze --no-pub lib/src/services/ai/` 无 error。
- 既有测试不受影响（抽查 `test/app_state_practice_test.dart`）。
- `dart format`、`git diff --check` 通过。
- 代码中无网络库导入（`rg "package:dio|package:http" lib/src/services/ai/` 无匹配）。

## 验证命令

```powershell
flutter test --no-pub test/ai_assistant_service_test.dart
flutter test --no-pub test/app_state_practice_test.dart
flutter analyze --no-pub lib/src/services/ai/
dart format lib/src/services/ai/ test/ai_assistant_service_test.dart
git diff --check
rg "package:dio|package:http" lib/src/services/ai/
```

## 执行记录

### 2026-10-07

- 创建本计划并完成全部接口层实现。
- 新增 `lib/src/services/ai/`：`ai_assistant_models.dart`（能力枚举/请求响应/错误/隐私级别/缓存键）、`ai_assistant_gateway.dart`（gateway 与 provider 抽象、`AiCancellationToken`）、`noop_ai_provider.dart`、`local_template_ai_provider.dart`、`ai_assistant_service.dart`（降级链 + 超时 + 取消 + 运行期开关）。
- 新增 `test/ai_assistant_service_test.dart` 11 项测试：noop 默认不可用、本地模板确定性输出、主 provider 优先、不可用时降级、失败时降级、关闭 AI 快速失败不触碰 provider、取消不降级重试、超时错误、失败可捕获不阻断、缓存键稳定。
- 验证：11 项新测试通过；`test/app_state_practice_test.dart` 12 项既有测试不受影响；`rg "package:dio|package:http|dart:io" lib/src/services/ai/` 无匹配；分析与格式检查通过（仅保留 4 条有注释说明的 initializing-formals info）。
- 未修改 `AppState`、页面、数据库、i18n catalog；未接入 DI 容器；未引入任何网络依赖或真实 provider。
