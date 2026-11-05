# 计划563：恢复内容准备阶段画像

- 日期：2026-11-06
- 状态：已完成
- 目标：在既有真实50k恢复阶段测试中补齐完整displayMeaning提取、内容索引构建、恢复元数据预热，确认剩余CPU分布；按证据决定后续优化。
- 范围：只读测试/证据；测量走生产模型，不增加生产诊断接口，不移除恢复校验。
- 验证：完整50000词内容摘要保持、索引逐项/去重顺序独立对照、元数据一致、源库SHA、默认条件跳过、分析/格式。
- 边界：独立宿主阶段不可相加或代表页面/跨isolate/内存/p95；无catalog/领域/schema/迁移修改，真机/IME/TTS/真实AI门禁不变。

## 结果

- 完整SQL503259µs、完整解码7610545µs、100条批量hydrate10516953µs、定义校验96950µs、身份匹配292001µs、释义提取12260µs、内容索引331246µs、恢复对象375983µs、元数据预热108677µs。
- 46835个去重释义/索引逐项符合冻结归一规则，首文本顺序保持；全部50000完整词条JSON一致，摘要`5e2103c88123702583fcb6eb78012ac493506d0fa341b716b90b8810df7dbffa`仍与554基线一致，源库SHA不变。
- 只读`REAL_50K_DATABASE`/`RECOVERY_PROFILE_REPORT`，`flutter test --no-pub test/practice_recovery_profile_real50k_test.dart`：真实1项通过30秒/exit0，无变量默认1项跳过/exit0。
- `flutter analyze --no-pub test/practice_recovery_profile_real50k_test.dart`：No issues found/exit0；`dart format --output=none --set-exit-if-changed test/practice_recovery_profile_real50k_test.dart`：1文件不变。git diff --check通过。
- 仅测试，未重复生产全量与Release；最新结果仍为562。i18n新增/退休0，无catalog/AppI18n/文案改动，审计未重跑；PROJECT_DOMAIN产品范围与1.0.2+3版本保持。

## 决策与下一步

内容索引仅约0.33秒，不作为下一优先优化项。完整加载约10.52秒仍占主要CPU；宿主阶段不能直接解释实际16.3秒恢复，也不能简单相加求差。下一步复用既有`LearningPerformanceTrace`与`learning_trace_driver.dart`在显式Profile开关下核对实际writer打开、读取和页面保存确认时间线，再选择有依据的改动。保持完整内容/身份/回执校验，整体性能和真机/IME/TTS/真实AI门禁及旧迁移暂缓不变。

证据：[阶段数据](../docs/learning/performance_563/stages.json)、[验证记录](../docs/learning/performance_563/regression.json)。
