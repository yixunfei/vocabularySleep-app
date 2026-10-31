# 计划 489：练习任务待办幂等消费与确认

## 基本信息
- 创建日期：2026-10-31
- 状态：已完成
- 负责人：Codex
- 上游：PLAN_453、PLAN_484 的 484-B1

## 目标与步骤
1. 原生 writer 在同库事务内确保任务成员/任务词书存在并删除待办作为确认，每批最多 64 条，失败整批回滚。
2. 提交后消费；启动安全补消费；人工任务增删/清空前先排空旧意图，排空失败拒绝后续人工修改，避免旧意图复活删除项。
3. 移除页面 post-frame toggle；发布真实任务集合和词书计数，仅当前任务词书刷新内容。
4. 覆盖失败、重放、重复词、已有成员、删除词、临时词、重建及人工操作顺序；执行全量回归与目标分析。

## 风险和边界
- 答案与消费是两个事务：消费失败不撤销答案，保留待办且记录日志；下次提交、启动或人工任务操作补消费。
- 已删除/替换的持久词确认丢弃，临时词沿用受限 submission 内容；不从已删除词的快照重新创建源词。
- 确认采用事务删除，答案回执保证重放不重建已确认待办；不新增无限增长的确认表。
- 保留孤儿 lease 并失败，不抢占；完整恢复/进程退出验收由 C1–C3 承担。
- 不启用 AI、不迁移 canonical 内容、不处理历史 i18n 债务、不改变产品版本。

## 实现结果
- 消费器独立为 `practice_task_outbox_consumer.dart`，沿用账本v1结构；writer显式消费命令有界执行。事务删除即确认，不另增确认日志。
- AppState提交后尝试排空；消费失败仅记录日志，仍发布已保存答案。即使确认异常，也从真实库读取任务投影。启动补消费在旧投影写入开放前运行，不抢占孤儿lease。
- 人工toggle、清空及任务词书删除先排空待办；恢复失败使用现有错误提示并阻止修改。异步等待后重检屏障/待办，防止新提交插入等待间隙。新答案产生的新意图按新的操作顺序生效。
- 页面不再post-frame toggle。集合更新发布后同步任务词书计数；仅成员变化且当前选中任务词书时刷新其词条，不逐题hydrate源词库。

## 验证命令与结果（2026-10-31）
- 新增7项测试：2项worker事务/有界队列，4项真实AppState（含重建启动补消费、人工删除与并发），1项真实页面保存中离开；保留既有事务各阶段回滚测试。更新UI fake以反映新的提交职责，未弱化原自动加入任务断言。
- `flutter test --no-pub test/app_state_durable_practice_test.dart test/practice_session_writer_test.dart test/practice_atomic_persistence_test.dart --reporter expanded`：最终49项通过，退出0，日志 `build/learning-489-final-target.log`。
- `flutter test --no-pub --reporter expanded`：1167项通过、1项opt-in采样跳过，退出0（278秒），日志 `build/learning-489-full.log`；最终顺序保护/选中任务计数微调另由上述49项目标复验。
- `dart analyze <本轮13个Dart文件>`：0 error/warning、39条既有info，退出0，日志 `build/learning-489-analyze.log`；`dart format --output=none --set-exit-if-changed <相同文件>`：13文件0 changed。
- `$env:CARGO_BUILD_JOBS='2'; flutter build windows --release --no-pub`：Windows Release通过，退出0（初次114.2秒）；最终增量复验通过（118.6秒，退出0），日志 `build/learning-489-windows-final.log`。产物 `build/windows/x64/runner/Release/xianyushengxi.exe`。
- `node scripts/audit_i18n_placeholders.js`：catalog 16339，missing/mismatch/missingParams均0；`node scripts/maintain_i18n_catalog.js --limit 20`：fatal均0，3505潜在未引用、417旧source为原有债务。旧helper与catalog Dart插值扫描无匹配（rg退出1）。新增key 0、退休key 0，七语言catalog/registry未修改。
- 已核对PROJECT_DOMAIN，产品范围及版本1.0.2+3不变。5份相关文档79个本地链接有效；差异检查通过。本轮发现并修正测试scope卸载导致整个AppState销毁的问题，用子页面卸载单独验证页面生命周期；不把该失败命令作为通过证据。

## 明确未验证与下一步
- 本轮测试使用临时真实结构SQLite库，不访问真实用户库。数据库重开、AppState重建、页面离开已验；独立应用进程中断/重启、孤儿lease核实、Android真机及50k真实性能均未验。
- 下一项484-C1：先明确完整版本化恢复契约和所有权恢复，再接C2继续入口与C3进程验收。不扩大B1结论，不在本轮清理历史文案/数据或迁移canonical内容。
