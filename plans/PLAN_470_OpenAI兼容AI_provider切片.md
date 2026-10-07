# 计划 470：OpenAI 兼容 AI provider 切片

## 基本信息

- **创建日期**：2026-10-07
- **状态**：已完成
- **负责人**：Little Code Sauce
- **上游计划**：[`PLAN_453`](./PLAN_453_学习与练习深入优化执行计划.md)
- **阶段**：阶段 5 - 全局 AI 辅助接口预留（真实 provider 落地）
- **开发基线**：[`LEARNING_PRACTICE_DEVELOPMENT_GUIDE`](../docs/learning/LEARNING_PRACTICE_DEVELOPMENT_GUIDE.md) 第六章

## 目标

实现 `OpenAiCompatibleProvider`（OpenAI 兼容 chat completion），复用 PLAN_458 接口与现有 TTS OpenAI 兼容范式，**默认不启用、无 key 不可用、key 经 secure storage 惰性读取不缓存明文**。不接 UI/DI 容器（接线留后续切片）。

## 安全与降级边界（开发指南第六章）

- 默认关闭：provider `isAvailable` 依赖注入的 `enabledReader`（默认 false）+ 非空 api key；未授权/无 key 时 `AiAssistantService` 降级到 `LocalTemplateAiProvider`。
- key 经 `SecureKeyValueStore.read(slotKey)` 惰性读取，不缓存明文、不写日志、不入备份。
- 最小上下文：仅发送 `AiAssistantRequest.prompt`（已由调用方按最小必要裁剪）+ 单条 system 角色约束；不上传词库/历史/标识。
- 超时、取消、离线降级：复用 `AiAssistantService` 20s 超时与取消 token；provider 内部区分离线（SocketException）→ `AiAssistantErrorKind.offline`、HTTP 非 2xx → `providerFailure`、解析失败 → `invalidResponse`、缺失 key → `missingCredentials`。
- 不在 build 中预取；http.Client 由调用方注入以便测试与连接管理。

## 详细步骤

1. 新增 `lib/src/services/ai/openai_compatible_provider.dart`（< 200 行）：实现 `AiAssistantProvider`，构造注入 `endpoint`/`model`/`apiKeyReader`/`enabledReader`/`httpClient`/`timeout`。
2. 新增 `test/openai_compatible_provider_test.dart`：fake http.Client 覆盖——无 key 不可用、enabled=false 快速失败、成功解析 chat completion、HTTP 错误、离线、解析失败、取消、不发送词库字段。
3. 抽查既有 AI 接口测试（`test/ai_assistant_service_test.dart`）不受影响。
4. 不接 DI/UI；文档标注接线方式。

## 风险评估

| 风险 | 影响 | 缓解 |
|---|---|---|
| 误发网络请求/泄露词库 | 高 | 请求体仅 prompt + system 约束；测试断言 body 不含词库字段；默认关闭 |
| key 明文泄漏 | 高 | 惰性读取不缓存；测试断言不写日志/不入响应 |
| 离线/失败阻断学习 | 中 | 全部分类为 `AiAssistantException`；`AiAssistantService` 降级链兜底（PLAN_458 已测试） |

## 不处理项

- 不接 DI 容器/AppState/UI/设置页（后续切片）。
- 不实现流式响应、function calling、缓存持久化。
- 不改 `AiAssistantService`/`LocalTemplateAiProvider`/i18n。

## 验收标准

- 新测试通过；既有 AI 接口测试不受影响。
- `flutter analyze` 新文件 0 error；`dart format`、`git diff --check` 通过。
- 测试断言：默认关闭、无 key 不可用、请求体不含词库/历史字段、key 不缓存明文。

## 执行记录

### 2026-10-07

- 创建本计划并完成 OpenAI 兼容 provider 实现。
- 新增 `lib/src/services/ai/openai_compatible_provider.dart`（184 行）：实现 `AiAssistantProvider`，构造注入 `endpoint`/`model`/`apiKeyReader`/`enabledReader`/`httpClient`/`timeout`/`systemInstruction`。`isAvailable` 同时要求 enabled 且 key 非空；key 惰性读取不缓存明文；请求体仅 model/messages/prompt + 单条 system 约束；错误分类 offline（SocketException）/timeout/providerFailure（HTTP 非 2xx）/invalidResponse（解析失败）/missingCredentials/unavailable；`refreshAvailability()` 供设置变更/启动时调用，不在 build 中自动调用。
- 新增 `test/openai_compatible_provider_test.dart` 11 项测试：disabled 有 key 不可用、无 key enabled 不可用、双条件可用、key reader 失败降级、最小请求体断言（无词库/历史/用户字段）、Bearer 头、HTTP 错误→providerFailure、SocketException→offline、非法 JSON/空 choices→invalidResponse、取消不发 HTTP。
- 验证：11 项新测试通过；11 项既有 AI 接口测试不受影响；`flutter analyze` 0 error（3 条 initializing-formals info 已注释说明，与项目既有风格一致）；`dart format`、`git diff --check` 通过。
- 未接 DI/AppState/UI/设置页；未实现流式/function calling/缓存持久化；未改 `AiAssistantService`/i18n。
