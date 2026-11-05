# 计划568：文本清洗有界精确输入复用

- 日期：2026-11-06
- 状态：已完成
- 目标：实验按完整输入字符串缓存纯清洗结果，减少同词条多轮重复处理；不假设清洗幂等、不跳过下一轮不同输入的处理。
- 约束：每isolate独立，最多128条、输入/输出合计65536 UTF-16 code units，单输入最多4096 code units，超限清空/绕过；缓存不持久化，不缓存字段列表或共享可修改对象。
- 验证：冻结10000随机/全部BMP/两轮转义、驱逐/空结果/长输入对照，模型/DB/恢复；真实50k完整内容与SHA、前后耗时，收益不足撤回；若成立再页面/内存/全量/分析/格式/Release。
- 风险：首次hash/查询可能增加成本；字符预算不等于精确堆字节，上限还包含固定Map元数据。字符串只保证值语义，不承诺对象identity；不能把有界缓存当整体内存优化。
- 边界：无catalog/文案/schema/迁移/备份改变，真机/IME/TTS/真实AI及旧迁移暂缓保持。

## 阶段验证

- 包装原纯清洗函数，完全相同输入才复用结果；空结果也可缓存，超4096字符输入绕过。每次新增前检查128条/65536单元预算，超限清空；原清洗仅缩短或保留长度，单条输入输出不超过8192单元。字符预算不包含Map对象开销，也不是GC峰值保证。
- 冻结全部BMP三布局、10000随机/两轮转义，以及长输入/空结果/反复驱逐对照通过，联合模型/DB/恢复67项（3秒，exit0）。
- 真实50k完整191895字段与SHA保持：对比567后版本，完整解码7.691387→2.555368秒、首次派生2.534834→1.646401秒、字段解析2.466460→1.385863秒；独立额外合并1.241354→1.256019秒未改善。各阶段独立、不可相加；真实测试1项15秒/exit0，源库不变。
- 两文件分析No issues found，格式不变。实际页面/完整回归/Release结果见下方收口。

命令：
- `flutter test --no-pub test/word_field_fast_path_test.dart test/word_field_merge_allocation_test.dart test/word_field_sanitization_test.dart test/word_field_decoded_parity_test.dart test/word_entry_compaction_test.dart test/word_entry_test.dart test/database_service_test.dart test/practice_session_recovery_test.dart`
- 只读`REAL_50K_DATABASE`/`FIELD_PROFILE_REPORT`，`flutter test --no-pub test/word_field_profile_real50k_test.dart`。
- `flutter analyze --no-pub lib/src/models/word_field.dart test/word_field_fast_path_test.dart`，同两文件`dart format --output=none --set-exit-if-changed`。

## 实际页面与独立核验

- 无额外追踪/CPU采样；Profile93.8秒、页面1:08/driver exit0，failure=null。命令为独立标记沙箱与真实数据变量，`flutter drive -d windows --profile --no-pub --driver integration_test/support/learning_profile_driver.dart --target integration_test/learning_full_queue_profile_test.dart`。
- 对比567：进入5.801596→5.716768秒，续练16.303187→11.246530秒；两答题76.881/77.913ms。单次有耗时收益，不能推导p95/真机达标。
- RSS采样最大613244928→624685056 bytes（上升），进程高水位627478528→624881664 bytes（小幅下降），不作内存改善宣称。本轮基线355405824 bytes、454点/最大间隔56.697ms；1571帧最大build15.442ms、0帧超16.667ms、最大raster17.025ms。采样不是精确堆峰值，退出RSS不判泄漏。
- 全部50000队列/定义ID、cursor2、两回执/记忆事件、integrity=ok/租约0及源JSON SHA独立通过。保留integration_test插件提示。

## 收口

- `flutter test --no-pub`：1664通过/12条件跳过，4:49，exit0；`CARGO_BUILD_JOBS=2 flutter build windows --release --no-pub --target lib/main.dart`：134.1秒，exit0。
- i18n新增/退休0，无catalog/AppI18n/文案修改，审计未重跑；PROJECT_DOMAIN范围与1.0.2+3版本保持。Changelog先更新，主计划仍进行中。
- 下一步复核剩余会话准备/内存成本及真实词库大字段答题边界，保持所有身份/内容/持久回执约束；不能把前两题闭环当作所有真实词条均可答题。真机/IME/TTS/真实AI与旧迁移暂缓不变。

证据：[前版本字段阶段](../docs/learning/performance_568/before.json)、[后](../docs/learning/performance_568/after.json)、[实际页面](../docs/learning/performance_568/native.json)、[独立核验](../docs/learning/performance_568/independent.json)、[验证摘要](../docs/learning/performance_568/regression.json)。
