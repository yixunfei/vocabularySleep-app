# 计划585：集合变更回滚快照按需保留

- 日期：2026-11-06
- 状态：已完成
- 目标：在原词书中切换收藏/任务时，不为回滚预先解码整个Indexed词表，同时保持失败后的词书、选择、游标和集合恢复。

1. 先加入真实AppState的成功/失败读页计数回归，确认当前List.from导致整书读取。
2. 若操作目标与已加载词书不同，保留只读Indexed作用域；操作会修改已加载目标书或普通List时仍复制，避免保留被写入的延迟数据视图。
3. 验证添加/移除失败、成功重试、特殊词书选中时的回滚；保持现有写入与通知顺序，不混入事务/持久身份变更。
4. 专项、全量、分析/格式及真实50k原生操作与Release；记录读页/内容和状态，不能仅用缓存上限代替未遍历证据。

i18n新增/退休0（现有调用保留），无schema/领域变更；主计划同步扫描、帧间隔与设备等门禁继续。

## 当前实现与验证

- `_wordsBeforeCollectionMutation(targetWordbookId)`只对已知不同目标书的IndexedWordEntries保留引用；普通List和操作目标自身仍复制。收藏/任务写入与通知顺序保持，不把延迟数据库视图当被修改书的值快照。
- 两个初始RED测试复现失败后索引作用域丢失（build/learning-585-red.log）；修复后成功添加/移除、失败重试均保持原作用域，读页计数0。选中特殊书时添加/移除失败恢复完整词条/当前词/集合，成功重试可清空。
- 新受控加载测试发现旧问题：selected已指新书而loaded仍属旧书，回滚_setWords误把loaded owner改为selected；初始两项RED为Word scope changed before collection matching（build/learning-585-owner-red.log）。现在快照显式保存/恢复loadedWordbookId，旧作用域集合可读，挂起加载完成后新词书正确。
- 最终AppState/reload/durable联合54项通过；四文件analyze 0 error/warning、5条既有AppState构造info，--no-fatal-infos exit0；新增两条测试if lint已修，初始日志保留。
- 原生584目标新增RUN_COLLECTION_MUTATION_PROFILE=1分支：原词书已加载时真实收藏移除/添加、任务添加/移除四阶段；每步检查词表引用未替换，最终仍三收藏/零任务。尚未原生执行。
- 全量session16326运行中，日志build/learning-585-full.log。先收取同一句柄终态，再新标记隔离root，RUN_COLLECTION_PAGE_PROFILE=1与RUN_COLLECTION_MUTATION_PROFILE=1，既有真实JSON环境运行integration_test/learning_collection_page_profile_test.dart。完成后核对四个toggle区间和任务副本清空、复用584只读校验，再顺序正式Release。不要与全量并发原生构建，不重复启动活跃句柄。
- 当前未提交；i18n新增/退休0、未改catalog/UI文案/AppI18n调用，不重跑审计。主计划仍进行中。

- 全量session16326已exit0：1693通过/17条件跳过，3:57。已顺序启动实际原生六次重载+四次集合切换，session69688仍活跃，日志build/learning-585-native.log，root见build/learning-585-root.txt。收取同一句柄终态后运行`python docs/learning/performance_585/verify_mutations.py <root> K:/wordbook_samples/learning_524/en_zh_ecdict_real_50000.json`，它复用584帧与原词书/收藏校验，追加四次toggle和零任务/持久设置检查。再正式Release；不可在Profile还活跃时构建Release或重启该句柄。

- 原生session69688已exit0：Profile77.7秒/流程0:48、2项通过；独立50000原词、三个收藏副本/匹配ID、零任务副本/持久设置、SQL完整性与源SHA通过。四次切换均保持原scope引用，耗时406–417ms含400ms等待，不能相减当CPU；构建/栅格无上报慢帧，最大帧起点间隔25.027ms。无改前原生操作基线，不宣称量化提速。
- 覆盖澄清：本原生目标（含584版本）为练习首页重载及直接AppState集合读取；PracticePage.home提前返回，未覆盖freePractice子页的冷集合分组build。首页零慢帧不能用于该子页达标，下一步应补实际子页首次打开/冷缓存验证。重载仍存在约229ms帧起点间隔，未做因果归因。
- 正式Release session9210活跃，日志build/learning-585-release.log；收取终态后最终更新changelog/主计划并提交，勿重启句柄或并发构建。

## 最终验收

Release session9210已exit0，71.3秒；四文件最终格式/diff通过，所有句柄结束。全量1693通过/17跳过、54联合、原生/独立校验/正式构建均通过。原先两组RED和初始新增lint日志保留，不冒充通过证据。仅目标不同的Indexed作用域省复制，目标书本身和普通List保持独立复制；回滚保留loaded owner以支持挂起的新选择。AppState大文件仅局部接入，helper位于既有wordbook扩展，不混入大规模拆分。

i18n新增/退休0，无catalog/UI文案/AppI18n调用变化，不重跑审计；范围/版本1.0.2+3/schema不变。证据：[原生与SQL](../docs/learning/performance_585/summary.json)、[全量/构建及失败日志SHA](../docs/learning/performance_585/regression.json)。主计划仍进行中，下一步明确验证freePractice子页冷集合分组build，再据此处理同步派生；真机/IME/TTS/真实AI及暂缓项保持。
