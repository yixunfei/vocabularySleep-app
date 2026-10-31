# 计划501：练习跨端布局与键盘可访问性验收

- 日期：2026-11-01
- 状态：已完成（H1自动化子项；整体门槛继续）
- 依据：[PLAN_453](PLAN_453_学习与练习深入优化执行计划.md)、[PLAN_484](PLAN_484_学习练习体系化实用性与性能迭代规划.md) H1

## 范围与步骤
1. 核实既有375dp/恢复/结果/质量测试，补实际页面Windows内嵌与Android弹窗在375dp、横屏、大字体下的布局、48dp热区与语义断言。
2. 使用真实Tab/Enter驱动关键答题/确认操作，检查焦点可达及保存中/失败时的交互隔离；覆盖拼写软键盘与重试布局。
3. 先复现再修复，保留持久事务/质量/恢复契约；优先Flutter现有布局、焦点和语义组件，不引入依赖。
4. 目标及全量回归、相称Windows原生构建；更新changelog、当前进度与本地提交。

## 风险和边界
字体/平台模拟不能替代Android触控、系统读屏或低端性能；Windows构建不能替代Android应用验收。测试用临时SQLite，保留用户库和未跟踪资料。明确关闭网络/外部AI，不改产品范围/版本，不删除备份。只修实测问题，不全面重做视觉；前端Web DESIGN不适用于本Flutter界面。触达用户文案调用时执行i18n全套检查，新增/退休预计0。

## 已确认结果
- 新增28组七语言×Windows内嵌/Android弹窗×375×812/812×375、2倍字体的实际页面→SQLite→结果回归；覆盖质量按钮选中/可用/可聚焦语义、确认热区和可滚动触达。另2组Tab/Enter无指针完成流程。
- 保存/失败阶段旧题仍可聚焦已复现；增加ExcludeFocus与原IgnorePointer协作，重试成功恢复可操作。新增保存中、失败和键盘重试回归。
- 812×375、软键盘160、2倍字体的失败卡原实现底部溢出119px；增加有界可滚动反馈区，原题列表继续保留。重试按钮可达、原答案提交语义不变。
- 联合271项通过；Windows Release构建通过（133.8秒）。默认字体关键按钮48dp及键盘确认另2项通过；最终全量1328项通过、2项opt-in跳过；增强后的可访问性30项通过。
- 预览fixture补齐chip字体，避免Widget测试Ahem方块被误读为产品渲染；预览仅布局证据，不是系统读屏/真机截图。
- i18n新增/退休0；audit 16403 key，missing/placeholder/params均0。maintain 3519潜在未引用/417旧source/14 ready，fatal0/blocked0；不清理历史。catalog Dart插值0、JSON可解析、旧helper扫描无命中。
- PROJECT_DOMAIN已检查，产品范围/版本1.0.2+3不变。原会话文件1548行，本轮仅已有body布局+7行，避免为交互修复搬动无关状态机；单独测试文件按职责新增。

## 验证命令
```powershell
flutter test --no-pub test/practice_accessibility_test.dart test/practice_page_recovery_test.dart test/practice_quality_persistence_test.dart test/practice_result_workflow_test.dart test/ui_smoke_test.dart --reporter expanded
flutter test --no-pub --reporter expanded
$env:CARGO_BUILD_JOBS='2'
flutter build windows --release --no-pub
node scripts/audit_i18n_placeholders.js
node scripts/maintain_i18n_catalog.js --limit 20
```
日志位于build/learning-501-*；失败复现focus-before/layout-before与修复后结果分别保留。未用初始测试fixture的编译/滚动定位错误作生产故障证据。

## 剩余门槛
H1整体继续：系统读屏与Android真机触控、跨平台实际进程恢复/持久支持策略，以及完整新构建人工端到端门禁。此次平台参数只是Flutter Widget模拟；Windows Release只代表构建通过。G1异步安全备份、其他题型/TTS完整性能、50k真实样本仍独立保留。

## 布局检查
已查看[Windows英文375dp](../docs/learning/accessibility_501/windows-en.png)与[Android德文横屏](../docs/learning/accessibility_501/android-de.png)2倍字体截图：确认按钮与返回分离可读，内容可纵向滚动。截图是测试fixture使用系统字体的Flutter渲染，非系统读屏或Android设备证据，不作为全局颜色对比度达标声明。

最终4文件格式0 changed、文档65个本地链接有效、`git diff --check`通过。全量日志`build/learning-501-full.log`，最终矩阵`build/learning-501-accessibility-final.log`；初轮测试fixture滚动定位/清理和matcher API问题修正后重跑，未计作成功。
