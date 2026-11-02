# 真实50k查询与Windows原生页面基线

对应[PLAN_525](../../plans/PLAN_525_真实50k查询与原生页面采样.md)，1.0.2+3。已完成Windows真实50k查询及三题型原生基线；主计划与设备门槛仍进行中。

## 数据与方法

使用[PLAN_524来源与导入报告](LEARNING_REAL_50K_BASELINE_20261102.md)的固定ECDICT真实50k样本；每轮先校验SHA256，再经生产异步文件导入创建独立数据库。不修改内置15k资源或用户库。Windows原生采样沿用既有30轮框架，前5轮预热、后25轮统计；预置1500条进度，闪卡每轮2题、选择/拼写每轮3题。

查询调用生产数据库服务，导入后同连接采样，包含结果断言。首尾100条、末页长词命中、word/meaning/fuzzy/all无结果搜索、不同词详情补全均预热5次再记录25次。该口径为热缓存且含断言开销；无结果查询会扫描至末尾，不能概括所有搜索词的分布。详情补全每次使用不同词。选择并加载50k的单次调用另列，不计算单次p95。

页面计时包含测试轮询和强制帧；退出包含400ms等待。帧摘要覆盖导航/答题/退出等全部阶段。Debug仅检查特定页面State经GC的数量与writer关闭，不证明全堆无泄漏。拼写额外记录最后文本输入连接交接前后，避免隐藏Flutter框架缓存。Profile只记录RSS观察点，不将其当峰值。

## 已验证结果

三次Profile及一次拼写Debug均完成30轮。闪卡60回执、客观题各90回执；全部题型和客观正确性核对通过，每次历史30、outbox/lease清空、SQLite完整性ok。独立只读检查还确认每库真实词书50,000行及归一唯一词50,000个，见[核对结果](performance_525/verification.json)。完整逐帧/查询/堆观察JSON在同目录，各次有效样本25条。

| Profile题型 | 进入可操作p95 ms | 下一题p95 ms | 判断反馈p95 ms | 全阶段build p95 ms | build最大ms | 选择并加载单次ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 闪卡 | 117.028 | 80.390 | — | 23.618 | 36.044 | 2070.075 |
| 选择 | 117.224 | 89.532 | 34.198 | 21.160 | 37.354 | 2175.164 |
| 拼写 | 121.036 | 91.652 | 38.242 | 20.656 | 43.225 | 2108.871 |

三份Profile查询p95范围：首100条2.535–2.927ms、末页100条3.911–4.661ms、长词命中145.025–154.276ms、word未命中135.135–148.843ms、meaning未命中163.419–166.140ms、fuzzy未命中158.100–184.010ms、all未命中168.542–176.486ms、不同词补全0.681–0.758ms。每次查询单独记录分布，未把三个run混合计算p95。独立EXPLAIN显示词搜索使用idx_words_sort_index按词书扫描；这是后续查询方案实验的线索，不能仅凭此断言索引损坏。

Profile导入单次48.079412/48.781317/50.513487秒。选择并加载约2.1秒；本指标包含显式selectWordbook和loadSelectedWordbook两个调用，不等同冷启或首帧。三题型下一题p95均低于100ms，但全阶段帧构建p95约20.656–23.618ms，不能宣称没有慢帧或完成移动端性能验收。下一步优先归因50k全量加载、页面慢帧和包含搜索成本，再验证候选优化。

拼写Debug在5/15/25/30轮及关闭writer后均有1个页面State，输入连接交接后为0；writer关闭后为0，延续PLAN_523的框架最后连接边界，无逐轮累积页面证据。GC堆从269,519,680至286,520,928 bytes，不把约17MB变化解释为已证明泄漏或完全稳定。Profile首/末RSS分别为闪卡407,945,216→366,804,992，选择426,246,144→379,854,848，拼写408,678,400→377,389,056 bytes；仅观察点。

三个Profile日志均有既有integration_test插件探测提示，实际driver结果、page-profile.json及独立DB核对均成功。闪卡日志另有一次引擎帧时序36µs纠正提示，帧统计保留原始结果；JSON的errors=0指测试未抛出业务/Widget异常，不表示平台日志毫无提示。失败轮详见[失败记录](performance_525/failed-runs.json)。

## 复现

设置 `RUN_NATIVE_PAGE_PROFILE=1`、`PROFILE_DATASET=real50k`、`REAL_50K_SOURCE=K:/wordbook_samples/learning_524/en_zh_ecdict_real_50000.json`、`PROFILE_QUESTION_TYPE=flashcard|meaning_choice|spelling`，按既有sandbox规范创建含`.practice-process-test`标记的新目录，设置`PRACTICE_PROCESS_TEST_BASE`与`PRACTICE_PROCESS_TEST_ROOT`。

- Profile：`flutter drive --no-pub -d windows --profile --target integration_test/learning_page_profile_test.dart --driver integration_test/support/learning_profile_driver.dart`。
- Debug：`flutter test --no-pub -d windows integration_test/learning_page_profile_test.dart --reporter expanded`。
- 每次均使用新目录；默认不设置PROFILE_DATASET时仍使用原内置15k路径。

最终两文件分析无问题、格式/差异通过；默认15k Debug另行30轮、60回执/30历史、最终State和writer均0，见[默认入口回归](performance_525/default15k-regression.json)。该次有并行验证，仅作功能回归，不列性能对照。未修改运行时，不重跑无关全量Flutter测试或发行构建。

## 失败诊断与限制

首轮在查询身份断言失败：末页短词`ze`按包含搜索命中613条，默认100条窗口不包含末页本词。独立SQLite核对确认检索列正常，是测试错误假设。改用末页至少5字母词，固定样本最多4条匹配，保持生产查询窗口与逻辑。旧失败库/log保留；失败轮不纳入性能结果。第二轮随机英文串在fuzzy字符子序列模式真实命中11条详情，空结果假设再次不成立；改为独立SQL已确认零命中的`龘龘龘龘龘龘`。两次均未修改生产搜索规则。首次静态分析一条大括号info已修正。

本机非独占性能实验环境；不同来源、字段结构的15k/50k不直接作为规模增长收益对照。本轮不覆盖Android真机、系统键盘/读屏/触控、TTS硬件或真实AI服务；不处理旧迁移兼容。i18n新增/退休0，无生产功能、版本或范围变化。
