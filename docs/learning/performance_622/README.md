# PLAN622：已加载真实50k词书首页可操作

2026-11-06，Windows Profile，英文，1264×681物理像素/比例1，业务基线621。**已加载词书的桌面首页延迟通过300ms，学习页慢build仍需处理**。

## 测量边界

AppState初始化并加载真实50k，练习首页已有今日计划。先记录一次学习/返回练习预热，再测25组实际点击“底部学习导航→学习页今日计划按钮”。保持同一bookId/words引用/wordsVersion和practiceRevision、无busy/import，原始源SHA固定。

缓存指已加载的词书/索引与预热资源；源码没有跨页今日计划结果缓存，每次仍计算/加载计划。不是应用冷启动、首次词库加载或整书会话恢复。提交前trigger须可命中；从实际tap前至首屏主操作enabled/hitTestable与摘要一致，计时内不滚动补救。学习页摘要要求可命中，练习摘要要求渲染且文本一致；均不以“看见卡片”代替按钮就绪。16ms轮询是观察上界，未点击练习开始按钮创建会话。

| 页面 | 样本 | p50 | p95 | max | 所有样本<300ms |
|---|---:|---:|---:|---:|---|
| 学习 | 25 | 46.244ms | 55.162ms | 56.695ms | 通过 |
| 练习 | 25 | 63.694ms | 83.545ms | 83.701ms | 通过 |

预热学习44.384ms、返回练习77.698ms单列，未混入25组分布。全部50重复样本保留，max和p95分别判断；解析器包含“p95达标但单慢样本使max失败”的反例。独立SQL词书50000条、零记忆事件/答案回执/租约、完整性及源SHA通过。前后源Indexed缓存均60，不代表会话/进程峰值内存。

## 慢帧及下一步

按buildStart归属：学习49帧中14慢build、0慢raster，max build24.299ms；练习97帧0慢build/raster，max build15.345ms。不能将延迟通过表述为零慢帧或目标设备流畅。

[严格配对追踪](study_trace.json)确认25个学习阶段各有today.counts和today.plan，全部位于build内；同步计划p50 7.990ms/p95 9.785ms/max12.948ms。StudyPracticeEntry._summary调用同步learningTodayPlan，源码API本身注明widget应使用异步版本；这部分占用构建预算，但不解释每个微秒。下一项改用已有异步计划加载流程并验证日期/学习进度/切页刷新，复测首屏与帧。缓存结果不能忽略答题revision或跨日失效。

## 验证与复现

原生79.7秒构建/0:49两项通过，9解析器正反例、2文件最终分析无问题/格式零改动。运行后仅将if包裹大括号消除info，未改变逻辑或重跑原生。插件提示保留，driver/JSON/SQL已核验。621正式Windows/Android SHA保持，未改业务，不重复全量或正式构建；i18n新增退休0/612实际审计及历史债务保持。

设置RUN_HOME_READY_PROFILE=1、PROFILE_QUESTION_TYPE=flashcard、PROFILE_DATASET=real50k、REAL_50K_SOURCE和新标记隔离目录：

```text
flutter drive --profile --no-pub -d windows --dart-define=LEARNING_PERFORMANCE_TRACE=true --driver integration_test/support/learning_trace_driver.dart --target integration_test/learning_home_ready_profile_test.dart
python -B docs/learning/performance_622/verify_home.py <root> <source>
python -B docs/learning/performance_622/summarize_study.py <root>
python -B -m unittest discover -s docs/learning/performance_622 -p test_*.py -v
```

[结果](summary.json)、[全部样本](samples.json)、[验证](regression.json)、[原始路径/哈希](artifacts.json)。真机/IME/物理可用内存及暂停迁移仍待；616完整恢复11.794秒保留旧事实，不用本次首页数值替代。
