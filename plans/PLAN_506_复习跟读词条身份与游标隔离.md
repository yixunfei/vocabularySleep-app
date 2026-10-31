# 计划506：复习跟读词条身份与游标隔离

- 日期：2026-11-01
- 状态：已完成（本切片；PLAN_453整体仍进行中）
- 主线：[PLAN_453](PLAN_453_学习与练习深入优化执行计划.md)

## 范围与步骤
1. 使用真实SQLite中的两本词书和同拼写、不同身份/释义词条，复现复习预览跟读误用当前词书词条的问题，核对错题本入口对学习游标的影响。
2. 跟读入口只读解析所选词条，严格校验身份并保留原快照；复用现有wordDetailsForEntry，不切换学习/播放游标，不改通用选词、判题、记录与ASR实现。
3. 覆盖两种入口、同书/跨书同词、临时词和返回；校验真实数据库事件/答案不因打开跟读增加，执行相关测试、分析、全量及Windows构建。
4. 先更新changelog，再同步本计划、PLAN_453/484与开发指南；审阅差异，仅本地提交本轮文件。

## 风险与验证
- 当前selectWordEntry的同拼写回退可能把目标换成其他词条；本轮不改该通用路径，避免影响播放/旧记录边界。
- 只读hydrate结果仍需校验sameEntryAs，不能用当前词条兜底。缺失或临时词保留预览原快照。
- 先运行失败回归，必须同时检查原词条身份/释义及学习游标，不能只断言FollowAlongPage存在。
- 用户可见文案不新增；执行规定i18n审计/维护及旧helper/插值扫描，预计新增/退休key均0。

## 不处理项
旧版本迁移/兼容、通用选词重构、音频/ASR算法、自动录音或联网、AI扩展、历史i18n债务和无关未跟踪资料。产品范围及1.0.2+3版本保持；Android真机、系统读屏/触控、进程恢复、设备性能、50k真实样本、真实语音硬件和AI服务验收独立记账。

## 实施与证据
- 两项修复前失败回归见`build/learning-506-before.log`：复习预览将原词条ID 1换成当前词书的同拼写ID 4；错题本虽然保留目标，却把学习游标从ID 3移到ID 4。断言已实际进入FollowAlongPage，并检查真实词条身份而非只检查页面存在。
- 根因是两处跟读调用selectWordEntry；其通用路径包含同拼写回退。预览随后无身份校验地使用currentWord。改为现有只读wordDetailsForEntry，并以sameEntryAs校验详情结果，失败保留原快照；未修改通用路径或增加兼容层。
- 新增5项回归使用两本临时SQLite词书、真实页面/路由；两种入口均覆盖跨书同拼写/不同释义及同书词，预览另测独立临时词。验证进入及返回时学习游标、当前词书、答案回执/记忆事件/答题计数不变，返回列表仍含原词。
- 预览只读流程可能尚未初始化练习账本，回执计数先核实sqlite_master；不为测试无条件创建schema。独立临时词（wordbookId=0）的错题本收录不在本轮范围，现有dashboard读取会排除此类跟踪条目，本轮只验证其可达的预览入口。
- 核对PROJECT_DOMAIN：产品范围、发行平台、1.0.2+3版本均未变化；PLAN_503–505已有能力保留。

## 最终验证
- `flutter test --no-pub test/practice_follow_along_context_test.dart test/review_session_refresh_test.dart test/practice_result_workflow_test.dart test/practice_recovery_result_refresh_test.dart test/practice_page_recovery_test.dart --reporter expanded`：53项通过，退出码0；`build/learning-506-targeted.log`。
- `dart analyze lib/src/ui/pages/review_session_page.dart lib/src/ui/pages/practice_notebook_page.dart lib/src/ui/pages/practice_notebook_page_actions.dart test/practice_follow_along_context_test.dart`：0 error/warning、1条既有info（notebook第62行的curly_braces_in_flow_control_structures）；退出码0，日志`build/learning-506-analyze.log`。未修改该历史格式项。
- `dart format --output=none --set-exit-if-changed lib/src/ui/pages/review_session_page.dart lib/src/ui/pages/practice_notebook_page_actions.dart test/practice_follow_along_context_test.dart`：3文件0 changed。
- `node scripts/audit_i18n_placeholders.js`：16447 keys，missing/placeholderMismatch/missingParams/missingParamKeys/dynamicParams均0；`build/learning-506-i18n-audit.log`。
- `node scripts/maintain_i18n_catalog.js --limit 20`：3519潜在未引用、417旧source、14 active/ready、blocked0、fatal0；`build/learning-506-i18n-maintenance.log`。新增key 0、退休key 0，未清理历史债务。
- registry JSON可解析；rg扫描lib/test旧helper与CSV Dart插值均0命中，已区分退出码1无匹配与执行失败。七语言CSV仍为运行时文案来源，无平行locale文件变更。
- `flutter test --no-pub --reporter expanded`：1386项通过、2项opt-in跳过，退出码0，4分34秒；`build/learning-506-full.log`。
- `$env:CARGO_BUILD_JOBS='2'; flutter build windows --release --no-pub`：Windows Release141.3秒通过，退出码0；`build/learning-506-windows-release.log`。此为构建证据，实际语音硬件及Android验收仍待。
- 当前文档范围60个本地链接有效，8个本轮文件UTF-8/LF核对与`git diff --check`通过；未修改catalog实体、产品版本或无关资料。

## 交接
changelog已先更新，再回写本计划、PLAN_453/484和开发指南；仅提交本轮文件，不推送。后续继续真实学习闭环的独立功能断点，不恢复迁移/兼容优先级，不启用子代理、双模型或AI联网。设备/进程/性能、真实语音和真实AI服务验收保持独立待办。
