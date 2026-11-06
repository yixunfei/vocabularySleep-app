# 计划584：集合身份扫描查询复用

- 日期：2026-11-06
- 状态：已完成
- 目标：降低非空任务/收藏同步标量扫描成本；保持范围、顺序、重复ID、缺失拒绝和身份规范化语义。

1. 复核544–547：已经避免整书词条解码且有word搜索前300持续帧证据，不重做既有实现。当前身份扫描仍O(n)、每500ID重建查询，未采用575主键查询经验。
2. 扩充现有真实50k专项为9次交替正反读取（前1预热），保存改前基线；完整匹配ID与模型参考一致。
3. 仅头部扫描改为NOT INDEXED主键IN与单调用最多两种批长prepared statement，finally释放；候选详情/持久key不变。若无收益撤销候选。
4. 覆盖末批缺失后重试、跨批重复/反序/错书/无索引，以及编辑后无陈旧结果；通过后全量、分析/格式、Release与原生稀疏集合帧采样。仍同步O(n)，不可宣称消除布局阻塞。

i18n新增/退休0，不改UI/catalog/AppI18n或schema/产品范围；完整50k恢复等待、随机定位、真机/IME/TTS/真实AI等门禁仍保留。

## 当前进度

- 候选已实现：主键IN头部查询、单调用prepared语句最多两形状/finally释放；候选详情和身份规则不变。
- 真实50k专项改前/改后通过，8样本中位203792.5→177182us；命中[1,25001,50000]、反序、history[1,50000]及源SHA一致。联合3项通过，新增尾批缺失后编辑/重读，继承无索引/错书/重复/分隔符身份对照。
- 三文件分析exit0；新增原生collection目标analysis session57930已exit0无问题，正式运行尚未启动。该目标通过真实toggleFavorite在小范围准备三个收藏，再实际选择/加载原词书六次，第一轮预热，记录原始帧和匹配ID；不同于直接SQL微基准。
- 全量测试session99309仍运行，日志build/learning-584-full.log；先收取终态，再顺序运行新原生Profile与正式Release，禁止与全量并发构建、勿重启活跃句柄。新目标用RUN_COLLECTION_PAGE_PROFILE=1和既有真实JSON/标记root环境变量。
- 发现后续问题：AppState.toggleFavorite/toggleTaskWord在正常原词书选择下用List<WordEntry>.from(_words)准备回滚快照，会遍历Indexed整书；本轮不混改，下一步需保持失败回滚和加载作用域语义后修复。
- 当前未提交，i18n新增/退休0；尚不宣称页面帧/整体计划完成。

- 全量session99309已exit0：1687通过/17条件跳过，4:20；原生session92480已exit0：Profile81.4秒/流程0:51、2项通过。独立校验原词书50000、三个收藏副本与[1,25001,50000]、SQL完整性/源JSON SHA均通过。
- 六次重载（第一预热）各36–41帧、时长0.745–0.867秒（含400ms等待）；已上报build/raster全部<=16.667ms，但阶段内buildStart最大间隔247.302ms，不能只凭零慢帧认定无主线程等待。无Timeline因果证据，间隔也含空闲/调度，不等于掉帧计数。整体同步扫描和交互门禁保留。
- Release session33638运行中，日志build/learning-584-release.log；先收取终态后更新最终文档/提交，不重启该句柄。源root见build/learning-584-root.txt，原始帧/SQL汇总已存performance_584。

## 最终验收

Release session33638已exit0，78.4秒；四文件格式、diff检查通过，所有本轮句柄结束。全量1687通过/17跳过、联合3项和真实原生2项均有效终态，分析4文件无问题。保留查询优化；单调用有界语句与finally不跨编辑保留数据，匹配语义与源库未变。生产文件原有大查询extension只局部修改，不混入拆分；循环缩进使diff扩大，实际新增行为仅头部prepare/NOT INDEXED/finally。

i18n新增/退休0，无UI/catalog/AppI18n调用变化，不重跑审计或历史清理。范围/schema/版本1.0.2+3不变。原生阶段零上报慢帧不作为无阻塞声明，下一步处理收藏/任务回滚时整书复制，再复核同步派生/帧间隔；主计划保持进行中。

证据：[改前](../docs/learning/performance_584/before.json)、[改后](../docs/learning/performance_584/after.json)、[页面与独立SQL](../docs/learning/performance_584/summary.json)、[验证](../docs/learning/performance_584/regression.json)。

## PLAN585覆盖补注（2026-11-06）

源码确认PracticePage.home分支在集合分组之前返回；584原生流程验证首页重载与直接AppState getter，未打开freePractice子页，不覆盖该子页的冷集合分组build。已有帧/SQL数据保持原事实，不能把首页零上报慢帧扩展为全部练习页面达标；后续专门补该路径。
