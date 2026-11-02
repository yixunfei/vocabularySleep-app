# 计划521：SQLite日志模式边界核实

- 日期：2026-11-02
- 状态：已完成（边界核实，不是整应用DELETE验收）
- 上游：[PLAN_453](PLAN_453_学习与练习深入优化执行计划.md)

## 目标与步骤
区分业务库WAL、备份DELETE及所有权互斥DELETE，核实历史“应用DELETE”待验的实际含义。先审查生产启动与恢复路径，再以真实SQLite验证DELETE文件启动、锁拒绝和重试、恢复后的模式及数据保持，记录证据和限制。

## 边界
不新增journal切换开关，不修改生产配置、不强制切换运行中数据库、不降低原应用进程验收要求。服务测试不能冒充整应用DELETE进程证据。Android所有权竞争、设备性能及其他门禁继续保留；i18n新增/退休0。

## 结果与验证
- 源码：database_service_core._openDatabase及导入worker请求WAL；background_safety_snapshot副本请求DELETE；PracticeWriterOwnership独立互斥文件请求并验证DELETE。业务库使用execute未核验模式返回值，不宣称所有VFS都强制WAL。
- 新增2项真实服务测试：关闭的DELETE文件正常init转WAL，原设置保留/integrity ok；存在读锁时init报SQLite busy=5，状态保持未初始化，解除锁后同实例重试成功并转WAL，原设置/integrity保持。
- 原备份恢复用例增加模式断言：备份DELETE、生产恢复后的业务库WAL、完整性ok。没有改变任何生产代码或存储配置。
- `flutter test --no-pub test/database_background_backup_test.dart test/practice_writer_ownership_test.dart test/sqlite_practice_commit_trial_test.dart --reporter expanded`：38项通过（服务9、所有权9、独立协议20），退出0，日志build/learning-521-journal-tests.log。其中DELETE/WAL子进程仍是独立协议，不冒充实际应用。
- `dart analyze test/database_background_backup_test.dart`无问题；`dart format --output=none --set-exit-if-changed test/database_background_backup_test.dart`及差异/本地文档引用检查通过。仅测试与文档，不重跑发布构建或Flutter全量，不沿用旧结果。
- 当前可观察生产路径为WAL；历史应用DELETE门禁保留为“未有整应用DELETE证据、当前入口请求WAL”，未直接标完成或删除。新增说明同步到[开发指南](../docs/learning/LEARNING_PRACTICE_DEVELOPMENT_GUIDE.md)。
- i18n新增/退休0，无catalog/用户UI/AppI18n调用变化；未改产品范围或1.0.2+3，不碰用户数据、旧缓存或他项目。

## 下一步
继续Android完整应用所有权竞争；不以同isolate/独立SQLite锁测试替代两个真实应用进程。真机/50k样本/真实服务门槛保留，旧迁移兼容继续暂缓。
