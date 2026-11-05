# 计划560：文本清洗按命中执行

- 日期：2026-11-06
- 状态：已完成
- 目标：多行等已进入清洗路径的文本，无反斜杠时跳过整个转义管线，无NUL/CR时跳过相关替换；复用固定正则实例，保持原规则与顺序。
- 验证：冻结旧规则10000随机/Unicode/控制字符及两次清洗，模型/数据库/恢复回归，真实50k前后完整内容SHA与阶段耗时；若有实际收益再做页面同场景、全量/分析/Release。
- 风险：NUL删除或CR归一化可能拼接出原本不连续的转义，反斜杠判定必须在这些操作之后；不跳过任何会命中的规则，不重排转义优先级。
- 边界：不做字段/文案语义改变，不涉及catalog/schema/canonical/旧owner。收益不成立时不保留无依据复杂化。

## 已执行与观测

- NUL/CR/反斜杠按当前文本命中才进入原替换管线，固定正则复用。反斜杠判定保留在控制字符处理之后，未改变清洗顺序。
- 冻结旧规则10000随机样本、字节字符/Unicode/两次清洗及模型/数据库/恢复联合63项通过；另明确加入NUL连接转义与多行Unicode空白样例，由最终全量覆盖。
- 真实50k只读前后：完整解码12.045168→9.267001秒，100条批量hydrate16.751122→13.030080秒。各阶段独立不可相加；逐词完整JSON等价，完整内容SHA `5e2103c88123702583fcb6eb78012ac493506d0fa341b716b90b8810df7dbffa` 与554基线一致，源库SHA未变。
- 同一完整队列页面场景与559比较：进入6.535370→5.424793秒，保存列表续练22.088757→18.707223秒；两次答题62.653/89.613ms。Profile构建83.2秒，测试1:19与driver均输出通过；丢失原进程句柄，未另行声称捕获driver退出码。报告failure=null，结束后目标进程已退出。
- 独立只读SQLite核对全部50000题位/ID/定义、cursor=2、两回执及两记忆事件、完整性ok/空writer租约，源JSON SHA保持。
- 独立RSS采样597点、最大间隔52.633ms；基线354910208 bytes、采样最大620003328 bytes（559为631402496），全进程高水位641708032 bytes（559为641359872，未改善）。2115帧最大构建19.230ms，1帧超过16.667ms；最大raster17.854ms。不以采样峰值替代精确堆峰值，退出RSS不作泄漏结论。
- 单次Windows Profile、仅答前两题，不能推导p95/长期帧率或真机达标；恢复仍约18.7秒。保留integration_test插件提示，Android真机/IME/TTS/真实AI独立未验收；旧迁移兼容继续暂缓。

## 验证命令

- `flutter test --no-pub test/word_field_fast_path_test.dart test/word_field_sanitization_test.dart test/word_field_decoded_parity_test.dart test/word_entry_compaction_test.dart test/word_entry_test.dart test/database_service_test.dart test/practice_session_recovery_test.dart`
- 指定`REAL_50K_DATABASE`/`RECOVERY_PROFILE_REPORT`，`flutter test --no-pub test/practice_recovery_profile_real50k_test.dart`（前后各一次，源库只读）。
- 标记独立沙箱，指定`PROFILE_DATASET=real50k`/`REAL_50K_SOURCE`/`RUN_NATIVE_FULL_QUEUE_PROFILE=1`，`flutter drive -d windows --profile --no-pub --driver integration_test/support/learning_profile_driver.dart --target integration_test/learning_full_queue_profile_test.dart`。
- `flutter analyze --no-pub lib/src/models/word_field.dart test/word_field_fast_path_test.dart`：No issues found；两文件format不变。
- `flutter test --no-pub`：1660通过/10条件跳过，4:17，exit0；最终新增边界样例已覆盖。`CARGO_BUILD_JOBS=2 flutter build windows --release --no-pub --target lib/main.dart`：104.0秒，exit0。

证据：[before.json](../docs/learning/performance_560/before.json)、[after.json](../docs/learning/performance_560/after.json)、[native.json](../docs/learning/performance_560/native.json)、[independent.json](../docs/learning/performance_560/independent.json)。

## 收口

[完整验证记录](../docs/learning/performance_560/regression.json)。i18n新增/退休0，未触达catalog/AppI18n/用户文案，审计未重跑；PROJECT_DOMAIN核对产品范围与1.0.2+3版本不变。Changelog已更新，主计划仍进行中。下一步针对约18.7秒恢复与约591MiB采样驻留继续定位成本，优先核对重复字段派生和按需内容准备边界，保持完整内容与身份校验；真机等外部门禁及旧迁移暂缓不变。
