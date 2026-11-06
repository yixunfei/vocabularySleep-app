# 计划581：完整恢复墙钟阶段复核

- 日期：2026-11-06
- 状态：已完成（诊断切片）
- 目标：在580当前源码基线上，以原生Timeline核对完整恢复9.76秒中备份、worker读取、重新注册和页面准备的等待。

1. 复用已有静态阶段标记与trace driver，新标记隔离root，开启LEARNING_PERFORMANCE_TRACE；不向标记写入词条或凭据。
2. 以原始阶段区间筛选同步/异步trace；嵌套区间不相加，不把带trace与无trace运行直接当性能对照。
3. 复用580独立完整队列/恢复/回执/源SHA校验；保留trace和日志，归档摘要。
4. 仅根据当前耗时证据选择后续改动，不跳过安全备份或外部数据校验。本轮只诊断，生产代码、schema、UI和i18n不变；全量与Release复用579。

风险：trace存在开销且可能丢事件，需检查阶段配对与捕获窗口；墙钟不等于CPU，单次Windows不能替代真机或重复操作分布。

## 结果与决策

- Profile85.7秒，完整流程1:02、2项通过、exit0，session31305已结束。Trace379776事件、37个learning区间全部配对，原始trace路径/SHA见[regression](../docs/learning/performance_581/regression.json)。
- 恢复总10.071270秒：cold.backup4.752795秒、worker_open0.385250秒（内含backup_check0.367194秒）、read_request4.675686秒（内含worker.read_recovery4.358304秒）、register_request0.174964秒。嵌套区间不可相加；请求与worker差约0.317秒包含传输/调度，不能全归为CPU。
- 进入5.894871秒，其中backup3.703604秒、worker_open0.367350秒、register0.462947秒。带trace不同运行不与580差值当优化收益。
- 1473帧按Animator编号精确匹配，时钟最大差3us；31帧回调错标。进入/恢复最大build8.815/7.002ms，各阶段均无build/raster超过16.667ms；采样前仍有build29.818ms/raster81.356ms，保留而不隐藏。
- 独立50000ID队列/定义、cursor2、paused、2回执/2事件、租约0、完整性与源JSON SHA通过。两项Python测试通过；复用580校验器与572帧分析，不重复全量/Release，生产仍579。i18n新增/退休0，无相关改动不重跑审计；范围/版本不变。
- 下一步优先核对完整词条批量读取中的SQL/解码和字段派生成本。重新注册仅0.175秒不优先复杂缓存；安全备份约4.75秒但565已评估页缓存取舍，保持完整检查/清理/原子发布，暂不重复该实验。

命令：新标记root，真实JSON与RUN_NATIVE_FULL_QUEUE_PROFILE=1，`flutter drive -d windows --profile --no-pub --endless-trace-buffer --dart-define=LEARNING_PERFORMANCE_TRACE=true --driver integration_test/support/learning_trace_driver.dart --target integration_test/learning_full_queue_profile_test.dart`；`python docs/learning/performance_581/test_summarize_trace.py`、`summarize_trace.py <root>`，580/verify_full.py与572/analyze_frames.py均通过。单次Windows带trace，不代表真机/操作p95，主计划与外部门禁继续。
