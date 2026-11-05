# 计划570：清洗复用后续练阶段复核

- 日期：2026-11-06
- 状态：已完成
- 目标：用当前源码复测真实50k恢复阶段，判断重复定义校验是否值得优先优化；保留完整内容和身份检查。

## 方法和边界

- 复用既有只读阶段测试，记录SQL、完整解码、100ID批量完整加载、定义校验、身份、内容索引及恢复元数据成本。
- 与PLAN_563历史阶段证据核对，只作归因，不将独立阶段求和或当作原生页面耗时/p95/内存峰值。
- 当前实际页面续练仍约11.25秒；安全备份与完整恢复不能通过删减检查来压缩。
- 无生产改动，不重跑全量/构建；保存源库及完整内容SHA，先更新changelog再回写主计划。

## 结果与下一步

- 当前阶段完整解码2.525632秒、批量加载4.594064秒、定义校验82.982ms、元数据82.522ms；完整内容SHA与PLAN_554一致、源库SHA不变。对比PLAN_563批量10.516953秒，但非同次原生对照。
- 原生CPU抓到1256恢复栈样本，批量加载977、fromMap635、JSON解码443、定义校验154；4窗口、0截断/轮询错误。函数inclusive重叠、窗口可能遗漏退出尾部，不换算墙钟比例。实际带采样续练12.255944秒，不与无采样11.246530秒作性能比较。
- 原生全部50000队列/定义ID、cursor2、两回执/事件、integrity=ok/租约0与源JSON SHA独立通过。既有Profile执行1:08/exit0，无重建；保留插件提示。只读阶段测试1项18秒/exit0。
- 下一步验证getFullWordsByIds逐词完成解码/字段派生对小型精确缓存的收益，保持100ID边界、inline优先/子表fallback及完整字段语义；不优先增加定义校验的复杂缓存。
- 无源码/UI/catalog修改，新增/退休key0，未重跑全量/构建/i18n；范围与版本不变。主计划继续，真机/IME/TTS/真实AI及暂缓项保持。

命令：既有REAL_50K_DATABASE与RECOVERY_PROFILE_REPORT运行`flutter test --no-pub test/practice_recovery_profile_real50k_test.dart`；新标记沙箱、真实JSON及`RUN_NATIVE_FULL_QUEUE_PROFILE=1`运行`flutter drive -d windows --profile --no-pub --use-application-binary=K:/workspace/vocabularySleep-app/build/windows/x64/runner/Profile/xianyushengxi.exe --driver integration_test/support/learning_cpu_driver.dart --target integration_test/learning_full_queue_profile_test.dart`。

证据：[阶段](../docs/learning/performance_570/stages.json)、[CPU](../docs/learning/performance_570/cpu-summary.json)、[页面与独立SQL](../docs/learning/performance_570/native-summary.json)、[日志与产物哈希](../docs/learning/performance_570/regression.json)。
