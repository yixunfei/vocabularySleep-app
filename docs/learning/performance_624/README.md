# PLAN624：首页selector诊断与剩余门禁

2026-11-06，只在已有LEARNING_PERFORMANCE_TRACE开关开启且非Release时记录 `learning.selector.study.capture` / `learning.selector.practice.capture`。两处token字段、相等判断、订阅和业务行为不变，标签不含词条或词书内容。

## 实测范围

真实50k、Windows Profile、已加载英文首页，沿用622实际tap/摘要/可命中按钮计时。全trace学习60次、练习57次capture；各25个重复阶段内分别25次。学习构造p50/p95/max为1/1/108µs，练习2/101/113µs。微秒计时包含零值且受时钟分辨率影响；不是精确CPU测量，也不涵盖Riverpod相等比较、widget build或worker。仅诊断接线，不宣称性能收益。

原生83.0秒构建、0:49两项通过。首页学习/练习p95 70.601/73.453ms，50次均<300ms；100/103帧均无慢build/raster。独立SQL 50000词、零事件/回执/租约、完整性与源SHA通过。日志出现一次Flutter帧时间回退clamping提示，保留原日志，不宣称无平台提示。

## 验证

- 开启追踪运行四文件Widget回归58项通过（8秒），两个文件分析无问题，格式零变化。
- selector解析器严格配对、要求每个重复阶段都有capture，并保留多次capture；6项正反例通过。首次夹具不足20样本触发统计保护，第二次同线程重叠span夹具期望错误，均修正夹具后通过；原失败日志保留，未放宽生产解析规则。
- 623全部40份原始记录SHA重新核对，正式Windows/Android产物SHA保持；本轮诊断开关在Release关闭，不重复正式构建/全量测试。623全量1796/22仍属上轮结果，非本轮执行。
- 未改UI文案，i18n新增0/退休0，沿用623实际审计及未引用3520/陈旧source417/退休15，不清历史债务。范围/schema/1.0.2+3保持。

[原46项矩阵差异与下一步](acceptance_delta.md)、[当前源码/设备/产物复核](audit.json)、[selector结果](selectors.json)、[首页结果](home_summary.json)、[原始日志/样本与哈希](artifacts.json)。ADB无设备，真机/峰值及用户暂停迁移保持未验收；下一项窗口命中/缺失/淘汰诊断，不重测已达标首页。

```text
flutter test --no-pub --dart-define=LEARNING_PERFORMANCE_TRACE=true test/study_practice_entry_async_test.dart test/practice_accessibility_test.dart test/practice_today_plan_visibility_test.dart test/practice_page_recovery_test.dart
flutter drive --profile --no-pub -d windows --dart-define=LEARNING_PERFORMANCE_TRACE=true --driver integration_test/support/learning_trace_driver.dart --target integration_test/learning_home_ready_profile_test.dart
python -B docs/learning/performance_624/summarize_selectors.py <root>
python -B docs/learning/performance_622/verify_home.py <root> <source>
python -B -m unittest discover -s docs/learning/performance_624 -p test_*.py -v
```
