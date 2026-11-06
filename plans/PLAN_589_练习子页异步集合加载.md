# 计划589：练习子页异步集合加载

- 日期：2026-11-06
- 状态：已完成（本场景同步构建阻塞收口；整体门禁继续）
- 目标：freePractice/progress移除build内同步集合扫描，使用588结果；首页不启动集合查询。

1. 独立加载器串行合并刷新，可见性/销毁/过期拒绝、null重试、当前错误手动重试。子页加载/错误/成功独立呈现，复用现有页面结构。
2. 启动前检查结果，轮换集合使用准备结果，不重新同步读取getter；Indexed集合完整预览/选定批次在后台准备，错误可重试，不提前显示空集合。
3. 推荐合并达到12项即停止，Indexed包含检查使用ID索引，保持排序/去重/锚点语义。
4. 控制器及页面测试覆盖刷新合并、隐藏/恢复、失败重试、过期点击、同步getter禁止、密集分页；真实50k六次冷打开按实际内容就绪采样，对照586慢帧；全量、分析、格式、Release及i18n审计。
5. 新增错误文案1 key，七语言CSV与registry同步。当前仓库运行时直接读取CSV，无独立七语言JSON文件；不新增另一套目录。退休0，不处理历史无引用债务。

风险：父build刷新导致重复查询、启动分支绕回旧getter、密集视图被全量遍历。保持会话/轮换持久化语义，原生帧验证前不称卡顿已修复。DESIGN.md仅Web建议，不用于Flutter视觉重构。

## 执行与已处理回归

- 新增PracticeCollectionLoader与PracticeCollectionsGate，子页从588读取，首页不读取。刷新串行合并、隐藏/销毁拒绝结果、null重试/显式错误重试；启动等待完整内容且返回时检查页面可见性与scope有效性。
- 保留加载前子树与滚动/展开状态，但加载时Offstage/TickerMode关闭并冻结builder，不用过期集合再次构建。原预测展开用例暴露拆除子树问题，已回归通过。
- 轮换使用已准备集合；Indexed收藏/任务选定批次后台读取完整内容后才推进游标，并重检预览起点，失败重试不跳过一轮。2000密集收藏实际页面读页<10、失败后游标0、重试同一批ID且会话保留Full content原始文本；未调用同步集合getter。
- 推荐合并12项提前终止；Indexed包含检查与AppState既有ID索引语义一致。Review预览先异步完整snapshot后打开，避免页面入口立即遍历SQL分页视图。
- 首次全量1708通过/17跳过/5失败（4:06），为横屏+键盘+2x文字的新加载区域溢出；加载/错误区域改可滚动并固定重试按钮≥48dp，七语言新增用例及原无障碍流程通过。随后全量1721通过17跳过（4:27），之后补启动游标顺序修复，不能作为最终代码全量证据。
- 修复后50项联合7秒通过；启动失败重试加强后13项页面测试2秒通过。测试初始化移到runAsync并用NoSyncHarness创建正确owner，保留初次测试编写错误日志；一次模拟时钟初始化悬挂，确认准确进程树后终止该次运行（session73873 exit1），未操作其他进程。
- i18n新增1/退休0，16479 catalog/1075占位key，fatal及params缺失0；维护报告3520未引用/417旧source/15可退休为原债务，未删除；旧helper与Dart插值扫描均exit1无命中。当前CSV是运行时源，registry含七语言，无独立locale JSON文件。
- 原生目标改为等待practice-collections-ready再采样完成，直接验证Scope里的结果，冷路径不调用同步getter；新root指针build/learning-589-root.txt，session38756已exit0，Profile89.1秒、运行0:54、2项通过，日志learning-589-native.log。

## 原生与当前收口

- 六次冷子页324帧，逐次最大build 2901/2939/2428/2335/1849/2006us，build>16.667ms为0；对照586六次各一个164–167ms慢build。最大buildStart间隔178532→26950us。本场景同步构建阻塞已移出UI，未把结果预热后再打开。
- 首轮raster仍有29332us慢帧（对照31939us），后续最大raster≤1931us；保留原始慢帧。阶段墙钟604415–656181us，含等待真实内容就绪及400ms停留，不宣称加载延迟/CPU/p95或真机完成。首页reload仍有最大245038us帧间隔，不作阻塞归因。
- 独立sourceWords50000/收藏副本3/匹配[1,25001,50000]/SQL integrity ok/源SHA33232279d8ba053f8e4668da909702cedccf6038441e96f8db737474b77cdc5d通过；复用586/summarize_cold.py完整核对原始frame字段/阶段及SQL，comparison脚本核对前后数据一致与0慢build。证据performance_589/native.json、summary.json、comparison.json。
- 最终代码全量session15764已exit0，1721通过17跳过（4:11），日志learning-589-full-verified.log；前一全量45486已exit0，但之后修改启动完整准备/游标顺序，故只保留为中间证据。原生已结束才启动最终全量，随后Release80927已exit0（79.5秒），所有句柄终态已收取。
- 启动函数包含模块门禁、异步准备前后校验、游标推进及路由编排，略超通常100行建议；暂保留同一流程便于验证写入时序，未扩散到会话判题或持久答案协议。Review完整内容读取移到后台，排序/计数仍是已加载对象上的现有逻辑；未宣称所有页面全量性能达标。

## 最终命令与边界

- `flutter test --no-pub test/practice_collections_page_test.dart test/practice_collection_loader_test.dart test/learning_goal_management_accessibility_test.dart test/app_state_collections_async_test.dart test/learning_plan_settings_workflow_test.dart --reporter expanded`：阶段联合50项7秒；随后加强游标失败重试用例，单独page文件13项2秒通过。
- `flutter test --no-pub --reporter expanded`：最终1721通过17跳过，4:11；之前失败及中间全量不替代最终结果。
- 11个本轮Dart文件`dart analyze`无问题，`dart format --output=none --set-exit-if-changed`通过，`git diff --check`通过；主体加载器/门禁独立，不重构既有巨文件。
- 新标记隔离root、PROFILE_DATASET=real50k、REAL_50K_SOURCE固定JSON、RUN_COLLECTION_PAGE_PROFILE=1/RUN_COLLECTION_COLD_SUBPAGE=1，`flutter drive --profile --no-pub -d windows --driver integration_test/support/learning_profile_driver.dart --target integration_test/learning_collection_page_profile_test.dart`：Profile89.1秒、运行54秒，2项通过。
- `python docs/learning/performance_586/summarize_cold.py <root> <source>`独立原始帧/SQL/SHA通过；`python docs/learning/performance_589/compare_cold.py`前后数据一致且冷阶段0慢build通过。
- `CARGO_BUILD_JOBS=2 flutter build windows --release --no-pub --target lib/main.dart`：79.5秒，正式xianyushengxi.exe通过；未部署/发布或操作模拟器。
- `node scripts/audit_i18n_placeholders.js`、`node scripts/maintain_i18n_catalog.js --limit 20`、旧helper/Dart插值两项rg扫描均按前述结果收口；新增key为practice.collections.load_failed，七语言全部被运行时读取，无退休/瘦身。
- 版本1.0.2+3/产品范围/schema保持，PROJECT_DOMAIN与当前基线一致无需改动。真实50k冷打开只证明本场景UI构建不再同步扫描；首轮raster仍慢、首页reload间隔未归因、完整恢复墙钟/其他页面与持续帧/Android/IME/TTS/真实AI继续保留。下一步先对主计划剩余项逐项核对证据，不重复已通过场景冒充整体进展。
- 日志SHA与验证范围见performance_589/regression.json；所有用户既有未提交脚本/词库保留。
