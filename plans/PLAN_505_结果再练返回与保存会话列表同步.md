# 计划505：结果再练返回与保存会话列表同步

- 日期：2026-11-01
- 状态：已完成（本切片；PLAN_453整体仍进行中）
- 主线：[PLAN_453](PLAN_453_学习与练习深入优化执行计划.md)

## 目标与范围
核实并修复“保存会话 → 已完成结果 → 再练 → 答题 → 返回”后继续练习列表未反映最新保存进度的问题。源码中的结果再练使用路由替换，列表仅在原路由等待结束时加载，先以真实SQLite页面回归确认缺陷。

## 步骤
1. 使用既有PracticeRecoveryHarness复现结果再练及返回后的列表/数据库不一致。
2. 使列表消费已提交练习进度，处理加载、页面销毁和分页时序；不改结果再练的路由体验、会话身份或保存协议。
3. 验证真实答题/中途退出/完成、读取失败重试及既有分页；运行相关测试、分析和Windows构建。
4. 先更新changelog，再回写本计划和PLAN_453/484，审阅并仅本地提交本轮文件。

## 风险与验证
- 进度通知可能发生在提交屏障内或已有读取期间；刷新必须串行并合并，不发全局通知，不提前发布未提交答案。
- 保留列表分页与错误恢复，避免每题在隐藏页面发起数据库扫描或刷新覆盖用户操作。
- 优先真实SQLite测试夹具；失败测试须检查数据库已提交而页面仍旧，不能把猜测作为缺陷。
- 触达AppI18n调用时执行占位符审计、维护报告、旧helper及catalog插值扫描；预计新增/退休key均0。

## 不处理项
旧版本迁移/兼容、无关重构、既有未跟踪资料、历史i18n清理、AI联网、产品范围及1.0.2+3版本变更。Android真机、系统读屏/触控、进程恢复、设备性能、50k真实样本和真实AI服务验收独立保留，不以桌面测试或构建替代。

## 实施与复现证据
- 根因已确认：PracticeRecoveryPage只在原push完成时调用_load；结果再练使用pushReplacement，等待提前完成，隐藏列表可能在新快照落盘前已读完，随后不再消费练习revision。
- 修复前实际页面回归失败：新轮次在SQLite已completed、累计3条答案回执，返回列表却找不到新session行；日志`build/learning-505-before.log`。没有将路由推测直接作为缺陷结论。
- 列表增加ValueListenableBuilder及读取起始revision，使用ModalRoute.isCurrentOf建立可见性依赖；每帧最多调度一次刷新，读取中遇到更新不把旧结果标记为最新。错误保留手动重试，不因revision连续变化自动重试。没有增加全局通知或修改持久提交发布时序。
- 新增5项回归使用真实临时SQLite、真实页面和路由；核对进度、状态、原队列、回执/事件/历史计数，并断言隐藏期间多次答题不增加列表读取、普通答题全局通知为0。另覆盖失败重试不重复写入和未答题新会话的继续入口。
- 夹具原来只等固定两轮帧/SQLite屏障；页面新增可见性刷新后，帧末还会产生一次真实读取，原pumpAndSettle会超时。夹具补一次帧末原生任务等待后，原有18项恢复页回归连同新5项通过；未缩减断言或屏蔽异常。
- 核对PROJECT_DOMAIN：仍为本地优先学习/练习，Android/Windows发行、1.0.2+3，范围未扩展，不复制新的进度入口。

## 最终验证
- `flutter test --no-pub test/practice_recovery_result_refresh_test.dart test/practice_page_recovery_test.dart test/practice_result_workflow_test.dart test/review_session_refresh_test.dart test/practice_session_preparation_test.dart test/app_state_durable_practice_test.dart --reporter expanded`：87项通过，退出码0；`build/learning-505-targeted.log`。包含既有分页、结束确认、恢复失败、实际再练和提交故障回归。
- `dart analyze lib/src/ui/pages/practice_recovery_page.dart test/practice_recovery_result_refresh_test.dart test/test_support/practice_recovery_harness.dart`：无问题。
- `dart format --output=none --set-exit-if-changed lib/src/ui/pages/practice_recovery_page.dart test/practice_recovery_result_refresh_test.dart test/test_support/practice_recovery_harness.dart`：3文件0 changed。
- `node scripts/audit_i18n_placeholders.js`：16447 keys，missing/placeholderMismatch/missingParams/missingParamKeys/dynamicParams均0；`build/learning-505-i18n-audit.log`。
- `node scripts/maintain_i18n_catalog.js --limit 20`：3519潜在未引用、417旧source、14 active/ready、blocked0、fatal0；`build/learning-505-i18n-maintenance.log`。新增key 0、退休key 0；没有清理历史债务。
- registry JSON解析通过；`rg`完成lib/test旧helper及CSV Dart插值扫描，均0命中（确认退出码1代表无匹配，非执行失败）。运行时仍读取七语言CSV，不创建平行locale JSON。
- `flutter test --no-pub --reporter expanded`：1381项通过、2项opt-in跳过，退出码0，4分20秒；`build/learning-505-full.log`。
- `$env:CARGO_BUILD_JOBS='2'; flutter build windows --release --no-pub`：Windows Release106.3秒通过，退出码0；`build/learning-505-windows-release.log`。只证明新代码Windows构建通过，不替代真机或进程验收。
- 58个当前文档范围内的本地链接有效，8个本轮文件UTF-8/LF核对及`git diff --check`通过；无产品版本、catalog实体或无关文件改动。

## 交接
changelog已先更新，随后同步本计划、PLAN_453/484和开发指南；提交只纳入本轮明确文件，不推送。后续继续今日计划/继续练习/答题/结果/错题与回顾之间的独立功能断点；本轮没有恢复旧迁移/兼容优先级，也没有启用AI联网。设备、性能、进程和真实AI服务验收保持独立待办。
