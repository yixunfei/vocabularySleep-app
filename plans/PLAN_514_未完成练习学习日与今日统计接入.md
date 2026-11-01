# 计划514：未完成练习学习日与今日统计接入

- 日期：2026-11-01
- 状态：已完成（本轮已复现功能缺口；PLAN_453整体仍进行中）
- 负责人：Codex
- 主线：[PLAN_453](PLAN_453_学习与练习深入优化执行计划.md)
- 前置：[PLAN_513](PLAN_513_目标建议计划设置与七日预览.md)
- 本地分支：`zn/learning-activity-20261101`

## 功能缺口与目标
当前学习报告用完成会话历史推导连续学习和今日已练量：已确认保存的未完成会话不计入学习日，跨日完成又可能将整轮题量归入完成当天。用户分几天续练或练一部分后结束，会看到与已提交答案不一致的学习习惯统计。

用既有practice_daily_totals每日事务台账补齐只读报告输入，统计已成功提交的答题次数和连续自然日；报告/目标卡仍保留全局学习习惯口径，与同词书掌握/到期/词道范围分开。不新增持久字段、不迁移、不改SM-2或提交协议。

## 步骤
1. 用真实SQLite及页面建立未完成会话、跨日、结束/重启、失败/重试/重放的失败回归。
2. 只读查询既有每日台账，以冻结的本地date_key计日；今天无答案时允许从昨天延续，未来记录不增加当前连续天数。保持首次未建台账时的既有完成会话报告，不凭空重建历史数据。
3. 学习全局及目标范围报告共享同一已提交活动摘要，局部revision刷新；验证临时词、跨书、长连续区间、无写入/无全局通知与日期保护。
4. 运行相关及全量测试、目标分析/格式、i18n专项、Windows Release和正式入口Android Debug构建；先更新changelog，再同步本计划、PLAN_453/484与开发指南。审阅并本地提交，不推送。

## 风险及边界
- 每日台账和完成历史可能描述同一答案，不能相加；已存在台账日以其真实数量为准，保留尚无台账日的既有历史，不把未提交/回滚尝试计入。
- 查询为只读，不在报告getter内初始化模块schema，不扫描全部答题payload或词库。连续日只需日期主键范围，返回小摘要，不将整表装入AppState。
- 冻结date_key是提交时自然日，不重解释重试时区；本轮不重构时间系统、不恢复旧迁移/兼容优先级。
- 新增/退休i18n key均0，专项审计通过。产品范围与1.0.2+3保持，AI在线默认关闭。
- Android精确故障/真机读屏触控/语音、设备性能、50k真实样本及真实AI服务独立待验；原未跟踪资料、缓存、旧APK与其他项目保留。

## 实施与复现证据
- `build/learning-514-before.log`记录9项修复前行为断言失败：目标卡连续日0、已提交部分练习今日0、跨日/已结束会话遗漏、重试成功仍未计入等。首次带管道字符的Flutter bat名称筛选命令未运行成功，已改为整文件重跑；该命令不作为复现或通过证据。
- 新增LearningActivitySummary只读模型；数据库只读查询已存在的practice_daily_totals，以日期主键递归匹配连续自然日，返回今日次数/连续天数两个整数，不读取答案payload或全库词条。没有模块表时不初始化schema；历史只填未覆盖的日，不与同日台账相加，0答题日和未来记录不延长当前连续天数。
- AppState将同一时刻的活动摘要交给既有纯进度服务；全局/当前完整词书/目标报告共享习惯口径，词道/掌握/到期范围和局部revision沿用。新逻辑放在查询/仓库及小模型，AppState仅编排，无新增持久状态、后台任务、网络依赖或可见文案。
- 11项真实SQLite回归已通过：实际目标页部分提交后刷新且全局通知0；跨日3题分别计1+2、不归并为完成日3题；结束后重开保持；事务回滚0、原命令重试/重放1；临时词无词级事件仍计学习日；跨书习惯全局而目标词数独立；首次只读不建表；旧历史与日台账不重复；3000连续日；未来/0答题日/间断；备份恢复从2回到1。使用独立临时数据库，不访问用户库。

## 已完成验证
- `flutter test --no-pub test/learning_activity_workflow_test.dart test/learning_progress_service_test.dart test/app_state_learning_derived_test.dart test/app_state_durable_practice_test.dart test/practice_session_recovery_test.dart test/learning_goal_management_workflow_test.dart test/learning_plan_settings_workflow_test.dart test/learning_forecast_refresh_test.dart --reporter expanded`：87项通过，退出0；`build/learning-514-targeted.log`。
- 8个触达Dart文件`dart analyze`：0 error/warning、5条AppState既有prefer_initializing_formals info；`build/learning-514-analyze.log`。新测试早期1条引号info已修复，最终无新增分析问题；8文件format检查0 changed。
- `node scripts/audit_i18n_placeholders.js`：16478 key，missing/placeholderMismatch/missingParams/missingParamKeys/dynamicParams均0；`build/learning-514-i18n-audit.log`。
- `node scripts/maintain_i18n_catalog.js --limit 20`：3520潜在未引用、417旧source、15 active/ready、fatal0/blocked0；`build/learning-514-i18n-maintenance.log`。新增0/退休0，catalog/registry不变；不清理历史债务。
- 旧helper及CSV Dart插值rg扫描0匹配，区分退出1无匹配与执行失败；未引入额外locale文件或Web持久能力，Web存储适配仅返回无原生日台账摘要。
- `flutter test --no-pub --reporter expanded`：1497项通过、2项opt-in跳过，退出0，4分21秒；`build/learning-514-full.log`。
- 原正式513 APK已保存至`build/recovery-514-before/app-debug-before.apk`，复制前后SHA-256均为`544f3c5eaadf640fd48a2700e20bf7770a6be6c6566397999cdeaccfe06f245d`；未清理旧缓存或其他项目。
- `$env:CARGO_BUILD_JOBS='2'; flutter build windows --release --no-pub`：Windows Release101.1秒通过，退出0；`build/learning-514-windows-release.log`。
- 复用`scripts/tooling-env.ps1`及`android-native-env.ps1`的Invoke-ProjectAndroidNativeBuild，执行`flutter build apk --debug --no-pub --target-platform android-arm64 -t lib/main.dart`：91.0秒通过，退出0；`build/learning-514-android-arm64-debug.log`。未启动模拟器或修改其他项目，不以构建替代真机/进程/性能验收。
- `aapt dump badging`与`python build/verify_learning_514_apk.py`核对通过：版本1.0.2+3、SDK24/36，Flutter/FJS ARM64 ELF e_machine=183，kernel含LearningActivitySummary和新源码标记且不含集成测试/本轮测试入口，七语言catalog与源码字节相同。Debug仍含三个ABI，不当作单ABI发行包。证据为`build/learning-514-production-apk.json`及`learning-514-apk-badging.log`；新APK SHA-256为`49c76d740ad560244fdd8edc284d72afbeaf33b1acadb6c16b3c18e26ccafecc`，旧513 APK哈希再次核对保持。
- 核对PROJECT_DOMAIN：本轮仅修正学习报告口径，产品领域/平台/版本不变；3000日为合成连续性夹具，不属于真实词库或性能采样。新模型11行，查询文件92行，仓库128行、进度服务237行；新函数均在100行内，AppState只增小量编排。
- 最终16个提交文件精确核对，UTF-8/LF与工作区/暂存区`git diff --check`通过；7份相关计划/指南/模块/领域/本机文档129个本地链接有效。原未跟踪路径集合与开工时一致，catalog/registry/退休清单与HEAD字节完全相同；产物与日志保留build内，不入提交。

## 交接
本轮已复现的统计缺口已修复并完成自动化/构建验收；先回写changelog，再同步本计划、PLAN_453/484、开发指南、模块/领域与本机产物记录。只提交本轮明确文件，不推送；原资料、旧缓存和APK保留。后续继续独立功能问题复现或外部验收，旧迁移/兼容继续暂缓，AI在线默认关闭，PLAN_453不标整体完成。
