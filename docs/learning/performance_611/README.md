# PLAN611 已知目标首窗游标复用

AppState在未加载、无搜索范围获得稳定目标ID的真实排名后，只保留1个词书/ID/排名锚点。非零offset、limit≤100且请求窗口包含目标时，优先既有相邻游标，否则按目标当前数据库排序读取两侧词条；没有可用锚点仍用原OFFSET查询。offset0保持直接首屏读取。

新SQL以目标ID读取当前(sort_index,id)，单语句组合逆向前段和含目标后段，再按稳定顺序合并，最多100条。目标缺失或前段不足返回null，由AppState回退。不会复用调用方旧WordEntry.sortIndex；锚点跟随现有页面/查询代次失效，64个边界外只增加1个标量记录，不扩大词条缓存。外部任意写入的即时自动感知不属于现有缓存承诺。

原游标实现与新方法一起移入独立分页part，原方法语义不变，避免继续增大综合查询文件。查询协议、schema、索引、版本和已加载/搜索路径保持。

## 验证

- 54项联合测试通过，覆盖新的store隔离/替换/清除、首窗不走OFFSET/后续相邻页、条件失效、重复sort_index、部分末页、缺失/不同书目标、当前DB排序不同于旧对象、目标被删除的回退、首屏直接查询及原100000边界回归。
- 真实50k只读服务：正反各834页完整遍历；新增834个锚点窗口与原查询的每条lite投影toJsonMap完全一致，完整性和源DB SHA保持。这里验证lite页面内容，不替代此前完整恢复字段验证。
- 每组5次预热+25样本，宿主查询p95（OFFSET→锚点）：0位置145→280µs，24000位置715→215µs，48000位置1398→215µs。首屏有额外查询成本，因此AppState offset0不采用锚点；不声称所有浅页都更快。
- 实际Windows Profile构建81.8秒、运行1:10两项通过；25个分散目标独立SQL/排名/可命中行与源SHA通过，主词表始终空且未加载。就绪p50 37.929ms/p95 50.657ms/最大52.147ms；842操作帧零慢build/raster。相对609页面p95约52.7ms变化很小，不声称有显著整页提速。

```powershell
flutter test --no-pub test/app_state_deferred_page_boundary_test.dart test/wordbook_page_cursor_store_test.dart test/app_state_wordbook_search_test.dart test/app_state_wordbook_reload_test.dart test/library_word_window_test.dart
# REAL_50K_DATABASE为既有只读诊断库，CURSOR_PROFILE_REPORT为新报告路径
flutter test --no-pub test/wordbook_cursor_real50k_test.dart
# 原生隔离根与显式环境同609：real50k/deferred/scattered，LEARNING_TRACE_STREAM=1
flutter drive --profile --no-pub -d windows --dart-define=LEARNING_PERFORMANCE_TRACE=true --driver integration_test/support/learning_trace_driver.dart --target integration_test/learning_prefix_jump_profile_test.dart
python -B docs/learning/performance_608/summarize_scattered.py $root K:/wordbook_samples/learning_524/en_zh_ecdict_real_50000.json
python -B docs/learning/performance_609/readiness.py $root
flutter test --no-pub --concurrency=4
flutter build windows --release --no-pub --target lib/main.dart
```

9文件分析0 error/warning、AppState5条既有info（--no-fatal-infos）；格式通过。i18n新增/退休0，实际审计16479keys/1075placeholders全一致；维护3520潜在未引用/417旧source/15待退休/fatal0，旧helper/插值扫描无匹配，历史债务不处理。完整全量/正式SHA见regression.json，原始证据见artifacts.json。

仍不解决没有有效锚点的首次任意OFFSET，排名COUNT本身也未移除。不把暖缓存Windows/服务采样当Android、真实IME/TTS/读屏触控/AI或峰值内存验收。完整恢复、设置修复写入、冷帧等门禁保持。下一项核对页面API请求上限和未使用getWordTexts宽默认入口，明确分页与整书读取契约。
