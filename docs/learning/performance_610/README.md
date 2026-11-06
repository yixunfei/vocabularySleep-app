# PLAN610 延迟分页超过100000位置的正确性

`_getDeferredWordbookPage`原先将offset截到100000。大词库请求100020/100080等位置会查询100000起的行，缓存key也随截断合并；越过真正末页的请求还会返回这些旧词。修复只将负offset归零，不设置任意位置上限，单次请求limit保护及60行/4页窗口保持。

## 回归证据

- 独立原生SQLite合成100181条，重复sort_index，用`ORDER BY sort_index,id`只读连接作为期望。此数据用于超过10万坐标边界，不冒称真实S3扩容词库。
- 旧代码3项全部失败：100020页错误；WordEntryWindow的100020索引期望ID100021、实际100001；越界请求期望空、实际有词。
- 修复后3项通过。覆盖跨边界相邻页、反向查询、同页缓存命中、12页淘汰后回读、部分末页、末页之后及2^40大偏移、负偏移和零/负limit。主词表始终空且未加载，无整库读取；测试窗口最多240词、SQL请求不超过60行。
- 新回归与搜索、重载、游标store、窗口共48项通过。现有真实50k只读服务专项也通过，正反各834页、全部50000 ID/顺序一致、完整性通过、源数据库SHA不变。其宿主时间不作为本修复性能收益或手机帧证据。

## 验证命令

```powershell
flutter test --no-pub test/app_state_deferred_page_boundary_test.dart test/app_state_wordbook_search_test.dart test/app_state_wordbook_reload_test.dart test/wordbook_page_cursor_store_test.dart test/library_word_window_test.dart
# REAL_50K_DATABASE 指向既有只读50k诊断库；CURSOR_PROFILE_REPORT 为独立报告路径
flutter test --no-pub test/wordbook_cursor_real50k_test.dart
# 全量前清除上面两个opt-in环境变量
flutter test --no-pub --concurrency=4
flutter analyze --no-pub --no-fatal-infos lib/src/state/app_state.dart test/app_state_deferred_page_boundary_test.dart
flutter build windows --release --no-pub --target lib/main.dart
node scripts/audit_i18n_placeholders.js
node scripts/maintain_i18n_catalog.js --limit 20
```

分析无error/warning，AppState保留5条既有初始化info；两文件格式通过。i18n新增/退休0；实际审计16479keys/1075placeholders全一致；维护3520潜在未引用/417旧source/15待退休/fatal0，旧helper和Dart插值扫描无匹配，不处理历史债务。AppState只改坐标一行及注释，不混入大文件历史拆分。

完整全量/Release结果及原始日志SHA见regression.json/artifacts.json。范围/schema/版本不变。单次limit最大100000仍是独立的请求保护；未使用的getWordTexts默认值不在本次坐标错误修复内。任意首次OFFSET扫描复杂度未解决，后续应评估已知定位目标的游标复用，而不是重复本次边界验证。完整恢复、设置写入、冷帧、真实IME/TTS/读屏触控/AI、Android与设备峰值门禁继续。
