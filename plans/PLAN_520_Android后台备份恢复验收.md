# 计划520：Android后台备份恢复验收

- 日期：2026-11-02
- 状态：已完成（Android WAL后台备份恢复子项）
- 上游：[PLAN_453](PLAN_453_学习与练习深入优化执行计划.md)、[PLAN_518](PLAN_518_安全备份后台快照与性能治理.md)

## 目标与步骤
1. 将已有backup生产流程接入Android三进程控制器：首题后后台快照，修改目标并完成，恢复首题快照，再两次独立进程续练/完成验证。
2. 保留导出完成握手，独立检查导出快照和最终SQLite的目标、题位、回执/事件/历史及完整性；错误结果必须拒绝。
3. 使用专用只读AVD实跑，不触碰其他模拟器和用户数据；保存正式APK，结束后重建正式入口并核对。
4. 运行控制器保护测试、Dart分析/格式，审阅截图和证据，更新changelog与主进度并提交。

## 风险与边界
测试器可能退出后卸载应用，必须先导出再放行；仅强停已核实的测试PID。只扩展测试入口/控制器，不改生产备份、事务、schema或旧迁移兼容。i18n新增/退休0；x86_64模拟器不替代ARM64真机性能、触控或读屏验收。

## 验收结果
- 原生环境wrapper运行 `python scripts/run_android_practice_process_recovery.py --device emulator-5584 --avd Learning_Plan516 --scenario backup`，会话18447退出0。API37/Android17、x86_64、375×667dp、飞行模式，三PID6566→6856→7118保留同一会话。
- 首题后通过生产createSafetyBackup创建后台快照；目标7改12并完成整轮，生产restoreDatabaseBackup恢复题位1/回执1/事件1/历史0/目标7；随后两次独立启动恢复并最终完成，2回执/2事件/历史恰好1/outbox0。
- 测试末进程先导出再放行。宿主只读核对快照与最终库：两者integrity=ok、快照1条及最终2条提交、完整目标对象/期限一致。结果见[JSON](../docs/learning/android_520/result.json)，原始APK/DB/tar在build/android_practice_process_runs/afb47c78df404388bf7717f05cf46006。
- 已查看[回滚后的目标](../docs/learning/android_520/backup.png)与[第二次重启后的结果](../docs/learning/android_520/verify.png)：0/7目标、完成状态、2次回答/50%回忆率、Again1/Good1与数据库一致。
- 新增4项控制器保护测试，`python -m unittest discover -s scripts/tests -p "test_*.py" -q`全量45项通过；集成脚本dart analyze无问题、format 0 changed、差异检查和本地文档引用检查通过。
- 正式 `flutter build apk --debug --no-pub --target-platform android-arm64 -t lib/main.dart`：22.7秒通过。包检查确认1.0.2+3、SDK24/36、ARM64 ELF、新后台组件且无integration_test入口、catalog字节一致；Debug仍含3ABI。见[包检查](../docs/learning/android_520/production_apk.json)。新SHA256=1be827d8e65e757d70fbb0a8bfad61ebabc327d2cfc5ab0937cd0ae96e152a55。
- 原518包保留build/recovery-520-before/app-debug-before.apk，哈希baafdc76ffac7058dca0f706314a675a4d3e78edede5694491f5a11bb68aef17不变。核实AVD后关闭5584，adb确认原5554保留，不干预其他项目。
- 只改测试脚本和文档，未改运行时代码，无须重跑Flutter单元全量或Windows发布构建，不把上一轮1515项当成本轮结果。i18n新增/退休0，无catalog/AppI18n变更，不清理历史债务；版本与领域范围保持。

## 测试修正与失败记录
- 首次ab523a6670064e008cf26d1b7fe47b8c：旧测试等待窄屏下尚未构建的答题按钮，45秒失败，未进入备份。保留截图/日志/设备tar后核实PID4572并停止，退出1。辅助改为滚动到答案再点击，同时恢复Flutter测试错误处理器，避免错误被应用处理器覆盖。
- 第二次8b2e15b021df4308a6ce0b365e320e5e：数据库回滚断言通过，但旧测试在自由练习页查目标进度，当前目标已迁至进度子页。第三次a0ee19c39bed4c23b140274e65395165：转场期间通用pageBack匹配两个返回按钮。两次均退出1，不计成功。
- 最终测试按真实导航返回首页并进入进度子页、等待会话路由退出后点击可触达返回按钮，保留原数据库与UI断言，未放宽业务验收。

## 后续
Android后台备份和生产恢复已补证；所有权竞争、应用DELETE适用性、ARM64真机交互/性能、50k真实样本和真实AI服务仍独立待验。旧迁移兼容暂缓，主PLAN_453保持进行中；仅本地提交不推送。
