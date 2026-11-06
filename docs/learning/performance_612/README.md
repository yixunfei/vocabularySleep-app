# PLAN612 页面请求边界与宽默认入口

运行时getVisibleWordsPage仅由LibraryPage的60条WordEntryWindow调用。此前该API允许大请求，延迟范围甚至保留100000的单次上限，容易被当作整书读取入口。本轮统一页面契约：正limit最多100，超过时立即抛RangeError；limit≤0不查询并返回空页，负offset归零，正offset无任意总量截断。

已删除没有调用方的getWordTexts服务及旧测试替身。全仓Dart扫描无残留引用；AppState与词库查询文件内100000宽限制无匹配。未修改学习目标用量、其他工具模块等不同语义常量。显式加载、播放快照、完整恢复和搜索结果总数保持原独立路径，没有将词库截为100条。

## 证据

- 新增未加载/已加载/大书搜索/小书SQL搜索四范围契约回归，旧代码4项均失败（超额请求返回词条而不拒绝）；修复后通过。
- 4范围均覆盖101及100000拒绝、0/负limit空且不读、100条合法首/次页内容与SQL一致、负offset同首屏。延迟范围主词表保持空。原十万后坐标、目标锚点及缓存回归保留。
- 初始化/重载/搜索/游标/窗口等75项联合、8项词库页面通过。最终测试括号info修复后另复验4项契约（结果见regression.json）。
- 4文件分析0 error/warning，7条既有info（AppState5条、init测试2条），使用--no-fatal-infos；格式通过。新测试缺括号info已修复。
- i18n新增/退休0，实际审计16479keys/1075placeholders全一致；维护3520潜在未引用/417旧source/15待退休/fatal0，旧helper/插值扫描无匹配，历史债务保持。

```powershell
flutter test --no-pub test/app_state_init_test.dart test/app_state_deferred_page_boundary_test.dart test/wordbook_page_cursor_store_test.dart test/app_state_wordbook_search_test.dart test/app_state_wordbook_reload_test.dart test/library_word_window_test.dart
flutter test --no-pub test/ui_smoke_test.dart --plain-name library
flutter test --no-pub test/app_state_wordbook_reload_test.dart --plain-name 'visible page contract'
flutter test --no-pub --concurrency=4
flutter analyze --no-pub --no-fatal-infos lib/src/state/app_state.dart lib/src/services/database_service_wordbook_query.dart test/app_state_init_test.dart test/app_state_wordbook_reload_test.dart
flutter build windows --release --no-pub --target lib/main.dart
```

全量/正式构建结果见regression.json。未重复611的真实50k服务/原生采样；本轮不声称新增性能收益。范围/schema/版本保持。>100的请求现在是明确调用错误，现有调用未受影响，无外部公开API兼容承诺。

分页契约和遗留入口已收口，但不能据此将PLAN453整体完成。无锚点OFFSET、排名COUNT、完整恢复/设置写入/冷帧及设备等未验项仍保留；下一步按主计划原验收逐项核对剩余本机工作与外部依赖，避免重复已通过场景。
