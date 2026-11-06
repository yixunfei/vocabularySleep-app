# 计划600：完整Review准备等待分段定位

- 日期：2026-11-06
- 状态：已完成（诊断切片；PLAN_453继续）
- 负责人：Codex

## 目标与步骤
1. 599重复完整Review就绪p95约3.322秒；当前入口先await IndexedWordEntries.snapshot，再打开页面与后台排序。保留完整内容，不先改为lite或缩小队列。
2. 核对现有Trace覆盖；补显式Profile且默认/Release关闭的静态阶段：入口完整快照等待、worker全程/批读、完整词条SQL取行/解码压缩/字段回退、Review排序准备。
3. 两次新隔离根原生Profile（首轮与复核），每次保留完整50000内容/字段/副本/SQL/素材SHA；流式Trace避免ring截断。聚合500批时明确同线程和嵌套关系，不将跨线程/嵌套跨度相加成墙钟。
4. 专项回归、分析/格式、正式Release（产品文件有诊断包装）；以证据确定下一项实现，先CHANGELOG再453并提交。本切片不预设提速结论。

## 边界
- 不缓存整份50000词条绕过599释放契约，不删raw/自定义字段，不改变完整快照或恢复/事务语义。
- UI快照等待与worker、SQL/解码为嵌套阶段；批间/传递/导航余量不能直接当成某个CPU函数成本。
- 不处理canonical迁移/旧owner兼容、真机/IME/TTS/真实AI；i18n新增退休0，无文案调用变更，不清历史债务。

## 当前证据与既有工作的区别
- 599保留的ring尾段没有learning标签；本轮补标签并显式流式保留，未从缺失Trace推断归因。原非Indexed同步入口仍不增加await，开关默认/Release关闭。
- 35项集合/Review专项、6文件分析无问题；分析器4项校验通过，拒绝缺批次、跨线程、重叠子阶段及截断Trace。
- 第一轮实际Review就绪3.220195秒；入口快照3.170918秒，worker3.028156秒，500批总3.019779秒；其中SQL/取行0.450946秒、解码压缩2.562084秒，子表回退0批；排序准备15.089ms。worker外层差142.762ms包含调度/传递/校验，不冒称纯传递。
- 582已有宿主Row/Map比较且不采用直接Row，583已完成字段key有界缓存，570/571已有文本缓存与逐词派生；本轮新增的是当前Review实际入口AOT归因，不将这些已完成工作重新列为待办。后续应围绕fromMap内部JSON/字段构造的具体重复成本提出新假设，不能再次仅比较Row/Map或重复增加同一缓存。

## 最终验收
- 复核轮就绪3.160423秒、快照3.117496秒、worker2.978571秒；500批2.969219秒，SQL443.433ms、解码压缩2519.722ms、字段回退0批、排序20.629ms。两轮方向一致，下一项明确为完整词条解码内部成本，而非继续修已经很小的排序。
- 两轮构建91.8/17.6秒，流程1:12/1:05，各两项通过；全50000源词/收藏副本/字段/Review内容/SQL/源SHA独立验证。原始报告/完整流式Trace留隔离根并记录SHA，[首轮](../docs/learning/performance_600/first_wait.json)、[复核](../docs/learning/performance_600/repeat_wait.json)。
- `flutter test --no-pub`指定5文件35项通过；6文件`flutter analyze --no-pub`无问题、format/diff通过；`python -B -m unittest discover -s docs/learning/performance_600 -p test_summarize_review_wait.py`4项通过。正式`flutter build windows --release --no-pub --target lib/main.dart`78.4秒/exit0，[回归](../docs/learning/performance_600/regression.json)保留日志及app.so SHA。
- 诊断包装未重复全量（最近实际598为1757/19）；PROJECT_DOMAIN范围/schema/版本不变，i18n新增/退休0且无文案调用变更，不重跑文案审计或清历史债务。先CHANGELOG后453；保留无关未提交文件。其他主计划门禁继续。
