# 计划571：恢复批量加载逐词派生

- 日期：2026-11-06
- 状态：已完成
- 目标：改善真实50k完整恢复批次内清洗结果的局部复用，降低批量加载成本。

## 实施与验证

1. getFullWordsByIds保留100ID边界与单批SQL；逐词解码后立即派生字段和安全压缩，避免先解码整批再派生时缓存驱逐。
2. inline优先、空字段走子表、缺失ID不替代、嵌套转义次数和可修改列表行为保持。仅重排同一词条的纯派生，不跳过完整字段/身份/回执检查。
3. 先对照真实50k阶段及完整内容SHA；若没有收益则撤回生产试验，保留测量结论。确认收益后做针对性恢复/字段回归、全量、分析、原生真实页面与Windows Release。

风险：提前压缩影响后续copyWith语义；仅对不需要子表fallback的词条提前压缩，子表路径沿用原处理。保持源库只读、原生测试使用新标记沙箱。

不修改schema/持久格式/UI/i18n/容量或缓存预算；范围与版本保持，外部真机等门禁仍独立。

## 阶段结果

- 真实50k批量完整加载4.594064→3.146955秒；完整解码独立阶段2.525632→2.552211秒，未改解码器本身。完整内容SHA与源库SHA一致；只读阶段1项17秒/exit0。
- 57项恢复/压缩/清洗/DB专项通过（1秒，exit0）；新增混合批次覆盖inline优先、子表回退与嵌套转义copyWith。两文件分析No issues found，格式与差异检查通过。
- 全量、无额外采样原生完整页面与Release待最终结果；原生启动与全量测试进程重叠，页面耗时必须记录此干扰边界，不将单次结果视为p95。

## 原生结果与回归异常

- Profile119.3秒、实际页面1:22/driver exit0；进入6.389804秒、续练10.584782秒、两答题89.724/90.176ms。全量测试并发影响存在，不宣称独立速度/内存提升。1449帧最大build43.497ms、2帧超16.667ms、最大raster99.782ms；完整帧门禁未达成。
- 独立SQLite确认全部50000队列/定义ID、cursor2、两回执/事件、integrity=ok、租约0；源JSON SHA不变。
- 首次全量在原生构建/页面并发下，sqlite_practice_commit_trial_test的wal/before-commit超过默认30秒；迟到子进程打开已清理库code14，另一case清理errno32。保留原日志，不作全量通过证据；待构建结束单独重跑确认。
- 触达既有query扩展文件1303行（原1296行）；仅现有小函数局部重排，不在本切片机械拆分无关查询职责。

## 回归与构建

- 首次并发全量终态1663通过/13跳过/2失败，5:13，exit1；失败仅故障注入wal两用例，原日志保留。
- 所有本任务原生构建/页面退出后，原`flutter test --no-pub`重跑：1665通过/13条件跳过，4:14，exit0；不修改测试超时/断言。`CARGO_BUILD_JOBS=2 flutter build windows --release --no-pub --target lib/main.dart`：88.0秒，exit0。
- 原生最终单独采样已完成，复用本轮已编译Profile与新标记沙箱；未与本任务全量/构建重叠。

## 最终单独原生采样与收口

- 运行1:09/exit0；对比PLAN_568无追踪页面：续练11.246530→10.287157秒，进入5.716768→6.218104秒（未改善），两答题75.198/85.021ms。单次桌面阶段收益，不视为整体p95达标。
- RSS采样最大610910208 bytes，进程高水位632651776 bytes（比568高水位上升），基线375701504 bytes；440点/最大间隔53.931ms。1312帧、最大build50.470ms、4帧超16.667ms、最大raster118.190ms。保留慢帧事实，不宣称内存改善/稳定帧门禁达成。
- 独立核验最终沙箱全部50000队列/定义ID、cursor2、两回执/事件、integrity=ok/租约0与源JSON SHA通过。首轮并发报告与失败全量日志仍保留。
- i18n新增/退休0，无catalog/AppI18n/文案修改，未重跑审计；PROJECT_DOMAIN范围与版本保持。Changelog先更新，主计划仍进行中。下一步定位首屏/续练慢帧并推进持续帧门禁；真机/IME/TTS/真实AI与旧迁移暂缓不变。

验证命令：`flutter test --no-pub test/practice_session_recovery_test.dart test/word_entry_compaction_test.dart test/word_field_fast_path_test.dart test/database_service_test.dart`；既有REAL_50K_DATABASE下`flutter test --no-pub test/practice_recovery_profile_real50k_test.dart`；两触达文件`flutter analyze --no-pub`及`dart format --output=none --set-exit-if-changed`；`flutter test --no-pub`；Windows构建如上。原生使用标准learning_profile_driver及learning_full_queue_profile_test，新标记沙箱与真实源变量；最终追加`--use-application-binary=K:/workspace/vocabularySleep-app/build/windows/x64/runner/Profile/xianyushengxi.exe`复用产物。

证据：[前阶段](../docs/learning/performance_571/before.json)、[后阶段](../docs/learning/performance_571/after.json)、[最终单独页面与独立核验](../docs/learning/performance_571/isolated-summary.json)、[全量/构建/失败日志哈希](../docs/learning/performance_571/regression.json)。
