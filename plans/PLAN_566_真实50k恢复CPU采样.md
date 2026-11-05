# 计划566：真实50k恢复CPU采样

- 日期：2026-11-06
- 状态：已完成
- 目标：采集真实50k完整页面闭环中writer isolate CPU调用栈，定位约10.7秒恢复的真实热点，避免无覆盖面的清洗微调。
- 初查：只读原extension字段191895个字符串/22301769字符，25904含LF、308含反斜杠，无连续LF/双空格；不扩展无数据覆盖的连续LF快速路径。
- 范围：新增诊断driver，复用564同一Profile产物与独立沙箱；轮询VM CPU采样不改生产逻辑，不记录词条/凭据。
- 验证：样本必须非空并覆盖readRecovery调用栈、实际页面/全部队列/两回执事件/源SHA、driver分析/格式；记录轮询间隙/退出race与采样开销，不视为精确CPU计时或无追踪性能改善。
- 边界：无catalog/文案/schema/生产算法修改，不重复全量/Release；564为最新生产构建，真机/IME/TTS/真实AI与旧迁移暂缓不变。

## 首轮边界与修正

初版遍历所有isolate并保留完整VM函数表，页面1:26/driver exit0，但仅17块采样、输出约1.43GB，无有效readRecovery栈计数；不作热点验收。原独立root与文件保留。修正为只对`_practiceWriterMain`取样，driver现场汇总包含`PracticeSessionRecoveryStore.readRecovery`的栈，输出每函数inclusive/exclusive计数并要求恢复样本非零；不再导出无关import/main函数表。旧全量/Release无需重跑，生产产物不变。

## 最终结果

- 只对writer取样，实际5块、9486个writer样本，其中1477个栈保留readRecovery入口；1000µs采样周期，恢复栈truncated=0、pollErrors=[]，输出63342 bytes。目标轮询500ms，但getCpuSamples RPC导致实际后续窗口约4.5秒，退出末窗可能漏采；不称全CPU覆盖。
- 选定恢复栈内inclusive：getFullWordsByIds1214、fromMap764、mergeFieldItems531、JSON解析414、fields274；exclusive主要出现Uint32List77、decode16 51、hash/map插入等。函数名可能同名，inclusive重叠，不解释为总CPU或墙钟百分比。下一步优先字段合并临时集合/元数据分配，仍以冻结语义与真实完整内容约束；不按猜测重写JSON解析。
- 正式页面闭环1:15/driver exit0、failure=null；进入5.868秒/续练18.757秒仅为采样环境数据，不作与无采样版本的回归判断。独立SQL确认50000队列/定义、cursor2、两回执事件、完整性ok/租约0、源JSON SHA不变；同一564 exe/AOT SHA未变。
- 命令：标记独立root与既有三项数据环境变量，`flutter drive -d windows --profile --no-pub --use-application-binary=K:/workspace/vocabularySleep-app/build/windows/x64/runner/Profile/xianyushengxi.exe --driver integration_test/support/learning_cpu_driver.dart --target integration_test/learning_full_queue_profile_test.dart`。
- `flutter analyze --no-pub integration_test/support/learning_cpu_driver.dart`：No issues found/exit0；`dart format --output=none --set-exit-if-changed integration_test/support/learning_cpu_driver.dart`：1文件不变；git diff --check通过。
- 仅诊断driver，未修改生产算法，未重复全量/Release，564仍为最新生产证据。i18n新增/退休0，无文案/catalog/AppI18n改动，审计未重跑；PROJECT_DOMAIN范围与1.0.2+3版本不变。主计划仍进行中。

证据：[CPU聚合](../docs/learning/performance_566/cpu.json)、[热点摘要](../docs/learning/performance_566/summary.json)、[页面报告](../docs/learning/performance_566/native.json)、[独立核验](../docs/learning/performance_566/independent.json)、[验证与失败边界](../docs/learning/performance_566/regression.json)。
