# 计划513：目标建议、计划设置与七日预览

- 日期：2026-11-01
- 状态：已完成（本轮已登记功能清单；PLAN_453整体验收仍进行中）
- 负责人：Codex
- 本地分支：`zn/learning-plan-completion-20261101`
- 主线：[PLAN_453](PLAN_453_学习与练习深入优化执行计划.md)
- 前置：[PLAN_512](PLAN_512_学习目标范围一致性与取消入口.md)

## 目标
按用户“继续处理完成功能性缺口”的授权，补齐当前已登记的三项中优先级功能：目标用量建议/可达成提示、完整计划设置、七日预览。保留三步目标流程、原期限及安全保存/取消规则；旧迁移和兼容继续暂缓。

## 设计与边界
- 建议是基于剩余目标词数、自然日和当前词书掌握数的配额估算，明确不是掌握保证。提示库存不足、截止日已到、配额偏低和范围不可用；建议只经用户主动采纳，不自动改队列或SM-2。
- 第三步提供可折叠计划设置：每日复习上限（0不限）、是否安排新词、目标跟随当前词书或绑定指定词书。保持原默认值；未打开/未修改的设置原样保存。无效输入不能绕过折叠状态保存，缺失词书不得静默改绑。
- 建议及七日预览只使用当前完整已加载词书。固定目标跨书/未加载/删除时明确不可用，不展示其他词书进度，不额外加载整书或查询全库。
- 七日预览展示当前进度中今天（含积压）至第6天的已排定到期量，说明不含未来回答/新词影响、不按每日上限截断；今日实际启动仍通过唯一LearningTodayPlan，不生成第二套启动队列。
- 复用Flutter表单/折叠/下拉控件，沿用现有卡片语言，无新增依赖；按职责拆出建议、字段和预览组件，避免扩张首页/AppState大文件。

## 步骤与验证
1. 固定真实SQLite页面缺口回归，补只读建议规则测试。
2. 实装建议与主动采纳、三步内完整计划设置；验证上下界、取消、原期限/元数据、缺失/切换范围、安全保存失败和重启。
3. 接入目标范围七日预览及提交后revision更新，核对逾期/未来/跨书/搜索和事务失败/重放。
4. 七语言CSV/registry纯追加，测试375dp与横屏/2倍字体/键盘、操作48dp及可滚动到达。
5. 运行相关与全量Flutter测试、目标分析/格式、i18n专项、Windows Release及正式入口Android Debug构建；先更新changelog，再同步本计划与453/484/开发指南/模块说明。审阅并本地提交，不推送。

## 风险及不处理项
建议采用纯只读计算，不将配额当作实际掌握速度；不擅改历史进度/答题/存储格式，取消与失败不发布新目标。产品范围和1.0.2+3版本保持，AI在线默认关闭；Android精确故障/ARM64真机/系统读屏触控/语音、设备性能、50k真实样本与真实AI服务各自待验。原未跟踪资料、历史i18n债务和其他项目不动。

## 功能验收清单
- [x] 目标建议覆盖范围不可用、已达成、词数不足、截止日已到、配额偏低/范围内；主动采纳可增加或降低配额，超过500不静默截断。
- [x] 首页与进度入口均可设置复习上限及0不限、暂停新词、绑定词书/跟随当前；SQLite回读与实际今日队列及重建状态一致。
- [x] 第三步折叠设置不绕过错误校验；返回/取消不写入，原期限/创建时间保持，删除词书不静默改绑；保存失败或词书已变化不发布错误目标。
- [x] 七日已排定到期预览同词书范围，覆盖积压、今天至第6日、搜索/跨书，以及答题事务失败、原命令重试与重放；不改变SM-2或生成第二套队列。
- [x] 七语言横竖屏、2倍字体/180dp键盘、下拉选择与文字完整绘制、纠错、建议采纳、48dp操作及七日预览可滚动到达。
- [x] 七日日期跨年/跨日及返回前台刷新；后台与路由遮挡时不轮询聚合，销毁取消观察与定时器。
- [x] 最终全量、Windows Release与正式入口Android Debug构建及产物检查。

## 执行与证据
- `build/learning-513-before.log`为修复前2项明确页面断言失败：无计划设置操作、进度页无七日预览。早期夹具的滚动到缺失控件异常已先改为定位既有目标卡，再重跑取得该日志；不把夹具异常当作功能证据。
- 建议由独立LearningGoalAdvice纯规则输出状态/数字，不拼接展示句子；LearningGoalAdvicePanel读取七语言文案。当前完整词书报告复用既有服务，无新增查询、后台加载、持久字段或模型变更。向导只读快照在返回保存前核实词书/wordsVersion，拒绝陈旧操作。
- 分离LearningGoalNumberField、LearningGoalPlanOptions及PracticeLearningForecastCard；向导保留三步和控制器草稿，扩展设置按职责组织。复习限制逐步或折叠后都校验，暂停新词沿用dailyNewQuota=0既有语义；保存仍通过PLAN_512持久化成功后发布。
- 新增37项测试：9项建议纯规则（含配额上/下调整、到期/库存/不可用、暂停、超出输入上限）、11项真实SQLite（两个入口、保存/重启/取消/失败、范围绑定/解除/删除、陈旧词书、真实队列与七日提交后刷新/重放）、14项七语言布局及3项日期/生命周期。复用了全部既有目标/复习/UI smoke回归。
- 期间修正真实IO测试在fake-async外等待的夹具写法，以及采纳后按钮消失仍测尺寸的断言顺序；最终均通过，不修改产品逻辑来绕过测试。
- 新增19个七语言key、退休0；CSV仅追加，registry追加19个entry及原数字范围key的1条新来源（历史来源保留）。逐项比较HEAD确认所有已有翻译/其他entry/元数据保持。
- 原正式APK已复制保存在`build/recovery-513-before/app-debug-before.apk`，SHA-256仍为512的`5311638749cf1fa82245cdebf348e20fc934b0b0891f46978e1de1afbc680449`；不清理旧缓存或其他项目。
- 使用真实字体渲染复核发现DropdownButtonFormField默认dense高度把已选词书文字裁切为残笔；`build/learning-513-scope-clipping-before.log`记录修复前绘制高度32px、完整文本需191.9px的失败回归。改为非密集高度并为已选项提供最多两行文本、菜单项三行，七语言矩阵新增文字固有高度断言；复验渲染`build/learning-513-options.png`中的词书清晰可读。
- `build/learning-513-date-before.log`记录3项日期刷新失败：无练习事件时七日预览停留在旧日期。目标section按分钟仅在当前可见前台路由重聚合，返回前台立即刷新；隐藏/后台不轮询聚合。跨年及路由/生命周期回归已通过，无全局通知或进度写入。

## 已完成验证
- 初轮联合命令（含当时3个本轮测试文件、既有目标/输入/范围/队列/进度/到期测试及完整UI smoke）：303项通过，退出0；`build/learning-513-targeted.log`。随后完善可降低配额的建议规则，`flutter test --no-pub test/learning_goal_advice_test.dart --reporter expanded`为9项通过，退出0；`build/learning-513-advice-final.log`。后续裁切/日期修复的最终结果以下列37项专项及1486项全量为准。
- 渲染/日期修复后最终`flutter test --no-pub test/learning_forecast_refresh_test.dart test/learning_plan_accessibility_test.dart test/learning_plan_settings_workflow_test.dart test/learning_goal_advice_test.dart --reporter expanded`：37项通过，退出0；`build/learning-513-final-targeted.log`。
- 15个触达Dart文件`dart analyze`：0 error/warning、35条既有info；`build/learning-513-analyze.log`。`dart format --output=none --set-exit-if-changed`：15文件0 changed。
- `node scripts/audit_i18n_placeholders.js`：16478 key，missing/placeholderMismatch/missingParams/missingParamKeys/dynamicParams均0；`build/learning-513-i18n-audit.log`。
- `node scripts/maintain_i18n_catalog.js --limit 20`：3520潜在未引用、417旧source、15 active/ready，fatal0/blocked0；`build/learning-513-i18n-maintenance.log`。新增19/退休0；不处理历史债务。
- 旧helper/catalog Dart插值rg扫描0匹配，区分退出1无匹配和执行失败；registry JSON解析及增量比较通过。
- 本地临时渲染用例`flutter test --no-pub build/learning_513_preview_test.dart --reporter expanded`：1项通过，修复后真实字体渲染已复核；`build/learning-513-render.log`及options/advice/forecast三张PNG（仅本机证据，不提交）。首次Windows89.0秒构建发生在渲染/日期修复前，不作为最终验收；最终构建以随后结果为准。
- 最终`flutter test --no-pub --reporter expanded`：1486项通过、2项opt-in跳过，退出0，4分13秒；`build/learning-513-full.log`。该结果已包含文字裁切和日期刷新修复，不沿用首轮1483项。
- 最终25个提交文件UTF-8/LF及工作区/暂存区`git diff --check`通过；7份计划/指南/模块/领域/本机说明共124个本地链接有效，暂存范围精确核对且无无关tracked变更。APK、临时渲染脚本/截图/日志与原未跟踪资料不入提交。
- 最终`$env:CARGO_BUILD_JOBS='2'; flutter build windows --release --no-pub`：Windows Release81.1秒通过，退出0；`build/learning-513-windows-release.log`。该构建已包含最终文字裁切和日期刷新代码。
- 复用`scripts/tooling-env.ps1`/`android-native-env.ps1`的Invoke-ProjectAndroidNativeBuild，执行`flutter build apk --debug --no-pub --target-platform android-arm64 -t lib/main.dart`：41.1秒通过，退出0；`build/learning-513-android-arm64-debug.log`。未启动模拟器或修改其他项目，不将构建当作新增真机/进程验收。
- ZIP/ELF/kernel/七语言CSV与aapt检查通过：Flutter/FJS的ARM64 ELF e_machine=183，kernel包含新设置/预览类型且无集成测试入口，19 key已打包，版本1.0.2+3、SDK24/36；Debug包仍含arm64-v8a/armeabi-v7a/x86_64，不宣称单ABI发行包。`build/learning-513-production-apk.json`与`learning-513-apk-badging.log`保留明细；新APK SHA-256为`544f3c5eaadf640fd48a2700e20bf7770a6be6c6566397999cdeaccfe06f245d`，原512备份哈希再次核对不变。
- 新增运行时文件均不超过96行，目标section121行、向导288行，运行时函数均在100行内。保留既有AppState/UI smoke历史大文件，仅提取共享只读报告或补夹具；布局测试单场景回调保留连续端到端步骤（测试例外），避免机械拆散复现证据。

## 交接
当前登记的两项高优先级与三项中优先级功能均已交付；PLAN_513完成，PLAN_453保留整体进行中。后续为独立外部验收或新问题复现，不把已交付建议/设置/七日预览继续列为未实现项；旧迁移/兼容仍暂缓，AI在线默认关闭。先更新changelog，再同步计划、开发指南、模块/领域和本机产物说明；仅提交本轮明确文件，不推送，原资料、旧缓存和旧APK保留。
