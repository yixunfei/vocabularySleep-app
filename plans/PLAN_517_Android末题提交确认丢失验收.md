# 计划517：Android末题提交确认丢失验收

- 日期：2026-11-02
- 状态：已完成（Android末题确认丢失子项）
- 上游：[PLAN_453](PLAN_453_学习与练习深入优化执行计划.md)、[PLAN_516](PLAN_516_Android精确事务故障验收.md)

## 范围与步骤
1. 复用既有fault-final/fault-final-verify测试阶段接入Android控制器：首题保存后中断，第二进程末题提交后回复前断点中断，第三进程打开已完成会话。
2. 核对同会话/三PID、最终2回执/2事件/1历史/任务1/outbox0，导出SQLite独立验证历史恰好一次。
3. 专用只读模拟器实跑，保留正式APK及旧证据；结束后恢复正式入口ARM64目标Debug，更新changelog与主计划并提交。

## 边界
仅测试控制器和测试入口，不改生产事务/SM-2/schema；不改用户数据和旧迁移兼容优先级。沿用516的PID/AVD/端点保护和导出握手，未命中断点不计成功。i18n新增/退休0，真机/性能和其他平台故障另验。

## 验收结果
- 原生环境wrapper执行`python scripts/run_android_practice_process_recovery.py --device emulator-5584 --avd Learning_Plan516 --fault final`，会话6891退出0。PID4354→4835→5153保留同会话；末题writer338行提交后回复前中断，第三进程直接恢复结果页。
- 最终2回执/2事件/任务1/outbox0/历史1，导出SQLite独立只读检查integrity=ok、WAL、历史1；[结果JSON](../docs/learning/android_517/result.json)，原始APK/DB/tar留build/android_practice_process_runs/acc11e2d955b48b7bc33d8ddcc68c929。
- [恢复截图](../docs/learning/android_517/fault-final-verify.png)已查看，完成状态、2次回答、50%回忆达成率及Again1/Good1与记录一致。
- `python -m unittest discover -s scripts/tests -p "test_*.py" -q`：41项通过，扩展导出测试拒绝重复历史；`dart analyze integration_test/practice_process_recovery_test.dart`无问题；同文件format 0 changed；差异检查通过。
- 正式`flutter build apk --debug --no-pub --target-platform android-arm64 -t lib/main.dart`20.1秒通过；[包检查](../docs/learning/android_517/production_apk.json)核对哈希与516已检查包完全一致，kernel再次核对正式入口且无测试入口，版本1.0.2+3、SDK24/36、ARM64原生库及Debug多ABI边界保持。
- 原516包保留build/recovery-517-before/app-debug-before.apk；新旧SHA256均f8a7286bd18f47bc6b26bac85e8e6118425bc4a33d9da35c0b240d4c4d4596e0。专用5584已核实AVD后关闭，原5554及其他项目保留。
- i18n新增/退休0，无catalog/AppI18n调用改动；仅测试层与文档，不重跑Flutter全量或Windows构建，不引用旧测试数为本轮证据。

## 后续
本切片仅证明Android WAL末题确认丢失恢复；应用DELETE、Android备份恢复/所有权竞争、真机性能/读屏触控/语音和真实服务仍需对应证据。旧迁移兼容暂缓，主计划仍进行中；可独立推进G1安全备份性能治理，基线与约束见PLAN_500。
