# 真实15k持久链路桌面基线（2026-10-31）

执行计划：[PLAN_498](../../plans/PLAN_498_真实15k持久链路性能采样.md)。本轮补484-G1的存储/派生测量，G1整体尚未验收。

## 重现与输入

```powershell
flutter test --no-pub --dart-define=RUN_DURABLE_PROFILE=true --dart-define=PROFILE_LABEL=verified test/profile_learning_durable_runtime_test.dart --reporter expanded
```

- Windows x64，Flutter 3.44.1 / Dart 3.12.1，flutter-test debug JIT。真实词书`assets/en_zh_15000_wordbook.json`，15000条、32480966 bytes，SHA-256 `38fb7fdc1aea419a9f18bdba3cab97748f308240f0f0b96fb2823c01670870ca`。
- 现有importer导入隔离临时SQLite，真实AppState选择/加载词书；前1500词各答一次（1000记住/500未记住），flush后开始。初始内容和进度分布确定；采样时间使用本机当前时间，不宣称覆盖各种到期分布。
- 热操作5次预热、25次测量，nearest-rank近似取排序后round((N-1)*q)。冷worker首次仅1次；重开25次，OS文件缓存温热。测试默认跳过，不在日常全量测试中用不稳定时延断言。
- 答题测量从构造submission至commit返回且AppState计数已发布；包含屏障/获取worker/任务消费/读回投影，不含页面确认、build/layout/帧呈现。未拆出排队/事务/发布各自耗时，不将其冒充各段指标。
- 搜索是SQLite包含搜索首窗口（固定`ing`/all），不是用户输入、debounce和页面展示。恢复为实际60词/30回执解码读取。辅助服务使用test doubles，不代表TTS硬件。
- 每轮worker关闭/重开后完成两题短会话，共25轮；另有热会话30题，因此80回执、25轮完成历史；integrity_check=ok，lease/outbox为空。数据在隔离临时库内，finally等待worker、日志关闭再清理。

## 最终保留代码的采样（毫秒）

| 操作 | N | min | p50 | p95 | max |
| --- | --- | --- | --- | --- | --- |
| learningProgressReport | 25 | 2.356 | 2.883 | 3.572 | 3.624 |
| learningDailySchedule | 25 | 0.549 | 1.845 | 3.233 | 4.166 |
| learningTodayPlan | 25 | 8.455 | 10.251 | 13.713 | 14.671 |
| search_contains_first_window | 25 | 2.276 | 3.051 | 4.310 | 4.357 |
| first_worker_backup_prepare | 1 | 668.989 | 668.989 | 668.989 | 668.989 |
| durable_answer_through_published_state | 25 | 18.731 | 22.203 | 27.406 | 32.858 |
| recovery_list | 25 | 2.438 | 3.002 | 3.862 | 3.945 |
| recovery_read_60_words_30_receipts | 25 | 26.651 | 45.485 | 64.551 | 72.688 |
| worker_reopen_backup_prepare | 25 | 369.381 | 393.996 | 434.561 | 444.770 |

首次worker的N=1不具备分位统计意义，表中相同值只是统一输出格式。原始证据：[最终复验](performance_498/verified.json)、[初始基线](performance_498/before.json)、[未保留候选](performance_498/after-isolated.json)。完整日志在`build/learning-498-*.log`，不入Git。

## 优化试验与决定

试验将`_seedDailyTotals`的DTO输入收窄至date/每日三个计数，避免租约获取时构造无关历史/词条对象，复用原规范化规则。61项提交/恢复回归通过，但隔离复测中热答题p50/p95由10.465/11.977变为10.670/13.608ms，恢复列表由1.418/1.882变为1.877/2.120ms；恢复读取25.967/27.129变为25.256/26.352ms，差异不稳定。另一次与验证工具重叠的试跑不用于比较。

**候选已撤回，最终没有运行时改动。** 不以局部少构造对象推导实际性能改善。最终原实现复验热答题p95为27.406ms、读取p95为64.551ms，显示同一主机不同进程的JIT/系统负载噪声显著；没有受控设备证据，不解释为代码退化。

worker重开连同安全备份p95在三次测量中为约407–435ms，是下一轮应分段测量的优先路径。不能据此删除安全备份、跳过quick_check或弱化所有权校验。建议继续分离备份创建/检查、isolate启动、恢复准备和首帧耗时；有证据后再决定生命周期优化。

## 内存与未完成门槛

最终25轮关闭后的RSS为419438592至423292928 bytes，最小418947072、最大423866368，进程末值424644608。它包含测试框架、源字节/解析fixture、JIT/SQLite缓存及累积会话；每轮有意新增恢复记录和历史，未做堆快照或强制GC，**不能证明无泄漏**。明确不是20次页面进入退出或应用进程重启证据。

成功样本错误/取消均0；失败会使测试失败而不生成新成功报告，没有执行取消故障采样。迁移、SM-2、文案和用户数据库不变。

G1仍缺真实页面首屏/确认至可交互、帧耗时、20次页面进退与堆保留分析、实际TTS、分段事务性能；H1跨端最终验收待后续。50k真实词书、Android真机、应用DELETE与语音硬件门槛独立保留。现有主机运行时数据不能代替设备profile，也不能把测试通过写成性能指标验收通过。
