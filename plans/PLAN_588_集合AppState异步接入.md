# 计划588：集合AppState异步接入

- 日期：2026-11-06
- 状态：已完成（AppState入口；产品页面接线与冷帧验证继续）
- 目标：接入587后台集合查询，建立可检查是否仍有效的结果，供后续freePractice异步加载使用。

1. 捕获scope、wordsVersion、加载代次、selected/loaded owner、任务/收藏集合身份及内容；校验维护/导入/提交屏障与销毁。启动前不就绪返回null，完成后过期成功/错误丢弃，当前错误透传。
2. native文件数据库的Indexed scope使用只读worker；结果构建按ID分页的IndexedWordEntries并提供完整异步snapshot，不在返回时解码所有匹配词。小词表保留原有完整对象并显式compute匹配；内存/自定义仓库也显式compute索引，不因SQL错误回退。
3. 暂不发布旧同步getter缓存，避免污染原路径；结果携带isCurrent检查供UI在展示/启动前重检。集合public getter允许原地变更，因此不能只看Set身份。
4. 测试原集合语义/完整字段、同书重载/切书/原地集合变更/销毁、当前和过期错误/重试、密集Indexed零初始解码/有界页与完整snapshot；定向分析/格式/全量/Release。
5. 后续UI合并刷新/可见性/错误重试、推荐合并限制迭代量及586原生冷帧复测；本切片不宣称页面卡顿已修复。i18n新增/退休0，范围/版本/schema不变。

风险：后台SQL与主线程集合状态不同步，必须在完成及使用前检查；分页结果只能用于当前作用域，启动会话使用完整snapshot；不改变备份/持久化/判题协议。

## 已发现并处理

- 小完整词条在无gloss时用rawContent参与集合身份，而lite行不能代表该完整身份。原小词表同步getter直接匹配原词条；因此此类scope继续按原对象compute索引并返回原对象，不强制套SQL。新增无gloss原始内容用例；不修改原有收藏身份规则。
- 既有loadWordbookSnapshotInBackground实际是lite快照；新集合路径不能用它证明完整内容。密集测试准确指出rawContent从Full detail变为Meaning。新增loadPracticeCollectionSnapshot复用getFullWordsByIds（100ID分批、同只读事务、逐ID核对owner/缺失/顺序），保留原始内容及字段回填；不改变原通用快照。
- 8个AppState/完整快照新用例与worker/今日计划/重载联合50项通过（3秒）；密集2000收藏返回时读页0，访问20个分散位置读页20且缓存≤240，完整snapshot逐条toJsonMap一致；重复/错书/缺失失败后重试通过。
- 真实50k完整快照2770443us；50000ID顺序与完整内容SHA 5e2103c88123702583fcb6eb78012ac493506d0fa341b716b90b8810df7dbffa匹配冻结基线，源库SHA f37618fd790c43451d880590836ceab3f8510719a2a2669b17de3db2ecaacdc5保持，专项1项12秒通过。仅宿主内容验证，不宣称页面帧率/CPU改进。
- 初次测试使用不存在的toJson方法编译失败，修为toJsonMap；后续身份与精简快照失败如上保留日志。七文件analysis exit0、0 error/warning、5条已核对既有constructor info。
- 首次全量发现ui_smoke_test的implements AppState替身缺少新增practiceCollectionsAsync，文件编译失败（1522通过/17跳过/1失败，4:13）；补充明确的集合结果与有效性检查，替身单文件分析exit0、0 error/warning、30条既有info。定向182项56秒通过，最终全量1704通过17跳过（3:58）；首次85525 exit1、最终70405 exit0均收取终态，随后Release8739 exit0（71.6秒），未并发原生构建。
- UI接线后的586复测须等集合结果真正显示再结束冷打开采样；不能只等待PracticePage路由存在、随后调用同步getter验证而提前预热。首页保持无集合读取，完整会话仍需使用snapshot后再启动。
- 下一步接线还有启动边界：_openPracticeSession的轮换分支会重新调用practiceBatchSourceWords，收藏/任务来源仍会触发同步getter；须在检查prepared.isCurrent后使用已准备的集合，不能只修build。_containsWordEntry对Indexed范围的线性查找和_mergeWordCollections的全量遍历也须检查；不改轮换顺序/锚点/游标语义。

## 验证命令与范围

- `flutter test --no-pub test/app_state_collections_async_test.dart test/practice_collection_worker_test.dart test/app_state_today_plan_async_test.dart test/app_state_wordbook_reload_test.dart --reporter expanded`：50项通过。
- REAL_50K_DATABASE指向既有只读源库、COLLECTION_SNAPSHOT_REPORT指定报告，运行`flutter test --no-pub test/collection_matching_real50k_test.dart --reporter expanded`：1项12秒通过，完整内容SHA见real50k.json。
- `flutter test --no-pub test/ui_smoke_test.dart --reporter expanded`：182项56秒通过；`flutter test --no-pub --reporter expanded`：1704通过17跳过，3:58。
- `dart analyze`覆盖三新增生产文件、worker/AppState及三测试文件：0 error/warning、35既有info（分七文件与smoke两命令exit0）。`dart format`八文件通过，`git diff --check`通过。
- `CARGO_BUILD_JOBS=2 flutter build windows --release --no-pub --target lib/main.dart`：71.6秒，正式入口产物xianyushengxi.exe；不作为尚未接线的worker页面/AOT功能验证。
- i18n新增0/退休0，无catalog/可见文本/AppI18n调用变更，未重跑相关脚本。PROJECT_DOMAIN检查范围/版本/schema保持；未动其他用户脚本/数据。源码保留既有AppState巨文件结构，仅增加import/part/入口，主体放入独立文件，未扩大主类职责实现。
- 证据及日志SHA：docs/learning/performance_588/regression.json。整体PLAN_453仍进行中，Android/IME/TTS/真实AI及其他性能门禁保留。
