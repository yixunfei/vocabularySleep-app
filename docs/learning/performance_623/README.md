# PLAN623：学习入口异步今日计划

2026-11-06，Windows Profile，真实50000词、英文、1264×681/比例1，与622相同已加载词书和一次预热条件。学习入口改用已有 `LearningTodayPlanLoader` / `learningTodayPlanAsync`，不在 Widget build 中同步读今日计划；原生只读计算沿用 Isolate.run。

外层监听词书/加载状态/版本及练习revision，内层拥有loader，避免loader通知触发重复读取。分钟、应用恢复、页面显示刷新；隐藏和过期回包不发布。目标保存沿用现有revision通知，不提前读取尚未初始化的settings。布局、文案、主按钮路由及持久化语义保持。

## 当前测量

| 页面 | 重复样本 | p50 | p95 | max | 慢build / raster |
|---|---:|---:|---:|---:|---:|
| 学习 | 25 | 61.286ms | 69.875ms | 72.324ms | 0 / 0（104帧） |
| 练习 | 25 | 64.205ms | 68.260ms | 75.988ms | 0 / 0（103帧） |

学习最大build为11.148ms，练习9.832ms。相较622，学习慢build从14降为0，摘要就绪p95从55.162上升至69.875ms：改善的是构建预算，不声称所有延迟下降。全部50重复样本低于300ms；预热53.542/77.348ms单列。计时包括真实tap、摘要一致及主操作enabled/hitTestable，16ms轮询为观察上界，无滚动补救。

同词书引用/版本/revision以及独立SQLite 50000词、零答案/事件/租约、完整性和源SHA通过。未重读全部WordEntry内容SHA；完整字段证据仍在615/616。原生trace包含48个学习事件，词书span证明追踪开启，同步today.plan/counts均为0；不将事件缺席当作worker每次耗时的独立测量。

## 失败与回归

初次原生构建85.9秒，运行1:31失败：34个重复样本后等待repeat-17-study超时。新增goal selector还暴露数据库初始化前访问settings错误，已移除多余selector并新增启动回归。**超时原因未独立证实**，不宣称与启动错误同因；保留[失败记录](initial_failure.json)，不将部分样本混入最终分布。修正后新隔离目录84.2秒构建、0:49两项通过，50重复样本完整。

8项新增Widget测试覆盖启动、异步与不重复读、revision过期、换书、隐藏/返回、分钟错误恢复、应用暂停恢复、卸载晚回包。将生产文件临时回退HEAD后，异步用例观察到同步调用1次而失败；恢复实现后通过。早期测试夹具存在override API及Timer.zero等待问题，失败日志保留，与生产启动错误区分。41项联合测试通过（当时7项新例），随后8项最终新例通过；最终全量1796通过/22跳过（5:00），3文件分析无问题、格式通过。

正式Windows Release80.2秒、Android Debug41秒构建通过；入口main.dart、版本1.0.2+3、SDK24/36、三ABI及ARM64全部13个ELF、catalog与源一致，旧APK备份SHA通过。没有安装或物理设备运行。

## i18n与边界

新增key 0、退休0。实际运行占位符审计：16479 key/1075参数key，缺失和不匹配均0；维护报告fatal0，未引用3520、陈旧source417、退休15可清理15均为历史线索，本轮不清理。旧helper和Dart插值扫描均无匹配（rg退出1）。

本轮不改变范围、schema或1.0.2+3版本。不是跨页面计划对象缓存、冷启动、完整恢复或物理设备验收；源保留60词不代表进程峰值。真机IME/触控/可用内存、616完整恢复11.794秒历史成本及用户暂停的迁移仍保留。

## 复现与证据

设置RUN_HOME_READY_PROFILE=1、PROFILE_QUESTION_TYPE=flashcard、PROFILE_DATASET=real50k、REAL_50K_SOURCE和新标记隔离目录，执行：

```text
flutter drive --profile --no-pub -d windows --dart-define=LEARNING_PERFORMANCE_TRACE=true --driver integration_test/support/learning_trace_driver.dart --target integration_test/learning_home_ready_profile_test.dart
python -B docs/learning/performance_622/verify_home.py <root> <source>
flutter test --no-pub --concurrency=4
node scripts/audit_i18n_placeholders.js
node scripts/maintain_i18n_catalog.js --limit 20
```

[结果](summary.json)、[原始样本](samples.json)、[追踪检查](trace_check.json)、[构建与回归](regression.json)、[Android检查](android.json)、[路径与哈希](artifacts.json)。
