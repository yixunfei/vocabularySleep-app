# 计划510：Android隔离构建与练习进程恢复验收

- 日期：2026-11-01
- 状态：已完成（Android基础三进程子项；C3/H1整体继续）
- 主线：[PLAN_453](PLAN_453_学习与练习深入优化执行计划.md)、[PLAN_484](PLAN_484_学习练习体系化实用性与性能迭代规划.md) C3/H1

## 目标与范围
本机现有Android 17/API 37模拟器资源，先补Android实际构建与应用进程恢复证据，不继续以Windows或Widget平台参数代替Android运行。本切片使用独立只读AVD实例和明确标记的测试目录，不操作其他项目正在使用的emulator-5582或用户真实数据库。

## 步骤
1. 核对SDK、AVD、ABI和项目Android构建配置，启动独立只读实例；使用现有原生环境脚本，保留缓存与原AVD数据。
2. 建立仅测试入口可用的Android隔离目录和阶段配置，调用正式main_native/bootstrap/AppShell/页面，默认离线、不接真实安全凭据。
3. 在真实Android应用进程中完成今日计划→四档答题→强制终止→重启继续→完成→再次重启结果，核对原会话/题位/回执/事件/历史/任务outbox及SQLite完整性；按可得环境补锁失败重试和结果再练流程，明确未覆盖故障点。
4. 对发现的缺陷先留复现证据后定向修复；运行相称目标测试、分析、格式、i18n检查及构建，先更新changelog，再更新当前进度并本地提交，不推送。
5. 保存测试APK/证据后，重新构建正式lib/main.dart入口的ARM64 Debug APK，避免通用app-debug.apk最终残留为集成测试入口；记录包入口、原生库与哈希，ARM64构建和x86_64模拟器运行分别记账。

## 风险与验收
- 模拟器实例须独占本轮端口、PID及只读AVD副本；只终止明确核实的测试应用或本轮实例，不清理共享模拟器、用户库或原生缓存。
- 跨重启不能重新创建fixture或覆盖原队列；测试配置与结果文件绑定同一runId和标记目录，不能仅以AppState重建冒充进程重启。
- Android原生插件/ABI或构建路径问题以实际日志为据。测试隔离、控制器或等待机制失败不作为产品缺陷证据。
- 模拟器的API/ABI/分辨率/密度、构建类型、进程PID及数据库计数应可追溯；未覆盖的真机触控/读屏/语音硬件、低端性能和故障断点继续保留。

## 不处理项
旧迁移/兼容、canonical格式迁移、学习算法/判题规则替换、生产AI联网、50k真实样本、无关未跟踪资料、历史i18n债务或发布签名。产品范围及1.0.2+3版本保持；新增/退休i18n key均0。

## 执行记录
- 本轮独立实例为emulator-5584（Medium_Phone_API_37.0只读副本，2核/2048MB、SwiftShader），不操作原emulator-5582（其他项目）。API 37/Android 17、x86_64，750×1624px/320dpi=375×812dp；飞行模式1，dumpsys connectivity确认Active default network为none。
- 原Android CMake的release/3l2l3fr2两处缓存仍引用L:，经绝对路径边界校验后移到build/recovery-510-android-cmake；同目录保留app-debug-before.apk，SHA-256仍为22ad359b0dc10f4d90fe4f8921a015907394706a3fc0df3d859a21007961c300。未清空有效缓存。补装本机Rust x86_64-linux-android target，使用既有NDK头文件/libclang与进程级CARGO_BUILD_JOBS=2。
- 首次隔离测试包构建461.5秒通过（build/android_practice_process_runs/46bde811e9cb484392f7a5798a57d868/build.log）；APK含非空lib/x86_64/libflutter.so、libfjs.so与kernel_blob.bin。首轮控制器误用exec-out读取不存在标记，未进入答题；改为保留退出码的shell-v2，记录为控制器问题，非产品缺陷或验收通过。
- 控制器8项测试通过，覆盖其他AVD/真机/已有应用数据拒绝、PID缺失/变化/歧义或复用拒绝、核实后终止，以及标记尚不存在/原子JSON出现。第二次完整重跑目录为build/android_practice_process_runs/53e629b427e2495b9b51b942ae5a0d86，准备构建100.3秒通过，其业务断言及收尾问题见下。
- 为既有页面控制器补等待异步准备；四档用例同时从真实目标向导验证非法词数0被拒绝，再以10词/30天/新词4保存，后续重启核对目标与原始期限不变。
- 53e629...重跑业务断言到达PID3882→4274→4576：原会话7a4b577a-fa25-4f7b-bde7-45847a58d723、游标2→4→4、质量1/3→1/3/4/5、目标/期限一致，最终报告→错题→再练为5回执/5事件/2历史/错题0/outbox0/integrity ok。第一/二阶段由控制器故意终止（Flutter非零），第三阶段退出0；但证据导出放在测试结束后，Flutter已卸载包，控制器收尾失败，不记整体通过。
- 改为Android验证末尾关闭writer、写标记并等待evidence-collected；控制器先用保留退出码的shell创建tar，再导出/校验并释放握手，最后要求测试退出0。最终目录build/android_practice_process_runs/efc5049f411b46078cbd5da42bcfe055已全部通过（控制器退出0），结束后仅关闭本轮5584实例，其他项目5582仍保持。

## 最终Android证据

原会话ID为8b82ad71-a7fd-4989-97a1-bc4e05426cf3；正式main_native/bootstrap/AppShell和实际页面均被调用，仅路径、安全凭据与HTTP做测试隔离。固定4词样本用于功能核对，不代表15k/50k性能验收。

| 进程 | 题位 | 回执/事件 | 质量 | 结果 |
| --- | ---: | ---: | --- | --- |
| 5093 | 2/4 | 2/2 | 1、3 | 目标向导0拒绝→10词/30天/配额4保存；Again/Hard提交后强制终止 |
| 5422 | 4/4 | 4/4 | 1、3、4、5 | 同ID从第三题继续、Good/Easy完成后再次终止 |
| 5714 | 4/4 | 4/4 | 1、3、4、5 | 重开即结果，报告→到期错题→再练→返回报告更新，测试退出0 |

- 三进程目标、创建时间与原截止时间一致，journal=wal、outbox=0；前两次测试日志的did not complete为有意终止，未算作测试通过。
- 再练后5回执/5事件/2历史/错题0；导出的真实SQLite再次只读验证5回执/5事件/2会话/outbox0、质量1/3/4/5/4和integrity ok。原tar与数据库仅保存在build中。
- 长期证据：[结果与各APK哈希](../docs/learning/android_510/result.json)、[第三题](../docs/learning/android_510/first.png)、[完成结果](../docs/learning/android_510/second.png)、[再练后报告](../docs/learning/android_510/verify.png)。已实际查看前两张截图，375dp页面文字/操作可读；属于模拟器自动化证据。
- 正式入口APK已重建，当前build/app/outputs/flutter-apk/app-debug.apk为lib/main.dart、1.0.2+3、minSdk24/targetSdk36，SHA-256=e3025ba47fb0e7f45abd59381e8ae78684c62193d0d76fd3e612275ee03f843a。主Flutter/FJS库ELF为AArch64，kernel含正式main引用且无测试用例标记；[包检查JSON](../docs/learning/android_510/production_apk.json)保留实际多ABI列表。Debug插件仍带其他ABI，Release拆包和ARM64真机执行独立验收。

## 验证命令与结果

- 在本轮独立只读AVD上，经scripts/tooling-env.ps1与android-native-env.ps1设置原生头文件/libclang后，`python scripts/run_android_practice_process_recovery.py --device emulator-5584 --avd Medium_Phone_API_37.0`：最终三PID流程、导出握手和控制器全部退出0；日志build/learning-510-android-final.log。
- `flutter test --no-pub --reporter expanded`：1423项通过、2项opt-in跳过，退出码0（4分14秒）；build/learning-510-full.log。
- `python -m unittest discover -s scripts/tests -p 'test_*.py' -v`：26项通过，含新增8项；build/learning-510-python-full.log。
- `dart analyze integration_test/support/practice_process_sandbox.dart integration_test/practice_process_recovery_test.dart integration_test/practice_quality_process_cases.dart integration_test/practice_result_process_cases.dart`：无问题；build/learning-510-analyze.log。同4文件format为0 changed，Python编译检查通过。
- 经同一原生环境wrapper执行`flutter build apk --debug --no-pub --target-platform android-arm64 -t lib/main.dart`：60.9秒通过、退出码0；build/learning-510-android-arm64-debug.log。aapt与ZIP/ELF/kernel/hash检查均通过；build/learning-510-apk-badging.log及包检查JSON。
- `node scripts/audit_i18n_placeholders.js`：16448 key，missing/placeholder/params均0；`node scripts/maintain_i18n_catalog.js --limit 20`：3519潜在未引用、417旧source、14 active/ready、fatal0/blocked0。旧helper与CSV Dart插值扫描0命中，新增/退休key 0，历史债务保持。
- 16个提交文件的UTF-8/LF、PNG及JSON格式检查通过，100个本地文档链接有效，`git diff --cached --check`通过；未包含原始APK/数据库、其他未跟踪资料或产品运行时代码。

## 交接与边界

先更新changelog，再同步PLAN_453/484、开发指南和本机说明；PROJECT_DOMAIN已检查，范围和版本不变。仅本地提交本切片，不推送，保留原始未跟踪资料。

C3/H1整体仍进行中：Android锁竞争失败重试、事务中/提交未确认/任务消费等精确故障点，以及真实ARM64设备/读屏触控/横屏键盘/语音与性能仍待。下一项优先补Android锁/事务边界；G1异步安全备份和50k真实样本独立保留。本轮Debug+SwiftShader存在慢阈值日志，不作真机耗时或性能改善结论；未重新构建Windows发布包，既有Windows应用证据由原切片保留。
