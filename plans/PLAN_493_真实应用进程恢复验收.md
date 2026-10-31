# 计划 493：真实应用进程恢复验收

## 基本信息
- 日期：2026-10-31
- 状态：已完成（Windows WAL 应用进程子项；Android 与应用 DELETE 模式边界保留）
- 上游：PLAN_453、PLAN_484 的 484-C3，PLAN_490–492

## 目标和步骤
1. 建立仅使用隔离目录与真实结构 SQLite 库的 Windows 应用进程测试；从正式启动入口进入实际练习页面，记录进程边界，绝不操作原用户库。
2. 覆盖终止前、答案事务中、提交后未确认或页面发布前、末题及任务消费等故障边界，重启后核对题位、回执、事件、历史与任务的幂等一致性；分别标记证据级别。
3. 验证活动写入所有权、数据库锁等待、备份恢复与离线行为，按实际支持的日志模式记录；发现缺陷先固定失败复现，再修复和回归。
4. 运行与改动相称的目标回归、静态分析和原生验证；更新 changelog、PLAN_484 和唯一进度入口 PLAN_453，再进行本地提交。

## 风险和边界
- 不读取或修改用户真实数据库；测试数据、注入配置和终止对象必须明确限定在测试目录及测试进程。
- 不把 Widget 测试、AppState 重建或独立协议进程冒充真实应用进程；无法确定故障时点的结果只记为有限证据。
- 恢复不能重复计次、追加历史或任务；存活实例的写入所有权不能被抢占。未知或旧 owner 继续保留拒绝。
- 仅桌面可用时保留 Android 真机、50k 真实样本与性能验收为待办；不启用 AI、不发布、不清理既有用户资料。

## 发现与修复
- 恢复数据库后，`AppState` 原来只重载 dashboard 等持久状态，没有使惰性 `_learningGoal` 缓存失效。若恢复前已读取目标，界面继续使用恢复前的目标；恢复无目标的备份也会错误保留目标。`test/learning_goal_backup_restore_test.dart` 修复前两项失败（12 而非 7、非空而非 null），恢复或重置数据库后现使缓存失效，修复后两项通过。
- 真实应用的备份场景先保存目标 7、创建数据库快照，再改为 12 并完成练习；调用实际 `AppState.restoreDatabaseBackup` 后，题位、目标 7 和练习页目标文案回到快照，两次强制终止和重启后仍可继续并完成。快照使用实际数据库服务创建，恢复由 AppState API 发起；没有声称操作了设置页备份 UI。

## 真实应用进程验证
- `integration_test/practice_process_recovery_test.dart` 调用 `main_native`、正式 bootstrap、依赖、AppShell 和练习页面；仅在测试目标中隔离 path provider、系统安全存储及主 isolate 的 `HttpClient`。不读取真实用户库或凭据。每次脚本新建带标识的独立目录，控制器验证目标 PID 的实际可执行文件位于本项目 Windows 构建目录，再终止该应用；日志与数据库留在 `build/practice_process_runs/`。
- `python scripts/run_practice_process_recovery.py`：真实页面开始两题、答题后终止、重启续答、末题后再次终止、再次重启查看结果；两个答案、两条事件、一条历史及一个任务，均无重复。测试目标为 Windows Debug 集成应用；其与普通发布产物的隔离适配不计为 Android 真机验收。
- `--fault before`、`--fault transaction`、`--fault ack`、`--fault consumed`、`--fault final`：仅测试控制器通过本地 Dart VM 断点暂停真实 writer，不在正式运行代码加入故障开关。分别在提交前、回执已写入但事务未提交、已提交但 worker 尚未回复、任务消费已提交但未回复，以及末题提交后未回复时终止进程。事务中断无半条回执/事件；提交未确认时新进程补消费一条 outbox；消费后不重复；末题恢复一条完成历史。控制器在断点暂停时只读核对，终止后直到新应用启动前不再打开数据库。
- `--scenario lock`：独立 SQLite 连接持写锁时实际页面显示保存失败，题位保持不变；释放锁后重试原答案一次成功，再跨进程继续。该场景在目标缓存修复前通过；修复只改变数据库替换后的目标缓存，不涉及锁处理。
- `--scenario ownership`：暂停原应用已取得 lease 的 writer 后，启动第二个从正式入口构建的独立应用；后者因锁明确拒绝初始化，原应用保持存活、继续提交并完成后续两次进程恢复。该证据只覆盖练习 writer 所有权，不宣称所有模块的多实例编辑已串行化。
- `--scenario backup`：上述备份/目标/页面及两次重启通过。完整通过记录分别位于 `build/practice_process_runs/79a29949b4c84f85bc61771c278b5c3b`（事务）、`7db5df1924c54c71b0e4acf77b124c2c`（未确认及控制器最终复验）、`ddb0a8906208450aa906cc201265c531`（任务消费后）、`135f96b60593477dab8f8ea1ee05794b`（末题）、`77d94c0d2c564b999d76651b7722d78e`（提交前）、`a3a20e39390a4527bfab2598b9a9c476`（所有权）、`470be5785f52499c8e9edcfaac63c308`（备份）。
- 每个故障场景中的首次 Flutter 测试进程被有意终止，因此其日志的 `did not complete [E]` 是预期终止记录，不能当作测试通过；控制器要求终止结果非零、确认断点与数据库状态，并要求后续新应用进程测试退出 0 才报告通过。

## 其他验证与限制
- `flutter test --no-pub --reporter expanded`：1211 项通过、1 项 opt-in 采样跳过，退出 0，`build/learning-493-full.log`。
- `flutter test --no-pub test/practice_writer_ownership_test.dart test/sqlite_practice_commit_trial_test.dart test/practice_atomic_persistence_test.dart test/learning_goal_backup_restore_test.dart --reporter expanded`：40 项通过，退出 0；覆盖 DELETE/WAL 下独立协议进程和备份，但独立协议不是完整 Flutter 应用进程。
- 六个本轮 Dart 文件 `dart analyze`：0 error/warning、`app_state.dart` 内 5 条既有 info，退出 0；同文件 `dart format --output=none --set-exit-if-changed`：0 changed。`$env:CARGO_BUILD_JOBS='2'; flutter build windows --release --no-pub`：94.0 秒、退出 0，`build/learning-493-windows-release.log`。原有 `app_state.dart` 已超过建议行数，本轮仅加缓存失效，避免将无关大型拆分混入恢复修复。
- 已检查 PROJECT_DOMAIN、两份上游计划、本计划与 changelog 共 89 个本地文档链接，均存在；Python 文件明确采用 LF，未改写其他 Python 文件。仅暂存本切片文件，保留原有未跟踪资料。
- i18n 新增/退休 key 均 0；`node scripts/audit_i18n_placeholders.js` 的 missing/mismatch/missingParams 均 0；维护报告 fatal 为 0，3505 个潜在未引用 key、417 条旧 source 与基线一致；旧 helper 和 catalog Dart 插值扫描均无匹配。保留历史债务。
- Windows 应用正常启动固定使用 WAL；尝试对运行中的隔离应用切换 DELETE 被 SQLite 锁拒绝，未视作通过，也没有修改产品行为强制切换。DELETE 仅有上述独立协议证据；Android 进程、真机触控/性能、50k 真实样本及跨设备网络离线仍待，主 isolate 禁用 `HttpClient` 不等同于设备断网验收。继续 D1，不把整条学习/练习计划标为完成。
