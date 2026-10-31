# 计划495：学习入口协同与练习首页收口

- 创建日期：2026-10-31
- 状态：已完成（D1自动化功能闭环；设备与性能验收仍独立待验）
- 负责人：Codex
- 上级：[PLAN_484](PLAN_484_学习练习体系化实用性与性能迭代规划.md) D1；承接[PLAN_494](PLAN_494_今日计划与练习首页主路径.md)。

## 实施
1. 学习Tab显示当前完整词书今日数量及查看计划/继续保存练习入口。计划入口切换到练习首页再确认启动，不在学习Tab重新造启动队列；续练直达现有恢复页，不覆盖快照。
2. 练习首页保留词书、今日计划与目标设置。自由练习（快捷启动/轮次设置/专项）、进度与详情（目标进度/词道/错题/历史/统计）分为带返回导航的子页，沿用原调用语义。
3. 补目标变更/切书/导入锁定/恢复优先级/窄屏键盘及隐藏页回归；同步文案审计、构建、计划与本地提交。

## 风险和边界
- 不改答案事务、SM-2、恢复契约或AI。旧内容移位导致的位置敏感测试按新产品路径更新，不弱化行为断言。
- 375dp、字体放大、横屏/键盘下学习入口保持紧凑；禁用练习模块不影响播放和词库，导入期间新操作禁用；隐藏学习页无订阅/派生计时器。
- 不新增全局缓存，不宣称设备性能。原有未跟踪资料保留；Android/50k/低端机验收独立待验。
- 产品版本保持1.0.2+3；本轮仅学习/练习范围，无新增外部依赖。

## 验证
- 新增10项回归：8项Widget（目标向导键盘/德语放大字体、学习→计划→实际会话、保存会话入口、导入锁定/推迟自动加载、练习模块开关、隐藏Tab、目标向导实际修改数量、七语言375dp/键盘/1.5字体/48dp入口）及2项真实SQLite/AppState/页面集成（目标修改+切书、切书/改目标后原会话继续）。
- 最终定向命令：`flutter test --no-pub test/app_state_durable_practice_test.dart test/ui_smoke_test.dart test/learning_today_plan_test.dart --reporter expanded`，210项通过、退出0，日志`build/plan495-target-verified.log`。
- 目标向导缺陷修复前：`build/plan495-keyboard-before3.log`准确复现Row横向55px/Column底部13px溢出；修复后键盘及hub专项通过。早期测试fixture的构造参数、懒构建滚动和真实writer异步驱动修正不计作产品缺陷；初次联合失败不计通过。
- 实际续练集成将原词序反转，提交第0题后切换到另一词书/目标，再从学习历史按钮恢复，核对原ID/原队列/游标1且事件与会话均仅一份。Widget层新增SQLite证据不冒充应用进程或Android真机。
- `dart analyze`覆盖9个变更Dart文件；0 error/warning、30条既有info；新增用例const建议已消除，hub专项复验通过。`dart format --output=none --set-exit-if-changed`9文件0 changed；页面840行。原smoke大文件仅补适配与fake通知契约，新用例进入独立part；原页面大布局/回调继续保留，不混入无关逻辑重构。
- `node scripts/audit_i18n_placeholders.js`：16371 keys，missing/mismatch/missingParams均0。`node scripts/maintain_i18n_catalog.js --limit 20`：fatal全0，3513潜在未引用/417旧source/8既有activeRetirements保留。本轮新增3 key、退休0，七语言CSV/registry同步，运行时沿用CSV，不创建平行locale文件。
- 旧helper扫描和catalog Dart插值扫描均无匹配（rg退出1）。6份相关文档100个本地链接有效；差异检查通过，构建/全量结果如下。

## 未处理项
- 下一项E1四档质量与可采纳错因建议，随后F1报告/错题再练；答案判题、SM-2、事务与快照契约本轮未改。
- D1自动化功能完成；Android真机、实际设备键盘/触控/读屏人工验收、50k真实样本及设备性能继续待验，不把Widget窄屏当真机结论。
- 当前仍是全局学习报告和当前词书计划各自有清晰范围；未引入全局缓存/新查询算法，未采集15k页面/帧/内存前后数据，不宣称性能提升。
- 不新增AI/云同步/数据迁移，不更改版本，不清理未跟踪材料，不推送发布。当前权威进度仍为PLAN_453。

## 最终验证与交付
- `flutter test --no-pub --reporter expanded`：1234项通过、1项opt-in采样跳过，退出0，`build/plan495-full.log`。
- 联合目标210项通过、退出0，`build/plan495-target-verified.log`；最终`flutter test --no-pub test/ui_smoke_test.dart --plain-name 'hub ' --reporter expanded`9项通过（含8项新增及1项既有名称匹配测试），`build/plan495-hub-final.log`。
- 进程级`CARGO_BUILD_JOBS=2`运行`flutter build windows --release --no-pub`，108.4秒通过、退出0，`build/plan495-windows.log`；产物在`build/windows/x64/runner/Release/`，需保留同目录依赖。
- 最终分析日志`build/plan495-analyze-verified.log`；9文件格式0 changed，相关链接/`git diff --cached --check`/`git diff --check`均通过。
- 仅提交本切片17个文件，保留原有未跟踪词库/脚本/恢复资料，不推送发布；下一项E1，PLAN_453整体保持进行中。
