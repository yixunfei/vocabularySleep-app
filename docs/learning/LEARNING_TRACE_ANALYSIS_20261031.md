# 学习链路分段与慢帧归因（2026-10-31）

执行计划：[PLAN_500](../../plans/PLAN_500_学习链路分段追踪与慢帧归因.md)。这是G1 Windows分段测量及一项定向运行时修复，不代表G1/H1或移动端全部验收。

## 可复现输入与采样
沿用[PLAN_499原生基线](LEARNING_NATIVE_PAGE_BASELINE_20261031.md)环境：Windows 11 Pro 22631、Ryzen 9 7950X，Flutter 3.44.1/Dart 3.12.1；真实15k资产SHA-256 `38fb7fdc1aea419a9f18bdba3cab97748f308240f0f0b96fb2823c01670870ca`，1500条进度。生产main/AppShell/AppState及真实闪卡页，隔离标记目录、禁外网/假安全存储。每次30轮两题，5轮预热后25轮；每个完整运行均60回执/30历史、lease/outbox为空、integrity_check=ok。Profile构建、相同采样及相同追踪开关；前后只变任务投影通知判断。另跑每轮关闭worker的冷路径，OS文件缓存仍温热，不是重启电脑或整个应用冷启动。

默认关闭的`LearningPerformanceTrace`只发静态阶段名，编译参数`LEARNING_PERFORMANCE_TRACE=true`启用，Release恒关闭；无词条/答案/密钥参数。数据层和AppState只增加计时包装，不改变事务或错误传播。新增SDK dev依赖flutter_driver（原为传递依赖，lock只变direct dev标记，无版本升级）。

## 时间线完整性与方法
- 初轮环形缓冲只留下8次提交/4轮页面，明确作废。后续使用`--endless-trace-buffer`；完整覆盖校验必须匹配60事务/30轮、热路径1次备份或冷路径30次备份，缺失即报告失败。
- Dart/Embedder/GC时间线按ts排序、线程同步栈与类别/ID异步嵌套栈配对。Flutter Frame/Animate共用ID，不能用单一map覆盖；新增解析回归保护嵌套与截断拒绝。
- 三次完整追踪各有3个非本模块未配对结束事件及1个未完成异步事件（截取窗口边界），同步栈无剩余；所有learning提交/页面/备份阶段计数完整，不将通用窗口边界当学习事件丢失。
- 阶段表去掉前5轮后，提交项N=50（两题/轮）、冷启动项N=25。页面交互N=25（每轮首题）。原始全部60次统计也保存。
- Timeline嵌套区间含等待，不可相加为互斥CPU；worker事务在另一线程，不能把与主线程帧同时发生解释为主线程阻塞。FrameTiming使用同一单调时钟，逐个慢帧匹配BUILD/LAYOUT与Widget区间；user-widget tracing有额外成本，数据不直接与499无追踪结果比较。
- 串行页面场景没有`barrier.wait`事件，只能说明此次无屏障竞争；不伪造排队p95=0，不代表并发容量/锁竞争性能已测。

## 冷worker路径（毫秒）

| 阶段 | N | min | p50 | p95 | max |
| --- | --- | --- | --- | --- | --- |
| learning.cold.backup | 25 | 208.279 | 224.600 | 238.357 | 243.777 |
| learning.cold.backup_check | 25 | 71.650 | 73.708 | 78.338 | 79.121 |
| learning.cold.worker_open | 25 | 78.776 | 81.086 | 86.154 | 86.278 |

校验属于worker_open内部，不能重复加总。页面冷进入p50/p95为363.505/380.842ms；备份是首要成本，worker内校验次之。源码确认createSafetyBackup内有同步wal_checkpoint/VACUUM及副本密钥剥离，主isolate响应性仍需异步备份专项；本轮未删除备份、降级quick_check或改动所有权。

## 修复后热提交路径（毫秒）

| 阶段 | N | min | p50 | p95 | max |
| --- | --- | --- | --- | --- | --- |
| learning.legacy.flush | 50 | 0.000 | 0.001 | 0.002 | 0.004 |
| learning.writer.acquire | 50 | 0.862 | 1.287 | 3.826 | 8.751 |
| learning.worker.commit_transaction | 50 | 4.475 | 5.692 | 8.558 | 10.745 |
| learning.submit.roundtrip | 50 | 4.563 | 6.181 | 10.649 | 12.360 |
| learning.tasks.drain | 50 | 0.380 | 0.453 | 2.715 | 6.039 |
| learning.publish.tasks | 50 | 0.177 | 0.198 | 0.304 | 0.403 |
| learning.publish.practice | 50 | 3.227 | 3.520 | 6.040 | 6.570 |

submit.roundtrip包含worker事务、跨isolate通信与等待；publish.practice是读回提交后投影并发布练习revision。该测量不是单独SQLite COMMIT syscall耗时。旧同步队列在本场景已清空，legacy.flush非常短，不能代表大量旧队列flush性能。

## 慢帧根因与修复
原实现`_reloadCommittedTaskProjection()`每题无条件`_notifyStateChanged()`，即使任务集合与任务词书完全相同，也导致AppShell及首页重建。修复前最慢32.667ms构建帧内BUILD为25.479ms，AppShell包含14.039ms；这是inclusive子区间，不与父项相加。另有LAYOUT峰值，不能声称所有慢帧都来自通知。

现在仍读回持久投影、始终发布练习revision；仅当任务成员或词书id/name/path/count/createdAt/schema/metadata变化时发布全局通知。没有省略任务消费、没有缓存持久投影，也没有修改判题/SM-2/回执/备份。新增回归在旧实现上确认global通知多发而失败，修复后验证无变化不发、实际成员和元数据变化仍发。

| 指标 | 修复前 | 修复后 |
| --- | --- | --- |
| 30轮AppShell构建次数 | 123 | 63 |
| 下一题可交互p50/p95 ms | 75.791 / 107.186 | 60.488 / 75.242 |
| 页面进入p50/p95 ms | 100.041 / 106.263 | 84.573 / 94.145 |
| 全循环帧构建p95/max ms | 19.768 / 32.667 | 10.833 / 17.440 |
| 今日计划卡构建次数 | 181 | 181 |

60次无效AppShell构建被确定性移除，符合60个答案及回归结果。耗时为同主机两个独立进程的观察值；worker事务等未改路径也有波动，不能把全部时延差归于本次改动。今日计划卡仍经练习revision重建，后续优化需另测失效/范围边界，不能据此新增未经验证缓存。Raster仍有22.624ms峰值，不宣称全面无掉帧。

## 命令与证据
按499报告初始化全新的PRACTICE_PROCESS_TEST_BASE/ROOT及RUN_NATIVE_PAGE_PROFILE后执行：

```powershell
flutter drive --no-pub -d windows --profile --endless-trace-buffer --dart-define=LEARNING_PERFORMANCE_TRACE=true --target integration_test/learning_page_profile_test.dart --driver integration_test/support/learning_trace_driver.dart
python scripts/summarize_learning_trace.py $env:PRACTICE_PROCESS_TEST_ROOT
# 冷worker：新建隔离目录，再设置此变量运行相同命令；热路径须移除该变量。
$env:PROFILE_COLD_CYCLES = '1'
```

[前](performance_500/before.json)、[后](performance_500/after.json)、[冷路径](performance_500/cold.json)保存统计、慢帧区间、原始时间线SHA-256/大小/目录。原始timeline及FrameTiming保留在build隔离目录，不将约百MB追踪数据入Git。三次Profile用例/driver均通过，Windows native integration_test plugin未检测告警仍保留；实际输出与SQLite断言共同作为证据。

目标回归：默认关闭65项；增加通知回归后开启追踪67项通过；新增Python解析回归2项通过。9文件分析0 error/warning、5条AppState既有info。初次类型检查/编译失败（FramePhase导入和nullable writer闭包提升）修复后再验证，不计成功。本轮i18n新增/退休0，未触达文案，不清理历史债务。

最终默认关闭全量 `flutter test --no-pub --reporter expanded`：1296项通过、2项opt-in跳过，退出码0，日志 `build/learning-500-full-tests.log`。

## 下一步
本切片完成分段测量、慢帧归因和无效刷新修复。G1仍保留异步安全备份专项（须覆盖WAL、事务、密钥剥离、锁和失败恢复），以及首页/搜索呈现/TTS/其他题型与完整堆稳定性；H1可继续窄屏、键盘、可访问性及跨端最终流程。Android、50k真实样本、应用DELETE、语音硬件独立待验，不自动迁移真实库或启用联网。
