# 计划567：字段合并临时分配收敛

- 日期：2026-11-06
- 状态：已完成
- 目标：基于566 CPU字段合并热点，复用固定排序索引、空输入/空标签媒体跳过无意义集合构造、record空值提前跳过；不改变字段归一/覆盖顺序/排序/返回列表可修改性。
- 验证：冻结旧合并/record流程随机对照，标签/媒体空结果仍可修改，真实50k前后全内容SHA与阶段耗时；收益成立再页面闭环/全量/分析/格式/Release。
- 风险：不要把旧的可修改空列表替换成const；orderFieldItems仍原地sort，保留只读列表原异常行为；非空标签媒体去重及优先级不变。
- 边界：无catalog/文案/schema/迁移/备份改变。无收益不保留试探性改动，整体性能与真机等门禁继续保持。

## 阶段结果

- 空标签/媒体仍返回新的可修改列表，只跳过无意义的合并临时集合；空字段直接新列表，record空值先跳过；固定排序索引每isolate只建一次，原地sort保留。
- 3000组冻结合并/record对照与空集合可修改/互不污染/排序只读异常边界、联合字段/模型/DB/恢复共66项通过（4秒）；固定正常化helper未改，冻结的是本轮集合/record管线。
- 真实50k前后各1项23秒通过，191895字段逐词完整内容与源SHA一致。完整解码7.899360→7.691387秒、首次派生2.663811→2.534834秒、额外合并1.308340→1.241354秒，单独排序69.708→25.085ms；总体下降较小，不把单次局部差值直接当页面收益。
- 三文件分析No issues found、格式3文件不变。页面/全量/Release结果见下方收口。

命令：
- `flutter test --no-pub test/word_field_merge_allocation_test.dart test/word_field_fast_path_test.dart test/word_field_sanitization_test.dart test/word_field_decoded_parity_test.dart test/word_entry_compaction_test.dart test/word_entry_test.dart test/database_service_test.dart test/practice_session_recovery_test.dart`
- 只读`REAL_50K_DATABASE`/`FIELD_PROFILE_REPORT`，`flutter test --no-pub test/word_field_profile_real50k_test.dart`（前后分别运行）。
- `flutter analyze --no-pub lib/src/models/word_field.dart test/word_field_merge_allocation_test.dart test/test_support/frozen_word_field_merge.dart`；同三文件`dart format --output=none --set-exit-if-changed`。

## 实际页面与独立核验

- 无额外CPU/时间线采样，同562场景；Profile104.7秒、页面1:18/driver exit0、failure=null。命令为既有独立标记沙箱和真实数据变量，`flutter drive -d windows --profile --no-pub --driver integration_test/support/learning_profile_driver.dart --target integration_test/learning_full_queue_profile_test.dart`。
- 进入6.147308→5.801596秒，续练16.315316→16.303187秒，后者基本不变，不宣称续练速度收益；两次答题115.643/93.876ms。
- RSS采样最大629358592→613244928 bytes，进程高水位643723264→627478528 bytes；本轮基线353071104 bytes、563点/最大间隔56.518ms。1965帧最大build12.592ms、0帧超16.667ms，最大raster18.800ms。单次桌面观测、仅答前两题，非p95/真机/长期节奏/精确峰值；最终退出RSS不作泄漏结论。
- 全部50000队列/定义ID、cursor2、两回执和记忆事件、integrity=ok/租约0及源JSON SHA独立通过。整体性能仍未达标，保留既有integration_test插件提示。

## 收口

- `flutter test --no-pub`：1663通过/12条件跳过，4:40，exit0；`CARGO_BUILD_JOBS=2 flutter build windows --release --no-pub --target lib/main.dart`：120.8秒，exit0。
- i18n新增/退休0，无catalog/AppI18n/文案修改，审计未重跑；PROJECT_DOMAIN范围与1.0.2+3版本保持。Changelog先更新，主计划仍进行中。
- 下一步针对重复字段归一化寻找可证明的结果复用边界，尤其保留嵌套转义非幂等语义与列表隔离；本轮只是局部分配减少，约16.3秒完整恢复仍待优化。真机/IME/TTS/真实AI及旧迁移暂缓保持。

证据：[前](../docs/learning/performance_567/before.json)、[后](../docs/learning/performance_567/after.json)、[实际页面](../docs/learning/performance_567/native.json)、[独立核验](../docs/learning/performance_567/independent.json)、[验证摘要](../docs/learning/performance_567/regression.json)。
