# 计划587：集合后台匹配契约

- 日期：2026-11-06
- 状态：已完成（后台契约切片，AppState/UI接线另行推进）
- 目标：为586冷子页提供后台只读集合匹配，先固定不可变快照、完整有序ID结果与过期保护，再接入AppState/UI。

1. 请求复制databasePath/loaded book ID/ordered IDs/task与favorite key集合；结果只含匹配ID，不传SQL连接、词表loader闭包或整书词条。
2. native只读事务isolate复用现有findWordIdsByCollectionKeys；任务与收藏各自匹配，空集合复用既有短路，不改身份/顺序/重复/缺失拒绝。当前双非空会扫描两次，先保持契约，记录成本不称CPU优化。
3. owner必须提供isCurrent校验，启动前及成功/错误后均检查；过期返回null、当前错误透传，无主线程同步fallback。
4. 测试深复制/只读结果、跨批反序重复、错书/尾缺失、过期成功/错误/重试、真实50k完整匹配与源SHA；分析/格式/全量/Release。尚未UI接线，不宣称586慢帧消除。

后续AppState须校验scope/wordsVersion/加载代次/loaded owner/集合身份/维护屏障/销毁；UI须合并刷新、可见性与错误状态。结果保持ID，避免在主线程为了少量集合解码整书；密集集合需有界视图。i18n新增/退休0，产品范围/schema不变。

## 当前执行

- 新增不可变PracticeCollectionRequest/Ids、native只读事务worker与必须isCurrent的prepare入口；后台错误不退回同步路径，obsolete结果/错误均返回null。结果只含ID，不传词条/连接/loader。
- 3项契约测试通过：输入源集合修改不影响快照、结果只读；520跨批反序重复/两集合独立；错书/尾缺失失败后可重读；启动前过期不派发、异步过期成功/错误丢弃、当前错误透传与真实worker重试。
- 真实50k联合4项8秒通过：反向50001 scope（含重复首ID）两非空集合均[50000,25001,1,1]，源SHA保持。请求快照916us，异步366448us，5ms主计时器73次；这是宿主事件循环证据，不是页面帧率/CPU提速，双非空扫描两次成本明确保留。证据performance_587/real50k.json。
- 最终六文件analysis exit0无问题；format六文件无改动；全量最终1696通过17跳过（3:52，exit0），Release正式入口16.1秒exit0。原全量54975 exit1、最终全量4731与Release84307 exit0均已收取终态，无并发原生构建。
- 下一步AppState与freePractice接线仍待：校验scope/version/loaded owner/加载代次/集合身份/维护及销毁；密集结果保持有界视图，加载错误与刷新合并独立处理。586冷慢帧仍未修复，主计划继续。

## 全量发现与接线边界

- 首次全量1695通过/17跳过/1失败（4:09，exit1），失败为learning_plan_settings_workflow固定词书测试清理临时目录时errno32：今日计划只读isolate仍持有数据库。保留build/learning-587-full.log与失败临时目录，不将失败当通过。
- 测试harness计数进行中的learningTodayPlanAsync；卸载UI后交替推进真实事件循环与测试pump，等读取结束再进入tearDown删除目录，10秒未结束明确失败。不重试删除、不吞异常、不改生产写入协议。
- 修复后设置流程与worker联合14项（5秒）通过。一次未加--no-pub的复测停在依赖解析，检查命令行后仅终止该次进程树；日志learning-587-recheck.log不作为测试证据，最终用learning-587-recheck-nopub.log。
- 接线补充：practice_page_helpers的_mergeWordCollections目前遍历两集合后才take12；密集收藏接线需在输出达到limit时停止，不能只创建分页视图又立即遍历它。现有PracticeSessionPage只识别IndexedWordEntries的完整异步snapshot，子集合应保持该完整内容路径，不能退化为lite词条直接启动。

## 验证命令与结论

- `flutter test --no-pub test/learning_plan_settings_workflow_test.dart test/practice_collection_worker_test.dart --reporter expanded`：14通过，5秒。
- 真实库设置REAL_50K_DATABASE及COLLECTION_WORKER_PROFILE_REPORT运行collection_matching_real50k_test.dart与worker测试：4通过，8秒；证据real50k.json。
- `flutter test --no-pub --reporter expanded`：1696通过17跳过，3:52；首次失败及依赖解析中止不计为通过。
- `dart analyze`与`dart format --output=none --set-exit-if-changed`覆盖新增三生产文件、worker测试、真实50k测试及harness：无问题/无格式改动。
- `CARGO_BUILD_JOBS=2 flutter build windows --release --no-pub --target lib/main.dart`：16.1秒，产物xianyushengxi.exe。尚未接入worker，不作为worker AOT或页面功能验证。
- i18n新增0/退休0；本轮无catalog/用户文本/AppI18n调用变化，未重跑相关脚本。PROJECT_DOMAIN检查范围/版本/schema无变化，无须改动。日志SHA与边界见performance_587/regression.json。
