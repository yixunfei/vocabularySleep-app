# 计划596：启动剩余停顿分段诊断

- 日期：2026-11-06
- 状态：已完成（定位诊断；保存优化另续）
- 负责人：Codex

## 目标与步骤
1. 对595整体启动最大162ms计时器间隔分段归因，区分后台等待、同步复制/设置写入、通知、首帧和其他启动工作。
2. 复用仅显式Profile开启的LearningPerformanceTrace，加入静态阶段标签；采集计时器间隔绝对时间，与Timeline对齐。
3. 真实50k密集收藏原生重跑并独立验证完整内容与源库；保留冷raster和等待事实。检查Timeline完整性后才归因，不将重叠异步跨度相加。
4. 按证据决定是否有可定位的同步热点；更新changelog、453与验收记录。诊断包装不改变业务顺序、持久化或队列。

## 边界
- Trace默认关闭，Release关闭，标签不含用户内容。无新UI文案/i18n key、schema或范围变更。
- 单次Windows计时不是p95、Android或峰值内存证明；无法归因的间隔明确保留，不用猜测替代测量。

## 测量过程与失败记录
- 初稿批量替换误触startup另一处Future.wait，格式/编译失败，已恢复无关调用；27项启动/恢复专项随后通过。新增细分后10项集合专项与10项SettingsService通过。
- 首轮原生79.9秒构建/1:05流程两项通过，独立完整内容通过，但Timeline只保留末段34428事件，启动阶段已被覆盖；分析器明确拒绝归因，[ring_failure](../docs/learning/performance_596/ring_failure.json)保存范围和SHA。
- driver新增显式LEARNING_TRACE_STREAM=1模式：收集Timeline事件流，再以最终ring补齐尾部、按完整事件JSON去重；旧driver默认行为保持。第二轮16.1秒构建/1:06流程两项通过，保留361263事件，全部启动必需跨度匹配。
- 第二轮分析器最初把两个跨“就绪”边界的合法wordbook加载当错误；已改为仅要求启动必需跨度完整，其他背景跨度显式crossesCompletion，保留原失败日志。5项Python校验覆盖缺失阶段、跨界、非法间隔与不完整保存分段。

## 诊断结果
- [第一份完整Trace](../docs/learning/performance_596/first_stream_startup.json)：启动5.552秒，最大间隔137.067ms；收藏保存129.811ms、复制3.905ms，与长间隔对齐。启动帧最大build37.353ms/raster80.941ms，不可外推此前七个页面阶段的零慢build结论。
- 再细分SettingsService的原保存流程，最终Profile79.9秒/1:11两项通过，[最终Trace](../docs/learning/performance_596/final_startup.json)383067事件、完整必需跨度。启动5.512秒/538次timer响应，最大间隔105.513ms，收藏保存99.542ms：整理排序21.403ms、JSON编码21.836ms、settings写入56.295ms。最大build30.913ms/raster82.418ms仍存在。
- 结论：最终样本收藏保存是可定位同步热点；CPU序列化与数据库设置写入都需要处理，不能仅再优化读取。两次Trace有开销和样本波动，不将129→99ms宣称产品优化；没有595原间隔时间戳，不能倒推其162ms全部同因。
- 三次真实50000源词/收藏副本、字段/Review完整内容SHA、SQL integrity与源SHA独立通过。原始Trace保留隔离根目录及SHA，报告见performance_596。无原数据改写。
- 下一步：围绕集合设置序列化与写入制定实现，保留595代次/屏障/数据库变化保护和完整修复语义；不得因后台保存而让旧结果覆盖新任务，也不能仅省略必要写入冒充提速。首次绘制、完整Review等待及外部门禁另续。

## 验证边界
- 正式Windows Release（lib/main.dart、--no-pub、CARGO_BUILD_JOBS=2）74.1秒通过；日志/app.so SHA见[regression](../docs/learning/performance_596/regression.json)。
- 实际收藏设置JSON为5,158,699 UTF-8字节、50000身份，长度分布见[payload](../docs/learning/performance_596/payload.json)。写入跨度包括绑定/SQLite执行，不把56.295ms全部断言为磁盘耗时。
- 5文件分析0 error/warning，3条既有startup函数变量info（exit1）；格式/diff通过。i18n新增/退休0，无UI调用或catalog修改，不重跑文案审计。
- 本轮仅诊断包装，不重复整个1750项套件；最近全量仍为595的1750通过18跳过。27项启动/恢复、10项后续集合、10项设置和5项Python为本轮实际执行结果。
- PROJECT_DOMAIN范围、1.0.2+3及schema不变；Trace默认关闭且Release关闭。
