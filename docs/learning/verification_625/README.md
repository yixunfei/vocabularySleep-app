# PLAN625：窗口缓存诊断

2026-11-06，WordEntryWindow按实例提供不可变diagnostics快照，仅非Release且LEARNING_PERFORMANCE_TRACE=true时计数。不开启返回null；不新增全局注册表、计时事件或历史窗口保留，也不记录词条/词书内容。

## 语义与读取

`window.diagnostics?.toJson()`可在debugger或显式Profile测试采样点读取，不向产品页面添加技术信息。快照与返回Map均不影响后续计数。LibraryPage仍按原paginationSignature和visible limit重建窗口；每个新实例统计从零开始，不把不同长度/查询的窗口拼成同一代。

- hits：有效下标命中已有页，包含预置页；misses：未命中、尝试加载。
- loads：校验数量后成功加载；failures：加载器抛错、复制失败或数量不符；misses=loads+failures。
- accesses=hits+misses；越界、length和诊断读取不算访问。
- evictions：容量超4时实际淘汰页；seededPages为构造时接受的预置页数，不计加载或命中。
- retainedPages/retainedWords：快照当时保留数量，不代表进程内存或历史峰值。

## 已验证

开启追踪17项通过（0:03）；默认关闭13项通过/4项专用诊断跳过（0:03）。五项新增测试验证开关、预置页与不可变快照、原异常重抛/失败重试、独立新代际、50k全部正反访问；既有窗口/真实SQLite分页边界测试同时通过。三文件分析无问题/格式零变化。

生成50000身份夹具正反共100000次访问：1664成功加载、98336命中、1660淘汰、零失败；最终保留4页240词，前向尾页20词使前向保留200词。逐词身份断言和LRU触碰后受害页反例通过。该夹具不冒充真实ECDICT性能测量；623/624的真实50k结果继续保持各自边界。

[回归结果](regression.json)、[原日志SHA](artifacts.json)。623正式Windows/Android SHA重新核对保持；本轮未重跑全量/原生/打包，不称正式包包含新诊断。新增退休i18n key均0，沿用623审计及历史债务；范围/schema/1.0.2+3保持。

结合624首页selector构造span、既有慢查询日志和当前窗口快照，原2.8诊断设施已具备；不声称覆盖所有页面所有selector或自动导出全部缓存。原2.2首次无锚点OFFSET、完整JSON对象树、真机峰值与暂停迁移仍未完成。下一项回到原分页要求，检查未知锚点首次定位是否存在可推进的实现缺口。

```text
flutter test --no-pub --dart-define=LEARNING_PERFORMANCE_TRACE=true test/word_entry_window_diagnostics_test.dart test/library_word_window_test.dart test/app_state_deferred_page_boundary_test.dart
flutter test --no-pub test/word_entry_window_diagnostics_test.dart test/library_word_window_test.dart test/app_state_deferred_page_boundary_test.dart
dart analyze lib/src/models/word_entry_window.dart lib/src/models/word_entry_window_diagnostics.dart test/word_entry_window_diagnostics_test.dart
```
