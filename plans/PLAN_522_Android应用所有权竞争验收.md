# 计划522：Android应用所有权竞争验收

- 日期：2026-11-02
- 状态：已完成
- 上游：[PLAN_453](PLAN_453_学习与练习深入优化执行计划.md)

## 目标与步骤
1. 仅测试期间创建debug原生入口，在同UID独立Android进程运行完整生产bootstrap/AppState，访问同一隔离数据库。
2. 原writer停在真实提交入口，第二进程必须因所有权锁拒绝；前后租约、题位、回执/事件/outbox不变。
3. 原进程继续提交首题，终止后两次重启；验证同一会话、计数及独立导出完整性。
4. 恢复所有临时原生/资源输入，重建正式入口APK，核对无测试入口，记录并提交。

## 实现与保护
- 独立编译竞争器标准main及完整资源，临时Activity复制当前MainActivity原生通道，使用独立asset目录；测试FlutterJNI将自有kernel复制到cache临时文件并传入初始化。FlutterLoader显式传ExecutorService，避免单参数构造提前读取全局injector。原生产Activity、业务启动和所有权协议均未改动。
- fixture拒绝已有文件；manifest逐字备份，生成源码/资源按哈希与完整路径集合核对后恢复。外部并发改动保留并报错；ZIP路径穿越、大小写碰撞和缺kernel拒绝。
- 控制器验证专用模拟器、空白应用环境、真实主/子PID和进程名；只有锁拒绝、前后数据库一致及原进程继续成功才进入重启。最终先导出再释放测试卸载握手。
- 仅测试设施；i18n新增/退休0，无catalog或用户UI文案变化，不修改schema、SM-2、生产配置、产品范围或1.0.2+3。

## 验证结果
- `python -m unittest discover -s scripts/tests -p 'test_*.py'`：63项通过，本切片新增18项（fixture7、bundle6、runner5）。
- `dart analyze integration_test/practice_process_contender.dart integration_test/practice_process_recovery_test.dart`：无问题；对应format及git diff --check通过。
- `python scripts/run_android_practice_process_recovery.py --device emulator-5584 --avd Learning_Plan516 --scenario ownership`：退出0。最终目录build/android_practice_process_runs/e817670169184c139133841cac2364d3；控制器日志build/learning-522-android-ownership-final2.log。
- API37/x86_64、375×667dp、飞行模式；主进程5101在writer第326行暂停，竞争进程5301完整bootstrap因SQLite code5拒绝（独立所有权文件的PRAGMA journal_mode=DELETE）。租约owner/writing、题位0、零回执/事件/outbox前后完全一致，原进程继续提交首题。
- 主进程5101→5682→5988保留同一session；最终2回执/2事件/历史1/outbox0、业务库WAL、integrity ok。前两次测试有意终止的非零不算测试失败或成功，最终verify正常All tests passed且控制器独立核验导出。见[结果JSON](../docs/learning/android_522/result.json)及同目录三张截图。
- 独立竞争器/双入口/holder包分别85.3/70.3/62.1秒。临时manifest逐字恢复、生成Kotlin和全部资源移除。专用只读5584已关闭，其他5554/5582保持；原资料和有效缓存保留。
- `flutter build apk --debug --no-pub --target-platform android-arm64 -t lib/main.dart`：36.9秒通过。ZIP、ARM64 ELF、kernel、版本/SDK及catalog字节核对通过，无测试Activity/入口/ownership资源；Debug仍含3ABI。SHA256=ac4a76960725f247c837954556d4a3e4a80b84f5ac7373979ae442651052b186，见[包检查](../docs/learning/android_522/production_apk.json)。原520包在build/recovery-522-before/app-debug-before.apk，原SHA256=1be827d8e65e757d70fbb0a8bfad61ebabc327d2cfc5ab0937cd0ae96e152a55保持。

## 失败记录与修正
- 456754a5b11c41b08df8430808b22ef7：原PID5215命中断点，竞争PID5379的跨库自定义Dart入口无法解析；未进入业务验收。日志、截图、APK、数据库tar保留。改为标准main独立bundle。
- b1ac65c2e2cf4d4ab26b9b876d3c8eef：构建中核对本机Flutter引擎发现getAppBundlePath不切换Debug kernel，主动停止；停止前已有安装。按记录哈希恢复临时输入、重启专用只读实例，未计通过。
- a2f8cfd2ed3342ff89a642affbddeafa：PID4927/5091，单参数FlutterLoader先读全局injector导致注入失败；本机源码定位后改用显式执行器，不调用reset绕过契约。finally恢复，logcat保留，不计业务通过。
- 2d38ef59c04f44ad9a4fa9d3498a78a5：Gradle插件转换缓存缺加载类，SDK原JAR正常；异常缓存备份至build/recovery-522-gradle-transform。移开其元数据触发重建，原JAR被占用所以复制留证、保留占用原件；没有停止其他Gradle进程或清理全局缓存。后续完整构建/实跑通过。

## 边界与下一步
本轮完成Android模拟器真实应用所有权竞争，不能代替ARM64真机、低端设备性能、读屏/触控/语音硬件、50k真实样本或真实AI服务验收。应用DELETE仍按PLAN_521单独保留未验，不把所有权互斥DELETE算作业务库DELETE。旧迁移兼容按用户要求暂缓；主计划453保持进行中。无生产改动，本轮不重复Windows构建或Flutter单元全量，历史结果不冒充本次验证。
