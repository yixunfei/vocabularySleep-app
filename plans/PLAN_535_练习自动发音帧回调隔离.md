# 计划535：练习自动发音帧回调隔离

- 日期：2026-11-05
- 状态：已完成
- 主线：PLAN_453，承接PLAN_534，检查实际练习页面排队发音。

1. 实际PracticeSessionPage与SQLite恢复夹具复现同帧开关、重新启用、模块停用和离页时的自动发音回调。
2. 排队回调校验请求代次、开关、题位身份与模块可用性，不更改底层已启动语音的取消语义。
3. 针对性和全量测试、目标分析/格式/i18n检查，记录证据后更新changelog/主计划并提交。

不修改视觉样式、文案、提供商或联网设置，不把测试播放替身当真机发声证据。新增/退休key预期0，旧迁移兼容暂缓。

## 实现与验收

页面使用递增自动发音代次和题位revision快照，帧回调重新检查开关、代次、题位、mounted及模块可用性。旧队列回调不再启动播放；已经开始的语音不由本次修改停止。保留现有独立AppState预览错误代次保护。页面既有超限，本轮只在既有编排位置增加必要身份/守卫，未机械拆分或扩散职责。

测试通过真实页面设置按钮展开控件，在同一帧前调用真实SwitchListTile回调构造竞争，SQLite恢复夹具与生产AppState保持；不是音频硬件或真实手势时序验证。初次未展开设置找不到控件；第二次持久化在fake-async区域发起导致10分钟测试超时/teardown挂起，保留日志并仅结束确认属于本轮的tester49572（父进程21848）。改用夹具h.drive真实异步入口后，原实现稳定1通过/3失败：关闭、关闭再开启、模块关闭均错误发音，离页原有保护通过。仅该第三次作为业务复现。

- 针对性：`flutter test --no-pub test/practice_auto_pronunciation_test.dart test/practice_session_preparation_test.dart --reporter expanded`，20通过。
- 全量：`flutter test --no-pub --reporter expanded`，1582通过/3 opt-in跳过，4:10、退出0。
- 分析：`flutter analyze --no-pub lib/src/ui/pages/practice_session_page.dart test/practice_auto_pronunciation_test.dart`，25.2秒无问题、退出0。
- `dart format --output=none --set-exit-if-changed`两文件0 changed、`git diff --check`通过。
- `node scripts/audit_i18n_placeholders.js`：16478 key/1075占位key、缺失/不匹配0；`node scripts/maintain_i18n_catalog.js --limit 20`：3520未引用、417旧source、15 ready退休、fatal/blocked0；旧helper/插值rg均退出1且零匹配。新增/退休0，不清历史债务。
- 正式`flutter build apk --debug --no-pub --target-platform android-arm64 --target lib/main.dart`83.3秒通过；本进程NDK头文件配置沿用LOCAL_ENVIRONMENT，无SEVERE/fatal。APK含PLAN_534/535身份字段，无本轮测试入口；ARM64 ELF183、打包原生库与stripped哈希一致。1.0.2+3、minSdk24/target36、Debug仍含三ABI；不声称其他ABI原生重编译或运行。未新建/操作模拟器，未重复Windows构建。

[回归证据](../docs/learning/verification_535/regression.json)与[APK核对](../docs/learning/verification_535/android-build.json)包含日志SHA和旧包备份路径。旧APK SHA394577e31ce28295cc129627ec14977110034349818d6b84442a366ccf74798e保持；新包946d8526a09d1ff573f26cb5c5d8610a7d82655c69292c90273ef4ab253d64a0。

PROJECT_DOMAIN范围和产品版本不变。真机实际发声、IME和低端性能仍待验；下一步按主计划验收条款逐项核对证据和剩余本机工作，不把此次四场景等同完整TTS生命周期验收。
