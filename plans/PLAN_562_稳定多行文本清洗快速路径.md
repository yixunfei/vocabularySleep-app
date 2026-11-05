# 计划562：稳定多行文本清洗快速路径

- 日期：2026-11-06
- 状态：已完成
- 目标：让无控制字符/转义/重复空格/行尾空白的多行文本直接trim，避免每轮split/逐行trimRight/join；有可能变化的输入继续原管线。
- 依据：561真实50k额外合并1.449秒、首次最终派生3.209秒，全部额外合并本数据无变化。
- 风险：Dart trimRight与RegExp空白集合不同，显式覆盖NEL；保守回退连续换行。冻结旧实现对照全部BMP行尾字符、Unicode/嵌套转义/随机/两轮清洗，不删规则或改变顺序。
- 验证：专项回归、真实50k完整内容SHA与阶段数据、实际页面、全量/分析/格式/Windows Release；无实际收益不保留。
- 边界：无catalog/文案/schema/迁移修改；真机/IME/TTS/真实AI未验收，旧迁移兼容继续暂缓。

## 阶段验证

- Dart 3.12.1本机`string_patch.dart`的trim空白规则包含NEL（U+0085），正则空白类需显式补齐。快速判定覆盖控制字符、反斜杠、重复空格、换行前的空白；连续LF保守回退。处理管线本身与顺序未变。
- 全部BMP字符65536×3种行尾布局、原10000随机/Unicode/嵌套转义/两次清洗冻结对照通过；与字段/模型/数据库/恢复联合64项通过（4秒，exit0）。
- 真实50k字段画像1项22秒通过；191895字段完整JSON/SHA与554/560/561一致，源库SHA保持。对比561：完整解码9.081719→7.610080秒、首次最终字段派生3.208812→2.604076秒、额外合并1.448699→1.265842秒。独立阶段不可相加或替代页面/p95/应用峰值。
- 两文件分析No issues found，格式2文件不变。页面闭环、全量与Release结果见下方收口。

命令：
- `flutter test --no-pub test/word_field_fast_path_test.dart test/word_field_sanitization_test.dart test/word_field_decoded_parity_test.dart test/word_entry_compaction_test.dart test/word_entry_test.dart test/database_service_test.dart test/practice_session_recovery_test.dart`
- 只读`REAL_50K_DATABASE`与`FIELD_PROFILE_REPORT`，`flutter test --no-pub test/word_field_profile_real50k_test.dart`。
- `flutter analyze --no-pub lib/src/models/word_field.dart test/word_field_fast_path_test.dart`；同两文件`dart format --output=none --set-exit-if-changed`。

## 实际页面观测

- 标记独立沙箱、`PROFILE_DATASET=real50k`/`REAL_50K_SOURCE`/`RUN_NATIVE_FULL_QUEUE_PROFILE=1`，`flutter drive -d windows --profile --no-pub --driver integration_test/support/learning_profile_driver.dart --target integration_test/learning_full_queue_profile_test.dart`：Profile86.9秒、测试1:13、driver exit0，failure=null。
- 对比560：进入5.424793→6.147308秒，保存列表续练18.707223→16.315316秒；本轮两答题78.801/86.679ms。进入未改善，不宣称全面加速。
- 独立只读SQL核对全部50000队列/定义ID、cursor2、两回执及记忆事件、integrity=ok/租约0，源JSON SHA保持。
- RSS557样本、最大间隔56.044ms：基线354746368 bytes，采样最大629358592 bytes（560为620003328），进程高水位643723264 bytes（560为641708032），内存未改善。1965帧最大build43.889ms/1帧超16.667ms、最大raster100.165ms；两者均发生于进入阶段，恢复阶段最大build11.012ms/raster1.659ms。phase为交付时标签，不能精确定位执行归属。
- 保留启动frame-time clamping和integration_test插件提示；单次Windows/仅答前两题，非p95/真机/长期帧率证据，RSS采样非精确峰值，最终退出RSS不判泄漏。约16.3秒恢复、约600MiB采样最大与进入慢帧仍未达标。

## 收口

- `flutter test --no-pub`：1661通过/11条件跳过，4:25，exit0；`CARGO_BUILD_JOBS=2 flutter build windows --release --no-pub --target lib/main.dart`：107.0秒，exit0。
- i18n新增/退休0，无catalog/AppI18n/文案变更，审计未重跑；PROJECT_DOMAIN范围与1.0.2+3版本不变。Changelog先更新，主计划仍进行中。
- 证据：[字段阶段](../docs/learning/performance_562/fields.json)、[原生采样](../docs/learning/performance_562/native.json)、[独立核验](../docs/learning/performance_562/independent.json)、[验证日志摘要](../docs/learning/performance_562/regression.json)。
- 下一步重新对实际完整队列进入/恢复准备的主要成本做分段定位，保持全部内容/身份/回执校验，不将单次有收益视为整体门禁通过。真机等外部验收与旧迁移暂缓保持。
