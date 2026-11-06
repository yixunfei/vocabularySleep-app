# PLAN609 首次前缀跳转重复自动滚动修复

未加载词库首次进入没有当前词，因此页面尚未标记本范围已完成自动定位。第一次手动前缀跳转已切换远端锚点，下一次build却又执行首次自动定位；此时目标已在锚点附近，第二次调用转入220ms ensureVisible动画，造成额外等待。

修复在显式目标定位成功时标记当前范围已定位。没有改变前缀SQL、排序、选词、窗口上限或动画参数；已有选中词时首次进入的自动定位保留。失败/取消没有更新该标记。

## 证据

- 新增未选当前词的远端跳转断言，旧代码实际失败：预期不滚动，实际仍滚动。修复后通过，并新增已有选中远端词的自动定位回归。8项词库页面专项全部通过。
- 两次独立真实50k Windows Profile，25个固定乱序不同目标，ID/排名/前缀完全一致。独立SQL、完整性、源SHA、主词表空/未加载、可命中目标行均通过。
- 首次修复前：选中观测6.176ms，行构建观测52.279ms，对话框移除观测169.753ms，目标可命中310.183ms。行构建到可命中257.904ms。
- 首次修复后：选中观测5.726ms，行构建观测34.694ms，可命中34.998ms，二者差0.304ms。对话框仍在退出动画中，与后续正常样本一致。
- 25次就绪p50：39.954→35.387ms；p95：52.669→52.703ms；最大：310.183→52.951ms。改善的是首次异常，不宣称整体p95显著改善或首次p95。
- 操作帧：修复前816帧、1慢build/0慢raster；修复后882帧、0慢build/0慢raster。阈值16.667ms，仅限本次操作采样。

监听和轮询时间是观测上界，包含调度/finder成本，不是SQL执行或精确build时间。原608 Timeline中的shader编译不能解释全部延迟；没有因此更改渲染策略。源预查询/导入会暖缓存，不是冷磁盘、Android或设备峰值验收。

## 复现

原生运行沿用608隔离协议，新GUID根及 `.practice-process-test`，设置 `RUN_PREFIX_JUMP_PROFILE=1`、`PROFILE_DATASET=real50k`、`PREFIX_PROFILE_SCOPE=deferred`、`PREFIX_TARGET_SET=scattered`、`LEARNING_TRACE_STREAM=1`；source和sandbox路径见原始证据索引。

```powershell
flutter drive --profile --no-pub -d windows --dart-define=LEARNING_PERFORMANCE_TRACE=true --driver integration_test/support/learning_trace_driver.dart --target integration_test/learning_prefix_jump_profile_test.dart
python -B docs/learning/performance_608/summarize_scattered.py $root K:/wordbook_samples/learning_524/en_zh_ecdict_real_50000.json
python -B docs/learning/performance_609/readiness.py $root
flutter test --no-pub test/ui_smoke_test.dart --plain-name library
flutter test --no-pub --concurrency=4
flutter analyze --no-pub --no-fatal-infos lib/src/ui/pages/library_page.dart test/ui_smoke_test.dart integration_test/learning_prefix_jump_profile_test.dart integration_test/support/prefix_ready_profile.dart
flutter build windows --release --no-pub --target lib/main.dart
```

4文件格式通过；分析无error/warning，保留ui_smoke_test既有30条info。606–609验证器共13项通过。i18n新增/退休0；实际审计16479 keys/1075 placeholders、全部缺失/不一致0；维护3520潜在未引用、417旧source、15退休待清理、fatal0，旧helper/插值扫描无匹配。本轮不清理历史债务。

全量/Release最终结果见regression.json。既有大测试文件只增必要回归/fixture，不混入历史拆分。下一项：已发现 `_getDeferredWordbookPage` 将offset硬截到100000，可能使更大词库后续页面重复；需独立失败回归及完整性修复。任意首次OFFSET成本、完整恢复、设置修复写入、冷帧与设备门禁仍保留。
