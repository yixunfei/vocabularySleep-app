# 计划507：复习待巩固状态与到期队列一致性

- 日期：2026-11-01
- 状态：已完成（本切片；PLAN_453整体仍进行中）
- 主线：[PLAN_453](PLAN_453_学习与练习深入优化执行计划.md)

## 范围与步骤
1. 用真实SQLite提交复现：Again仍保留未来nextReview时，复习预览/进度页到期统计与错题本、调度器不一致，核对到期优先排序及实际启动词单。
2. 展示层复用同一待复习判定，覆盖未答对、连续正确中断、无进度/无日期及正常到期；保持已有错题本/调度语义，不改SM-2、今日计划扣额或答案提交协议。
3. 覆盖初次答错、答对后再错、实际答题返回、成功恢复、事务失败/重试和未来/逾期的正向保护；验证practiceRevision更新及启动队列。
4. 执行相关测试、分析、i18n审计、全量及Windows构建；先更新changelog，再同步本计划及PLAN_453/484，审阅并本地提交，不推送。

## 风险与验证
- 不能把未来复习日期等同于当前稳定；必须以已提交的timesCorrect/consecutiveCorrect与nextReview共同判断。
- 不修改持久数据，不扩大“今日计划”的重复练习范围；成功前不发布新的答题状态，不恢复每题全局刷新。
- 原始词单、当前排序、题位身份及失败重试命令保持；优先实际SQLite页面回归而非仅测试新函数。
- 用户文案预计新增/退休key均0；执行规定占位符审计、维护报告及旧helper/catalog插值扫描。

## 不处理项
旧迁移/兼容、通用调度重构、独立临时词错题本收录、定时刷新机制、历史i18n债务、无关未跟踪资料及AI联网。产品范围及1.0.2+3版本保持；Android真机、系统读屏/触控、进程恢复、设备性能、50k真实样本、真实语音和AI服务验收独立记账。

## 实施与复现证据
- 两项修复前失败回归见`build/learning-507-before.log`：真实SQLite答题产生未来nextReview、consecutiveCorrect=0，learningDailySchedule明确返回1个待复习词，预览和进度页却漏计该词。不是练习revision遗漏：页面已读取新投影，但判定只看日期。
- 复用错题本现有判定，提取展示层isPracticeReviewDue：无进度、未曾答对或连续正确中断均待复习；其余按nextReview是否为空/已到期判断。预览统计/到期排序与启动闭包、进度摘要及错题本筛选/排序/标签同源，删除两份局部判定，不改调度器、算法或存储。
- 新增7项真实SQLite页面回归，分别覆盖初次Again及Good后Again的排序/启动队列、两种状态的进度摘要成功后更新且全局通知为0、真实预览→答错→结果→返回→再练答对、事务失败/原命令重试/重复提交和正常逾期/未来词顺序。
- SQLite故障注入确认失败时待复习仍为1，原命令重试后为0，重放不额外增加回执/事件/答题次数。实际往返两轮只有2条回执/2事件/2历史。原始词单和排序选择保留，继续使用practiceRevisionListenable消费提交后投影。
- 立即巩固与每日配额计划各有边界：测试确认当天已答词不会再次进入learningTodayPlan；本轮只对齐预览/错题本展示，不扩大今日计划。
- 核对PROJECT_DOMAIN：学习/练习产品范围、Android/Windows发行及1.0.2+3版本不变，PLAN_503–506实现保留。既有大型错题本文件只做本轮判定接线并减少局部重复，不混入结构拆分。

## 最终验证
- `flutter test --no-pub test/practice_due_state_workflow_test.dart test/review_session_refresh_test.dart test/practice_result_workflow_test.dart test/practice_follow_along_context_test.dart test/learning_today_plan_test.dart test/learning_scheduler_test.dart test/practice_page_recovery_test.dart --reporter expanded`：73项通过，退出码0；`build/learning-507-targeted.log`。
- `dart analyze lib/src/ui/pages/practice_support.dart lib/src/ui/pages/review_session_page.dart lib/src/ui/pages/practice_notebook_page.dart lib/src/ui/pages/practice_page.dart test/practice_due_state_workflow_test.dart`：0 error/warning，1条既有info（错题本第62行curly_braces_in_flow_control_structures），退出码0；`build/learning-507-analyze.log`。
- `dart format --output=none --set-exit-if-changed lib/src/ui/pages/practice_support.dart lib/src/ui/pages/review_session_page.dart lib/src/ui/pages/practice_notebook_page.dart lib/src/ui/pages/practice_page.dart test/practice_due_state_workflow_test.dart`：5文件0 changed。
- `node scripts/audit_i18n_placeholders.js`：16447 keys，missing/placeholderMismatch/missingParams/missingParamKeys/dynamicParams均0；`build/learning-507-i18n-audit.log`。
- `node scripts/maintain_i18n_catalog.js --limit 20`：3519潜在未引用、417旧source、14 active/ready、fatal0/blocked0；`build/learning-507-i18n-maintenance.log`。新增key 0、退休key 0，不清理历史债务。
- registry JSON解析通过；rg扫描lib/test旧helper与CSV Dart插值均0命中，已核实退出码1为无匹配，非执行失败。七语言CSV继续作为运行时文案来源，无平行locale文件变更。
- `flutter test --no-pub --reporter expanded`：1393项通过、2项opt-in跳过，退出码0，4分03秒；`build/learning-507-full.log`。
- `$env:CARGO_BUILD_JOBS='2'; flutter build windows --release --no-pub`：Windows Release112.5秒通过，退出码0；`build/learning-507-windows-release.log`。该结果不替代Android真机、系统读屏/触控、进程恢复、设备性能或真实语音/AI验收。
- 当前文档范围62个本地链接有效，10个本轮文件UTF-8/LF核对及`git diff --check`通过；无catalog实体、产品版本或无关资料变更。

## 交接
changelog已先更新，再同步本计划、PLAN_453/484及开发指南；仅提交本轮文件，不推送。后续继续真实学习流程中的独立断点，旧迁移/兼容继续暂缓，设备/进程/性能、50k真实样本及真实服务验收独立保留。未启用子代理、双模型或AI联网。
