# 计划508：学习目标编辑保留截止时间

- 日期：2026-11-01
- 状态：已完成（本切片；PLAN_453整体仍进行中）
- 主线：[PLAN_453](PLAN_453_学习与练习深入优化执行计划.md)

## 范围与步骤
1. 用真实SQLite目标，复现首页/进度页编辑目标时，仅修改词数或配额也会重算并提前原截止时间的问题。
2. 向导按现有自然日口径初始化天数，期限未变且原目标尚未到期时保留原始deadline；用户修改期限、新建或续期保持明确行为。不改目标模型/存储格式、调度、答题或旧兼容。
3. 验证两个入口、重复编辑、返回上一步/取消、显式改期限、新建与已过期目标；核对SQLite中保存的截止时间、创建时间、范围及复习上限。
4. 执行相称测试、分析、i18n审计、全量及Windows构建；先更新changelog，再同步本计划和PLAN_453/484，审阅并本地提交，不推送。

## 风险与验证
- remaining Duration.inDays向下取整会吞掉不足一天的剩余时长，保存时now又会变化。需区分用户是否改变了展示期限，不能每次都从保存时刻重算。
- 期限过期后不能保留过去时间却呈现“还有1天”；新建/显式改期限沿用既有保存语义。
- 仅修复目标编辑数据，保留scopeWordbookId、dailyReviewLimit及createdAt；不扩展目标范围选择或输入校验规则。
- 复用既有七语言文案，新增/退休key预计0；执行规定占位符审计、维护报告及旧helper/catalog插值扫描。

## 不处理项
旧迁移/兼容、全局目标报告范围、通用日期/时区算法重构、无关未跟踪资料、历史i18n债务或AI联网。产品范围及1.0.2+3版本保持；真机/系统读屏触控/进程/性能、50k真实样本及真实语音/AI服务验收独立保留。

## 实施与复现证据
- 修复前两个入口均失败，见`build/learning-508-before.log`：原SQLite截止时间为11月22日07点，单改配额/词数后保存为11月21日08点，提前约23小时。此为隔离测试目标，不触碰真实用户数据。
- 根因是向导使用deadline.difference(now).inDays向下取整，再在保存时执行now.add(days)。现复用LearningGoal.remainingDays的自然日口径，记录初始展示天数；天数未变且deadline仍在未来时保留原始时间，否则沿用所选天数的保存行为。
- 新增7项真实SQLite页面回归：首页只改配额、进度页只改词数、重复编辑及期限改动后还原、返回上一步/取消、显式改期限、过期目标续期和新建。通过独立SettingsService读取SQLite，核对deadline/createdAt/scopeWordbookId/dailyReviewLimit及AppState一致，避免只测向导返回对象。
- 运行时仅改向导，不改目标模型、存储格式、学习进度口径、调度或答题事务，不新增持久字段和文案key。过期目标按显示的1天续期，新目标保留30天默认值；用户明确变更天数仍生效。
- 核对PROJECT_DOMAIN：学习/练习产品范围、Android/Windows发行及1.0.2+3版本不变，PLAN_503–507已有能力保留。

## 最终验证
- `flutter test --no-pub test/learning_goal_edit_workflow_test.dart test/practice_learning_goal_card_test.dart test/app_state_learning_goal_test.dart test/learning_goal_test.dart test/learning_today_plan_test.dart test/practice_result_workflow_test.dart --reporter expanded`：63项通过，退出码0；`build/learning-508-targeted.log`。
- `dart analyze lib/src/ui/pages/learning_goal_setup_sheet.dart test/learning_goal_edit_workflow_test.dart`：无问题，退出码0；`build/learning-508-analyze.log`。
- `dart format --output=none --set-exit-if-changed lib/src/ui/pages/learning_goal_setup_sheet.dart test/learning_goal_edit_workflow_test.dart`：2文件0 changed。
- `node scripts/audit_i18n_placeholders.js`：16447 keys，missing/placeholderMismatch/missingParams/missingParamKeys/dynamicParams均0；`build/learning-508-i18n-audit.log`。
- `node scripts/maintain_i18n_catalog.js --limit 20`：3519潜在未引用、417旧source、14 active/ready、fatal0/blocked0；`build/learning-508-i18n-maintenance.log`。新增key 0、退休key 0，不清理历史债务。
- registry JSON解析通过；rg扫描lib/test旧helper与CSV Dart插值均0命中，已区分退出码1无匹配和执行失败；七语言CSV仍为运行时文案来源，无平行locale文件变更。
- `flutter test --no-pub --reporter expanded`：1400项通过、2项opt-in跳过，退出码0，4分09秒；`build/learning-508-full.log`。
- `$env:CARGO_BUILD_JOBS='2'; flutter build windows --release --no-pub`：Windows Release117.3秒通过，退出码0；`build/learning-508-windows-release.log`。不以构建替代真机、系统读屏/触控、进程恢复、设备性能、真实语音或AI服务验收。
- 当前文档范围64个本地链接有效，7个本轮文件UTF-8/LF核对及`git diff --check`通过；无catalog实体、产品版本或无关资料变更。

## 交接
changelog已先更新，再同步本计划、PLAN_453/484和开发指南；仅提交本轮明确文件，不推送。后续继续真实学习主流程的独立断点，旧迁移/兼容继续暂缓，外部验收独立保留。未启用子代理、双模型或AI联网，既有未跟踪资料不清理。
