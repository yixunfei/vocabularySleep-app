# 计划516：Android精确事务故障验收

- 日期：2026-11-02
- 状态：已完成（首题四类精确故障子项）
- 上游：[PLAN_453](PLAN_453_学习与练习深入优化执行计划.md)

## 步骤
1. 复用现有VM service断点控制器，增加Android隔离根与本机端口转发支持；拒绝外部端点和非法端口。
2. Android控制器接入before/transaction/ack/consumed精确断点与首题恢复流程；读取fault-ready、建立独占转发、安装断点后才释放fault-go，命中后核对PID再停止。
3. 在独立只读模拟器实际运行，重启由生产bootstrap恢复，验证回执、任务、历史不重复；导出证据后才释放测试器。
4. 恢复正式入口APK，记录真实结果及未验边界。

## 风险与边界
仅测试控制层；不改生产事务/SM-2/schema。断点脚本不得允许任意路径或远程VM。转发只删除本轮分配端口，保留其他项目及旧数据。未命中断点不得计成功。旧迁移兼容暂缓；模拟器不能替代真机性能。i18n新增/退休0。

## 当前进度
- transaction/before/ack/consumed四项均通过；串行会话38017退出0，正式lib/main.dart入口ARM64目标Debug构建23.0秒通过，版本/SDK/ELF/kernel入口核对通过。
- Python全量41项通过；两份Dart文件格式0 changed。最终分析会话1566退出0、No issues found；两份Dart分析通过。
- 专用Learning_Plan516（API37/x86_64、5584、375dp、飞行模式）已核实名称并关闭；原5554和其他项目保留。
- i18n新增/退休0，无catalog或AppI18n调用改动。仅测试控制器/集成测试与文档，未改生产逻辑，不重跑Flutter全量或Windows构建。

## 已通过证据
| 故障点 | 原进程→恢复进程 | 结果 | 证据 |
| --- | --- | --- | --- |
| transaction | 4528→4845 | 账本285行断点终止，生产恢复完成原会话；2回执/2事件/任务1/outbox0 | [结果JSON](../docs/learning/android_516/transaction/result.json) |
| before | 4565→4873 | writer 326行提交前中断、生产恢复与导出SQLite检查通过 | [结果JSON](../docs/learning/android_516/before/result.json) |
| ack | 5469→5782 | 提交后回复前中断，生产恢复及导出SQLite检查通过 | [结果JSON](../docs/learning/android_516/ack/result.json) |
| consumed | 6363→6652 | 任务消费后回复前中断，生产恢复及导出SQLite检查通过 | [结果JSON](../docs/learning/android_516/consumed/result.json) |

transaction会话79339退出0，原始数据目录build/android_practice_process_runs/4968e65b58a84b5abd7a92e06a737c86。导出SQLite独立检查integrity=ok、WAL、单会话cursor/total=2；恢复截图已查看，Again1/Good1与记录一致。APK/DB/tar留build，长期断点/恢复截图与JSON在docs/learning/android_516/transaction。

## 实现与保护
- `--fault`明确关闭四档工作流fixture，保留故障点到恢复阶段。VM断点脚本只接受带标记的独立测试根和本机端点。
- 核实包PID后从该PID日志读取原始VM地址，保留认证路径；adb tcp:0分配独占转发，仅移除本轮端口。
- 脚本安装断点才释放fault-go；核对命中源码/正整数行号/point/PID/isolate后停止进程。故障后不从外部打开数据库，先由生产bootstrap执行恢复。
- Android最终标记等待宿主导出证据后退出；再独立只读检查导出SQLite的完整性、WAL、回执/事件/outbox及会话游标，显式关闭连接。

## 调试记录（已结束，不是当前运行）
- 原Medium_Phone_API_37.0被其他实例使用，首次5584启动失败；创建专用AVD解决，未停止旧实例。
- 917e86cbe9cc4465afbe61a83a1c28cd：准备构建96.2秒、测试构建33.8秒成功，DDS地址被误作设备端口再次转发导致连接失败，未命中断点；已修复为PID日志原始VM地址。
- beabe2eb21a64d7796536f145ad3d038：before断点旧锚点已因PLAN_500追踪闭包失效；修正为唯一的`() => ledger!.commit(`，当前326行，生产代码不变。串行会话30848退出1，未启动ack/consumed。
- 导出检查测试曾发现Python连接未显式关闭，已用closing修复，新增回执多写/缺失导出保护测试通过。

## 产物与后续
- 原正式APK保留build/recovery-516-before/app-debug-before.apk，SHA256=49c76d740ad560244fdd8edc284d72afbeaf33b1acadb6c16b3c18e26ccafecc，已再次核对。
- 当前build/app/outputs/flutter-apk/app-debug.apk为正式入口，SHA256=f8a7286bd18f47bc6b26bac85e8e6118425bc4a33d9da35c0b240d4c4d4596e0；[包检查](../docs/learning/android_516/production_apk.json)记录1.0.2+3、SDK24/36、ARM64 ELF与无测试入口，Debug多ABI不宣称单ABI发行包。
- 四项恢复断言均通过；transaction/ack/consumed恢复截图已查看，Again1/Good1与记录一致。源APK/DB/tar在各result.environment.run_id对应的build目录，长期JSON/截图在docs/learning/android_516。
- 下一步独立验证末题提交确认丢失与历史完成写入边界；本切片仅覆盖首题四种精确故障，不宣称Android全部故障矩阵完成。
- Android真机、系统读屏触控/语音、设备性能、50k真实样本、真实AI服务独立待验，旧迁移兼容暂缓。PLAN_453仍进行中。

## 最终验证命令
- `python -m unittest discover -s scripts/tests -p "test_*.py" -q`：41项通过。
- `dart analyze scripts/practice_process_breakpoint.dart integration_test/practice_process_recovery_test.dart`：无问题。
- `dart format --output=none --set-exit-if-changed`上述两文件：0 changed。
- 原生环境wrapper内`python scripts/run_android_practice_process_recovery.py --device emulator-5584 --avd Learning_Plan516 --fault <point>`，point分别transaction/before/ack/consumed，均成功；四次恢复集成测试退出0。
- `flutter build apk --debug --no-pub --target-platform android-arm64 -t lib/main.dart`：23.0秒通过。包核对JSON、文档本地引用与git diff --check通过。
