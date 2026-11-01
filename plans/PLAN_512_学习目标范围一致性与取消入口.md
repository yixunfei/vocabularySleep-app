# 计划512：学习目标范围一致性与取消入口

- 日期：2026-11-01
- 状态：已完成（本切片；PLAN_453整体仍进行中）
- 主线：[PLAN_453](PLAN_453_学习与练习深入优化执行计划.md)
- 授权：继续处理已核对的两项高优先级功能缺口。

## 目标与实施步骤
1. 用真实SQLite和实际首页/进度页固定失败回归：跨词书进度混入目标、取消目标入口缺失。
2. 保留全局报告原口径，新增与今日计划同范围的只读目标报告：未绑定目标跟随当前完整已加载词书；固定目标只在对应词书可用时展示统计，跨书/缺失/未加载显式提示，不能用全局数据或假0代替。范围及加载约束在界面可读。
3. 在首页及进度页补取消目标与确认，明确取消后恢复默认配额、保留学习记录和保存会话。确认后核实目标/模块/状态，防止陈旧操作清除新目标。目标写入先持久化成功再发布，失败保留原目标并可重试。
4. 补切书/搜索/已提交答题/保存失败与重放、空词书或目标词书删除、取消/确认/重启及七语言窄屏/键盘回归。保留PLAN_508/509目标期限、元数据和输入校验。
5. 执行目标/全量回归、目标分析、格式、i18n专项和Windows构建；先更新changelog，再同步本计划及PLAN_453/484、开发指南；审阅后仅本地提交本轮文件，不推送。

## 设计判断与边界
- scopeWordbookId为null沿用“跟随当前词书”，不在保存时偷偷绑定；固定目标跨书时先提示切回，不新增整库查询、后台加载或第二套统计系统。词道/到期/掌握数只取该词书，连续学习天数仍为全局学习习惯指标并说明。
- 全局learningProgressReport保留，不更改SM-2、题型、调度配额、答题事务、所有权或恢复协议。取消目标只清理settings中的目标，不删除会话、记忆进度、事件、任务或错题。
- 共享目标操作处理保存/清除错误与异步确认边界；不在多个页面复制处理，不把大段逻辑堆入AppState/练习首页。
- 所有新增可见文案七语言CSV及registry同步，append-only，不创建无运行时消费者的平行locale文件；记录实际新增/退休key及维护结果。

## 风险与验证
- 当前词书、固定目标和全局报告不能混用；搜索只影响可见列表，不能缩小目标范围。重复ID按唯一词计数，删除/未加载范围不得展示其他书进度。
- 提交成功后revision刷新，失败/重放不得假增目标进度；取消或失败不能改动原截止时间及历史记录。取消确认期间若目标已变化，拒绝陈旧确认。
- 空词书/已删除范围仍须可管理现有目标；确认对话框在375dp、横屏、2倍字体与软键盘下可操作，关键动作至少48dp。

## 不处理项
中优先级的目标推荐量/可达成提醒、完整计划设置和七日预测界面；旧迁移/兼容、Android精确事务故障/ARM64真机/读屏触控/语音、设备性能、50k真实样本及真实AI服务验收独立保留。产品范围及1.0.2+3版本保持，AI在线默认关闭，原未跟踪资料保留。

## 实施与复现证据
- `build/learning-512-before.log`记录4项修复前失败：当前词书混入已跟踪跨书掌握数；固定目标切书后仍显示进度；首页/进度两处无取消入口。夹具编译与原生异步等待问题先修正后重新运行，该日志为实际页面行为断言，不以超时或编译失败作为产品证据。
- 新增learningGoalProgressReport，只使用当前完整已加载词书的唯一正数ID；固定目标不匹配或范围未加载返回不可用。全局报告保持原并集语义；搜索不改变目标范围，范围缺失/切书/加载状态独立展示，复用既有词书选择器切回目标。未新增数据库查询或持久字段。
- PracticeLearningGoalSection集中连接状态与展示；共享编辑/取消操作检查页面、模块、busy/import和原目标身份。保存/清除先写settings成功再发布，SQLite失败保留缓存/原期限并提示重试；取消确认说明默认配额及记录保留。
- 目标词书删除或当前词书为空时，现有目标管理仍可进入。取消只清理learning_goal_v1，回读目标并比较progress、word_memory_events、会话、队列、回执、恢复快照和outbox；模拟AppState重建后仍无目标，已有数据一致。默认新词配额从1恢复为10通过真实队列验证。
- 新增12项真实SQLite工作流与14项七语言横竖屏/2倍字体/180dp键盘布局。涵盖同拼写不同词书、全书范围/搜索、实际选书、答题失败/原命令重试/重放、未加载→自动加载、取消/确认/重启、保存及清除失败、陈旧确认、模块禁用及空词书/删除范围。
- 布局回归发现西班牙语横屏键盘下AlertDialog固定操作区溢出33px；取消确认改为包含标题、说明及操作的整框滚动Dialog，保持48dp动作与焦点对话框。14组纠错后通过，不将模拟布局当成真机读屏/触控证据。
- 核对PROJECT_DOMAIN，学习/练习范围及Android/Windows发行、1.0.2+3不变。新增展示/操作文件各小于150行；既有AppState仅新增只读getter并调整目标写入发布顺序，不在本切片机械拆解历史大文件。

## 已完成验证
- `flutter test --no-pub test/learning_goal_management_workflow_test.dart test/learning_goal_management_accessibility_test.dart test/learning_goal_edit_workflow_test.dart test/learning_goal_input_workflow_test.dart test/learning_goal_input_accessibility_test.dart test/app_state_learning_goal_test.dart test/learning_today_plan_test.dart test/practice_learning_goal_card_test.dart test/app_state_learning_derived_test.dart test/practice_due_state_workflow_test.dart --reporter expanded`：89项通过，退出0；`build/learning-512-targeted.log`。
- 11个触达Dart文件`dart analyze`：0 error/warning、35条既有info；`build/learning-512-analyze.log`。`dart format --output=none --set-exit-if-changed`为11文件0 changed。
- `node scripts/audit_i18n_placeholders.js`：16459 key，missing/placeholderMismatch/missingParams/missingParamKeys/dynamicParams均0；`build/learning-512-i18n-audit.log`。
- `node scripts/maintain_i18n_catalog.js --limit 20`：3520潜在未引用/417旧source/15 active且ready、fatal0/blocked0；`build/learning-512-i18n-maintenance.log`。新增11/软退休1，旧streak_label保留实体待定期清理；较上一轮增加的未引用仅为该软退休项，历史债务不清理。
- CSV/registry/retirement JSON与HEAD逐项比较通过：仅追加11个七语言key及registry entries、1条软退休意图，所有已有翻译与审计元数据保持。lib/test旧helper与CSV Dart插值rg扫描0命中，区分退出1无匹配和执行失败。
- `flutter test --no-pub --reporter expanded`：1449项通过、2项opt-in跳过，退出0，4分30秒；`build/learning-512-full.log`。
- `$env:CARGO_BUILD_JOBS='2'; flutter build windows --release --no-pub`：Windows Release100.7秒通过，退出0；`build/learning-512-windows-release.log`。
- 复用`scripts/tooling-env.ps1`及`android-native-env.ps1`的Invoke-ProjectAndroidNativeBuild包装，执行`flutter build apk --debug --no-pub --target-platform android-arm64 -t lib/main.dart`：63.0秒通过，退出0；`build/learning-512-android-arm64-debug.log`。未清缓存或启动/修改模拟器，本轮没有追加Android进程/读屏/触控验收。
- ZIP/ELF/kernel/七语言CSV及aapt检查通过：ARM64 libflutter/libfjs均e_machine=183，kernel包含新取消确认代码且无集成测试入口，11个新增key已打包，版本1.0.2+3、SDK24/36；Debug包实际仍含arm64-v8a/armeabi-v7a/x86_64，不宣称单ABI发行包。`build/learning-512-production-apk.json`及`learning-512-apk-badging.log`保留明细，新APK SHA-256为`5311638749cf1fa82245cdebf348e20fc934b0b0891f46978e1de1afbc680449`。
- 原510/511正式APK已保留至`build/recovery-512-before/app-debug-before.apk`，旧哈希仍为e3025ba47fb0e7f45abd59381e8ae78684c62193d0d76fd3e612275ee03f843a；旧缓存、原始证据、其他项目及未跟踪资料保持。
- 本轮20个提交文件UTF-8/LF、99个本地文档链接及工作区/暂存区`git diff --check`通过；不包含APK、原始测试库、临时日志或无关未跟踪资料。

## 交接
两项高优先级功能已完成；先更新changelog，再同步本计划和PLAN_453/484、开发指南及本机产物说明。仅提交本轮明确文件，不推送；中优先级目标推荐/计划设置/七日预览及独立外部验收继续记账，PLAN_453不标整体完成。
