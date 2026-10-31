# 计划504：复习预览与答题进度同步

- 日期：2026-11-01
- 状态：已完成（本切片；PLAN_453整体仍进行中）
- 主线：[PLAN_453](PLAN_453_学习与练习深入优化执行计划.md)

## 范围与步骤
1. 复现ReviewSessionPage仅监听全局通知，普通答案通过practiceRevision发布后统计/到期排序/下一轮词单未刷新的问题。
2. 沿用既有练习专用revision接线，保留当前排序选择与原词单身份，不恢复每题全局通知、不改提交协议或算法。
3. 覆盖真实SQLite提交、实际进入练习并返回、排序与下一轮启动队列；运行相关回归、全量和相称构建。
4. 更新changelog、主计划与本地提交。保留已交付PLAN_503 AI实现，不启用在线请求。

## 边界
只修复用户主流程的功能断点。旧版本迁移/兼容不在范围；不删除现有安全保护，不清理未跟踪资料，不改产品范围/版本。保持本轮入口读取同一源词单，不自动替换为当前词书或重建会话。若触达AppI18n调用执行既定文案审计，新增/退休预计0。

## 实施与风险控制
- 根因：PLAN_500移除无变化任务投影的全局通知后，ReviewSessionPage未像练习首页/错题/回顾页一样订阅练习revision。复现时全局监听计数为0，SQLite答案成功但预览已跟踪仍为0；实际完成一轮返回也同样失败。
- 使用ValueListenableBuilder包装原页面内容，保持原排序状态及源词单。成功提交发布后更新统计、两种优先排序和下一轮启动闭包；不在返回时补发全局通知。
- 新增4项真实SQLite回归，包括保存失败不提前更新、移除测试故障后原命令重试成功、重复提交只有一条回执。测试隔离临时数据库并模拟安全存储，不访问真实凭据。
- 核对PROJECT_DOMAIN：产品范围、发行平台与版本未变；已有AI实现保留。Android设备、系统读屏/触控、50k真实样本、其他性能及真实AI服务验收仍独立待办。

## 最终验证
- 修复前2条回归失败：`build/learning-504-before.log`；修复后原2条通过，最终扩展为4条。
- `flutter test --no-pub test/review_session_refresh_test.dart test/practice_result_workflow_test.dart test/practice_page_recovery_test.dart test/app_state_durable_practice_test.dart --reporter expanded`：66项通过，退出码0；`build/learning-504-targeted.log`。
- `dart analyze lib/src/ui/pages/review_session_page.dart test/review_session_refresh_test.dart`：无问题。
- `dart format --output=none --set-exit-if-changed lib/src/ui/pages/review_session_page.dart test/review_session_refresh_test.dart`：2文件0 changed。
- `node scripts/audit_i18n_placeholders.js`：16447 keys，missing/placeholderMismatch/missingParams/missingParamKeys/dynamicParams均0；新增key 0、退休key 0。
- `node scripts/maintain_i18n_catalog.js --limit 20`：3519潜在未引用、417旧source、14 active/ready、blocked0、fatal0；均为既有债务，不做退休清理。
- registry JSON解析通过；Python等价扫描lib/test旧helper与CSV Dart插值均0命中。当前运行时使用七语言CSV，无独立locale JSON，本轮不改文案资源。
- `flutter test --no-pub --reporter expanded`：1376项通过、2项opt-in跳过，退出码0（4分22秒）；日志`build/learning-504-full.log`。
- `$env:CARGO_BUILD_JOBS='2'; flutter build windows --release --no-pub`：122.7秒通过，退出码0；日志`build/learning-504-windows-release.log`。这只证明Windows构建通过，不代表Android真机验收。
- 76个本地文档链接有效、UTF-8/LF核对及`git diff --check`通过。新回归与原有相关回归同时纳入全量验证；没有沿用上轮测试数。

## 交接
本轮功能修复完成，changelog已先更新，PLAN_453/484及开发指南同步。提交仅包含本切片7个文件，本地提交不推送；已有未跟踪词库/脚本保持原样。后续继续真实学习流程的独立功能缺陷，设备/性能/真实AI服务验收仍单列，旧版本迁移和兼容继续暂缓。
