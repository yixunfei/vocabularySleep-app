# 计划 471：AI provider DI 接线切片

## 基本信息

- **创建日期**：2026-10-07
- **状态**：已完成
- **负责人**：Little Code Sauce
- **上游计划**：[`PLAN_453`](./PLAN_453_学习与练习深入优化执行计划.md)
- **阶段**：阶段 5 - 全局 AI 辅助接口预留（DI 接线）

## 目标

把 `AiAssistantService`（OpenAI primary + 本地模板 fallback）注册到 `AppDependencies` DI 容器，key reader 委托 `SecureKeyValueStore`，enabled reader 读 settings KV（默认 false）。**默认关闭、无 UI、不接设置页**——用户不开启即等于无 AI。

## 安全边界

- enabled reader 读新 settings key `ai_assistant_enabled_v1`（KV 通道，零 schema 迁移，默认 false）。
- key reader 委托 `SecureKeyValueStore.read('ai_assistant.api_key.v1')`（新 slot，惰性读取，不写明文）。
- provider 默认 `enabled=false` + 无 key 不可用；`AiAssistantService` 在无 key/未授权时降级到 `LocalTemplateAiProvider`（PLAN_458 已测试）。
- 不接设置页/AppState/UI；不在启动时自动 `refreshAvailability()`（避免启动期网络/secure storage 探测）。

## 详细步骤

1. `SettingsService` 新增 `aiAssistantEnabledKey` + `loadAiAssistantEnabled()`/`saveAiAssistantEnabled(bool)`（KV 通道）。
2. `AppDependencies` 构造 `OpenAiCompatibleProvider`（endpoint/model 用常量占位 + settings 读取，enabled/key reader 委托 settings/secure store）+ `LocalTemplateAiProvider` fallback，组装 `AiAssistantService` 并暴露为依赖。
3. 新增 `test/ai_assistant_di_wiring_test.dart`：验证 DI 容器包含 AI gateway、默认 enabled=false、无 key 时 complete 降级到本地模板且不报错。
4. 抽查既有 AI/依赖测试不受影响。

## 风险评估

| 风险 | 影响 | 缓解 |
|---|---|---|
| 启动期 secure storage/网络探测 | 中 | 不在启动时调用 `refreshAvailability()`；可用性在首次 complete 时惰性判断 |
| endpoint/model 硬编码 | 低 | 用常量占位 + settings 读取预留；设置页切片再暴露编辑 |

## 不处理项

- 不接设置页 UI/新 i18n key/用户授权流程（后续切片，需用户决策）。
- 不在 AppState 暴露 AI 调用方法（UI 入口切片再做）。
- 不改 provider/service/i18n/schema。

## 验收标准

- 新测试通过；既有测试不受影响。
- `flutter analyze` 0 error；`dart format`、`git diff --check` 通过。
- 默认 enabled=false、无 key 时 complete 降级不报错。

## 执行记录

### 2026-10-07

- 创建本计划并完成 DI 接线。
- `SettingsService` 新增 `aiAssistantEnabledKey='ai_assistant_enabled_v1'` + `loadAiAssistantEnabled()`/`saveAiAssistantEnabled(bool)`（KV 通道零 schema 迁移，默认 false，只存布尔开关不存凭据）。
- `AppDependencies` 组装 `OpenAiCompatibleProvider`（enabled reader 委托 `settings.loadAiAssistantEnabled()`，key reader 委托 `FlutterSecureKeyValueStore.read('ai_assistant.api_key.v1')`，endpoint/model 常量占位）+ `LocalTemplateAiProvider` fallback → `AiAssistantService`，暴露为 `aiAssistantGateway` 依赖。注释标注「不在启动时调用 refreshAvailability()，可用性首次 complete 时惰性判断，用户不开启即等于无 AI」。
- 新增 `test/ai_assistant_di_wiring_test.dart` 4 项测试：默认 enabled=false 降级本地模板、无 key 降级、双条件可用、activeProviderId 反映 fallback。说明：`AppDependencies.create()` 涉及真实数据库/平台服务不适合单元测试直接调用，接线行为用同构组装验证。
- 验证：4 项新测试通过；22 项既有 AI 测试（service + provider）不受影响；`flutter analyze` 0 error；`dart format`、`git diff --check` 通过。
- 未接设置页/AppState UI/新 i18n key；未改 provider/service/schema。
