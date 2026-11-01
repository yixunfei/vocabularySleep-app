# 计划511：Android保存锁失败与原答案重试验收

- 日期：2026-11-01
- 状态：已完成（Android锁失败重试子项；主计划仍进行中）
- 上游：[PLAN_453](PLAN_453_学习与练习深入优化执行计划.md)、[PLAN_510](PLAN_510_Android隔离构建与练习进程恢复验收.md)

## 范围与步骤
1. 在510的独立只读Android模拟器/测试库及实际答题页面中，于首题Again确认时用独立SQLite连接持有写锁。
2. 等待实际保存失败，核对题位/回执/事件/任务/outbox/今日计数仍为0；明确标记并由宿主截图后释放锁，不靠固定sleep猜时序。
3. 点原Retry save，不重选答案；核对同会话题位仅提交一次、原quality=1和提交时间保留。继续Hard/Good/Easy、两次进程终止/重启与报告再练，确认失败未污染最终统计。
4. 只在发现生产缺陷时修改运行时。执行目标测试、静态/i18n检查及原生验证，保留本轮证据；最后恢复正式入口ARM64 Debug包，更新changelog及当前进度、本地提交不推送。

## 风险与边界
- 锁连接必须在finally回滚并关闭；Android控制器只操作本轮AVD和带标记目录。保留510正式包、全部旧证据、其他项目及未跟踪资料。
- 保存失败必须来自真实SQLite busy，不能以测试脚本超时或虚假异常替代。先核对失败状态，再放锁；重试必须沿原冻结提交，不允许新建题位。
- 本切片验证锁竞争与失败重试，事务内/提交未确认/任务消费等精确故障、真机触控/读屏/语音/性能与50k真实样本仍分别验收。
- 旧迁移/兼容继续暂缓，生产逻辑、版本1.0.2+3及AI在线默认关闭保持；i18n新增/退休0。

## 已完成证据
- 本轮沿用510的独立只读API37/x86_64模拟器，375×812dp及飞行模式；原510正式APK已额外保存在build/android_practice_process_runs/efc5049f411b46078cbd5da42bcfe055/production-arm64-debug.apk。仅本轮实例已关闭，其他项目未动。
- 完整运行目录build/android_practice_process_runs/dc31eff80e3b49578022615da774b4db：实际SQLite writer lease INSERT触发code5，非注入异常；失败状态全部0，已查看[实际错误截图](../docs/learning/android_511/lock-failed.png)。宿主先核对/截图再释放握手，锁在finally回滚并关闭；原Retry save保留session与质量1、创建时间不晚于失败时刻，提交仅1次。
- PID3816→4157→4412、原会话a554db0c-8deb-48d0-89c7-b0304b8264ea；游标2→4→4与四档完整恢复。报告再练最终5回执/5事件/2历史/错题0/outbox0，独立读取导出SQLite仍为5回执/5事件/2会话、质量1/3/4/5/4、integrity ok。[结果JSON](../docs/learning/android_511/result.json)保留失败/重试与进程数据，原始tar/DB/APK留build。
- 前两阶段Flutter非零为核实PID后的有意终止；最终阶段及控制器退出0。Python控制器10项（新增2项防止缺失标记或提前发布状态被放行）、全量28项通过，3文件分析无问题。本轮未发现需修改生产代码的缺陷。

## 最终验证
- 原生环境wrapper下执行`python scripts/run_android_practice_process_recovery.py --device emulator-5584 --avd Medium_Phone_API_37.0`：实际code5失败/原答案重试、三PID与报告再练、证据导出及控制器均通过，最终进程和控制器退出0；build/learning-511-android.log。准备构建60.2秒，阶段编译33.9秒等，仅作构建记录。
- `flutter test --no-pub --reporter expanded`：1423项通过、2项opt-in跳过，退出0，3分39秒；build/learning-511-full.log。
- `python -m unittest discover -s scripts/tests -p 'test_*.py' -v`：28项通过，含本切片新增2项；build/learning-511-python-full.log。
- `dart analyze integration_test/practice_process_recovery_test.dart integration_test/practice_quality_process_cases.dart integration_test/practice_lock_process_case.dart`：无问题，退出0；build/learning-511-analyze.log。同3文件format为0 changed。
- 原生环境wrapper下`flutter build apk --debug --no-pub --target-platform android-arm64 -t lib/main.dart`：21.8秒通过，退出0；build/learning-511-android-arm64-debug.log。ZIP/ELF/kernel与aapt检查通过，SHA-256仍为e3025ba47fb0e7f45abd59381e8ae78684c62193d0d76fd3e612275ee03f843a，与510正式包一致；[包检查](../docs/learning/android_511/production_apk.json)保留Debug多ABI边界。
- i18n审计16448 key，missing/placeholder/params均0；维护3519潜在未引用/417旧source/14 active/ready，fatal0/blocked0。旧helper/CSV Dart插值扫描0命中，新增/退休key 0，历史债务不清理；build/learning-511-i18n-*。
- 本切片14个提交文件的UTF-8/LF、JSON/PNG与101个本地文档链接检查通过，差异检查通过；未包含原始APK/DB、用户未跟踪资料或生产逻辑改动。

## 交接
先更新changelog，再同步PLAN_453/484、开发指南和本机说明，仅本地提交本切片，不推送。下一步为Android事务内/提交未确认/任务消费等精确故障点；ARM64真机/系统读屏触控/横屏键盘/语音、性能和50k真实样本仍独立保留。没有把普通写锁失败等同于COMMIT后确认丢失，本计划不将C3/H1或PLAN_453标为整体完成。
