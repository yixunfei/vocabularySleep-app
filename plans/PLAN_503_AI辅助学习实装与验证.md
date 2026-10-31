# 计划 503：AI 辅助学习实装与验证

## 基本信息
- **创建日期**：2026-11-01
- **状态**：已完成
- **负责人**：Codex
- **上级计划**：[PLAN_453](PLAN_453_学习与练习深入优化执行计划.md) 阶段 5

## 目标与步骤
1. 补齐默认关闭的授权/endpoint/model/安全密钥设置，提供全局主动问答入口。
2. 单词详情、答题反馈、结果与报告接上下文入口；用户预览、主动生成才发送最小内容。
3. 修复 provider 可用性接线，补本地化离线建议、取消/超时/失败降级、有界内存缓存/过期/限流/清空。
4. 验证安全存储失败、关闭/无 key/离线/取消、HTTP 请求/响应协议（注入 client 验证）、窄屏与七语言；运行全量测试和 Windows 构建。
5. 更新 changelog、当前进度、模块/开发文档并独立提交。

## 风险与边界
- 不改本地判题、SM-2、调度、答题持久事务及数据迁移；不上传词本或逐条学习历史。
- 密钥只入 SecureKeyValueStore，不进 settings/日志/备份；运行时关停取消待处理结果。
- 用户主动开启授权并配置凭据；本轮不使用真实付费密钥，不宣称真实云服务/Android 真机验收。
- 新文案统一七语言 catalog/registry 追加；无独立七语言 JSON 运行时产物（现行 CSV 是主数据源），不新建重复入口。
- 保留现有未跟踪词库/脚本；不清理历史 i18n 债务。

## 验证记录
- 全量：`flutter test --no-pub`，1371项通过、2项opt-in跳过，退出码0。随后补「错误草稿不能阻止撤销授权」回归并修复保存校验边界，最终专项54项通过；不把早期全量数写成新增该回归后的全量数。
- 最终专项：`flutter test --no-pub test/ai_study_controller_test.dart test/ai_study_ui_test.dart test/ai_assistant_service_test.dart test/ai_assistant_di_wiring_test.dart test/openai_compatible_provider_test.dart`：54项通过、退出码0。其中本轮新增28项（13 controller + 14 widget + 1 provider），26项既有AI回归。
- 覆盖：首个在线请求到达注入HTTP client、Bearer/model/messages/token上限、默认关闭/本地隐私零网络、密钥隔离/重启读取/失败关闭、无key/HTTP错误/坏响应降级、Unicode裁剪、结构化缓存键/语言隔离/TTL/LRU上限/清空、限流/并发、取消/撤销后迟到响应丢弃；七语言375×667与2倍字体；真实SQLite答案在查看AI时为0回执，返回确认后为1，结果只传汇总；非问答模式不发送隐藏草稿。
- 分析：触达运行时/测试共15个路径，`flutter analyze --no-pub ...`：0 error/warning，7条既有prefer_initializing_formals info（AiAssistantService/OpenAiCompatibleProvider公开命名构造参数保持不变）。27文件格式检查0 changed；`git diff --check`通过。
- i18n：新增40/退休0。`audit_i18n_placeholders`：16447 keys，missing/mismatch/missingParams均0；`maintain_i18n_catalog --limit 20`：fatal0、3519潜在未引用、417旧source、14 ready退休/blocked0，均为历史债务；新key均有引用。旧helper与catalog Dart插值扫描0匹配。registry只追加40项，七语言JSON结构的texts与CSV同步；不创建重复的运行时locale文件。
- Windows Release：首轮145.1秒及复验126.0秒通过；最终增量106.6秒通过（退出码0），产物目录`build/windows/x64/runner/Release/`。
- UI预览：通过测试加载真实字体并渲染，已查看`build/ai-study-503/study-preview.png`，无布局遮挡；其余七语言/大字体由widget回归检查。验证日志保留于`build/ai-study-503/`，不进Git。
- 过程限制：一次Flutter启动报Could not determine engine revision，复核SDK version/engine.version/engine.stamp一致后重试专项54项通过；失败启动不算测试成功。早期UI用例因懒列表未布局及fake异步I/O等待失败，修正测试滚动/实际异步执行后通过，不降低断言。
- 本轮不处理：真实付费provider连通性/模型可用性、Android真机/读屏/触控/设备性能、50k画像、迁移兼容和历史i18n清理；第三方服务需支持Chat Completions/max_completion_tokens，本轮不添加多协议兼容层。

## 实施组织
- 新增控制器、纯请求构造器、Riverpod注入点、设置页、学习面板和可复用入口；不扩张AppState或练习提交逻辑。既有大页面仅插入入口。声明式UI build保持连续编排（约100–130行），子面板按上下文/响应/配置字段拆分，不机械增加part文件。
- 运行时在线开关为显式授权；应用启动和Widget build均不预取。API key只存在安全存储和临时输入控件，保存成功清空输入；本地建议返回key+params供UI统一渲染。
- 技术接口核对使用OpenAI Docs：[Chat Completions](https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/create)。
