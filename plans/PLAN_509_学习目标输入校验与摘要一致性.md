# 计划509：学习目标输入校验与摘要一致性

- 日期：2026-11-01
- 状态：已完成（本切片；PLAN_453整体仍进行中）
- 主线：[PLAN_453](PLAN_453_学习与练习深入优化执行计划.md)

## 目标与范围
学习目标向导当前对空值/非整数沿用旧值，对越界数字静默截断；用户输入、摘要和最终保存值可能不同。每日配额修改也未立即刷新摘要。本切片让用户确认的合法输入与实际持久目标保持一致，保留PLAN_508期限编辑边界。

## 步骤
1. 用真实SQLite与首页/进度页两个入口建立失败回归，覆盖三个字段的空值、非整数、越界，以及配额摘要更新。
2. 复用Flutter表单校验，在下一步/保存前校验当前字段；非法输入显示本地化范围提示并留在当前步骤，不静默截断、不保存旧值。合法输入按原有范围保存，摘要同步更新。
3. 验证纠错、上下界、上一步、取消和今日队列；保留既有目标期限、创建时间、词书范围及复习上限。
4. 执行目标/全量回归、分析、格式、i18n专项、Windows构建及差异审查；先更新changelog，再同步本计划、PLAN_453/484及开发指南，本地提交不推送。

## 风险与验证
- 字段内部状态与向导草稿必须同源；表单跨步不能串用旧错误或旧文本，错误后修正应可正常推进。
- 合法值范围沿用当前向导：词数10–100000、期限1–3650天、每日新词1–500。不修改模型/调度规则，不扩展范围选择。
- 错误消息须七语言同步、可换行，375dp/横屏软键盘及大字体下可滚动到操作区。新增key 1、退休0；catalog为七语言CSV运行时来源，无平行locale JSON。
- SQLite回读核对目标与AppState；非法推进/保存和取消不能改变原目标或练习事件，合法配额须影响今日新词队列。

## 不处理项
旧版本迁移/兼容、全局报告范围、日期/时区重构、SM-2或答题事务、无关未跟踪资料及历史i18n债务。产品范围和1.0.2+3版本保持，AI在线默认关闭；Android设备/系统读屏触控/进程/性能、50k真实样本及真实语音/AI服务独立待验。

## 实施与复现证据
- `build/learning-509-before.log`记录修复前8项失败：首页/进度页三个字段清空后仍可推进或保存，修改配额摘要不更新，越界配额被截断后保存关闭。失败均为预期行为断言，非编译或环境故障。
- 向导持有三个输入控制器，跨步保留真实草稿；用Form/TextFormField在下一步或保存前校验十进制整数及既有范围，不再保存旧值或静默clamp。错误允许换行，返回/取消仍可操作；合法配额立即更新摘要，非法配额隐藏旧摘要。
- 运行时只改向导；新建、明确改期限、过期续期与期限不变时保留原始deadline的PLAN_508规则保持。创建时间、词书范围、复习上限及存储格式不变。
- 新增9项真实SQLite工作流回归：两个入口×三个字段，逐项校验8类非法输入、上下界纠错、原目标/练习事件未写、目标回读和今日队列；另含实时摘要/往返、非法草稿返回取消与新建目标。新增14项布局回归覆盖七语言×横竖屏，软键盘180dp、2倍字体、三字段错误→纠正→保存及48dp操作可达。
- `PROJECT_DOMAIN.md`已核对，现有学习/练习产品范围、Android/Windows发行及1.0.2+3版本保持；不新增功能域。未引入依赖，复用Flutter既有表单组件；DESIGN.md仅适用于Web，本切片不改变设计基线。

## 已完成验证
- `flutter test --no-pub test/learning_goal_input_workflow_test.dart test/learning_goal_input_accessibility_test.dart test/learning_goal_edit_workflow_test.dart test/practice_learning_goal_card_test.dart test/app_state_learning_goal_test.dart test/learning_goal_test.dart test/learning_today_plan_test.dart test/practice_result_workflow_test.dart --reporter expanded`：86项通过，退出码0；`build/learning-509-targeted.log`。
- `dart analyze lib/src/ui/pages/learning_goal_setup_sheet.dart test/learning_goal_input_workflow_test.dart test/learning_goal_input_accessibility_test.dart`：无问题，退出码0；`build/learning-509-analyze.log`。
- `dart format --output=none --set-exit-if-changed lib/src/ui/pages/learning_goal_setup_sheet.dart test/learning_goal_input_workflow_test.dart test/learning_goal_input_accessibility_test.dart`：3文件0 changed。
- `node scripts/audit_i18n_placeholders.js`：16448 keys，missing/placeholderMismatch/missingParams/missingParamKeys/dynamicParams均0；`build/learning-509-i18n-audit.log`。
- `node scripts/maintain_i18n_catalog.js --limit 20`：3519潜在未引用、417旧source、14 active/ready、fatal0/blocked0；`build/learning-509-i18n-maintenance.log`。新增key 1、退休key 0；不处理历史债务。
- registry JSON解析、与HEAD逐项比较通过：CSV仅追加七语言1 key，registry仅追加1条，所有已有翻译/entry/元数据保持。旧helper及CSV Dart插值rg扫描0命中，按退出码1确认无匹配，非失败命令。
- `flutter test --no-pub --reporter expanded`：1423项通过、2项opt-in跳过，退出码0，4分44秒；`build/learning-509-full.log`。
- `$env:CARGO_BUILD_JOBS='2'; flutter build windows --release --no-pub`：Windows Release140.0秒通过，退出码0；`build/learning-509-windows-release.log`。不以构建替代Android设备、系统读屏/触控、进程恢复、设备性能或真实服务验收。
- 本轮4份计划/指南共86个本地文档链接有效；10个提交文件UTF-8/LF和`git diff --check`通过。catalog纯追加、运行时向导251行，各函数在规模约束内；无产品版本、依赖或无关资料变更。

## 交接
本切片已验收；先回写changelog，再同步本计划及PLAN_453/484、开发指南。仅提交本轮10个文件，不推送，保留既有未跟踪资料。下一步继续真实学习主流程的独立功能断点；旧迁移/兼容暂缓，外部设备/性能/真实服务验收独立保留，PLAN_453不标整体完成。
