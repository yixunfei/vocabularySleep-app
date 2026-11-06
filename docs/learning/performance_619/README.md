# PLAN619：真实50k拼写连续反馈与切题

2026-11-06，业务基线PLAN615，Windows Profile/英文/关闭额外反馈弹窗，1264×681物理像素、比例1。新隔离目录导入固定真实50k，完整队列连续100题，全部首题/慢值保留。

| 阶段 | p50 | p95 | max | 当前桌面p95<100ms |
|---|---:|---:|---:|---|
| Submit→Continue可操作 | 28.836ms | 37.104ms | 39.326ms | 通过 |
| Continue→下一题输入框可操作 | 74.805ms | 90.152ms | 95.993ms | 通过 |

输入答案和提交前滚动在计时外；逐题断言输入框实际收到完整目标词。提交后等待反馈/下一题，以及滚动到目标控件和命中断言均在计时内。下一题要求目标释义渲染、输入框启用且清空、Submit启用，最终输入框hitTestable；不要求释义和输入框同时在屏内。16ms轮询为观察上界，等待提交返回不代表精确COMMIT时刻。

每次判题后游标/回执不变，Continue后恰增1；独立只读SQL通过全部50000队列/定义ID、100回执questionType=spelling/objectiveCorrect=true/remembered=true、100事件、游标100、暂停、零租约、integrity_check及源SHA。按buildStart归属反馈212帧、切题556帧，均0慢build/raster；反馈max build4.682/raster16.536ms，切题max build4.427/raster10.807ms。

## 失败与验证

首轮原生构建82.6秒，0:45因首题输入未送达失败（0完成样本）。Profile忽略Debug的client=-1输入捷径；诊断目标遗漏注册测试输入通道。按已有learning_page_profile_test注册/注销tester.testTextInput后，新隔离根重跑，83.6秒构建/0:58两项通过，退出0。业务代码未改；[失败详情](initial_failure.json)与原始失败日志/数据保留，不并入100成功样本。

18项解析器测试、617/618历史原始样本独立复核及2文件分析通过。最终运行包含输入通道修复；原生日志仍有integration_test插件提示，实际driver、JSON和SQL已核验。正式615 Windows/Android SHA不变，不重复业务全量/正式构建；615全量1785通过/22跳过为前次证据。i18n新增退休0、沿用612实际审计及历史债务。

## 复现

设置RUN_ANSWER_REPEAT_PROFILE=1、PROFILE_QUESTION_TYPE=spelling、PROFILE_DATASET=real50k、REAL_50K_SOURCE和新标记隔离目录：

```text
flutter drive --profile --no-pub -d windows --dart-define=LEARNING_PERFORMANCE_TRACE=true --driver integration_test/support/learning_trace_driver.dart --target integration_test/learning_answer_repeat_profile_test.dart
python -B docs/learning/performance_617/verify_answers.py <root> <source>
python -B -m unittest discover -s docs/learning/performance_617 -p test_verify_answers.py -v
```

[汇总](summary.json)、[全部样本](samples.json)、[验证](regression.json)、[原始文件路径/哈希](artifacts.json)。共享客观题采样器改名objective_repeat_capture，复用618反馈/事务检查。

本次测试输入协议不证明手机IME/软键盘/触控表现；未证明会话总内存、冷分页或目标设备性能。下一项混合模式跨题型连续样本，其后缓存首屏300ms；真机与暂停迁移保持未验收，616完整恢复11.794秒继续作为独立成本保留。
