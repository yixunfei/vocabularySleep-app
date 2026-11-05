# 计划537：词库页面有界按需窗口

- 日期：2026-11-05
- 状态：已完成（本切片；PLAN_453及阶段2组合门禁仍进行中）
- 主线：PLAN_453 / PLAN_536发现的累计前缀缺口。

1. 建立远端题位跳转时页面请求limit过大的失败回归。
2. 页面采用60条按需页、最多4页LRU，列表逻辑长度保持全结果可达；查询/词书/版本改变时替换窗口。
3. 定位估算只遍历有限已测量行，不索引整本词书。验证缓存淘汰/重读、正反索引、边界和页面跳转。
4. 运行页面/全量测试、分析、i18n及真实50k原生搜索/滚动，更新证据后提交。

不改变搜索谓词、排序、当前词或点击语义。此处限制页面额外持有，完整加载词库和搜索快照仍是独立保留来源；数据库大OFFSET/游标成本另验，不能将本切片当阶段2全项完成。真机内存与帧率独立待验。

## 当前进度

原实现远端500词跳转回归失败：目标已可见，但最大limit=500（要求<=60），日志build/learning-537-before.log。已新增WordEntryWindow按需60条/4页缓存，查询签名或可见长度变化替换窗口；禁止隐式修改与短页快照，保留逻辑长度和全结果可达。行定位改为有限索引/测量映射，使用平均高度加已测量差值，不遍历整段词条。

页面library筛选7通过、窗口契约3通过；全量1586通过/3 opt-in跳过，3:58退出0。之后仅Map字面量与const/括号lint收敛，最终窗口3项再次通过；六文件分析0 error/warning、30条既有ui_smoke info，退出1，新增提示清零。i18n16478/1075审计、维护3520未引用/417旧source/15 ready及helper/插值0均通过，新增/退休0。

原生测试扩展可配置前缀（默认65，本次300），word/fuzzy均正反拖动并核对独立SQL顺序，所有四模式计时与详情/清空/快速输入仍保留。exec85392运行中，日志build/learning-537-native.log，根指针build/learning-537-root.txt。必须确认同句柄终态并独立核对，当前不算原生通过。本轮未完成正式发行构建，也未证明SQLite游标/大OFFSET成本或真机内存门槛。

## 原生长滚动发现搜索截断（必须继续处理）

exec85392已结束，退出1；Windows Profile构建91.6秒，测试3:50在word模式约第100行后连续10次拖动无进展。原始日志build/learning-537-native.log和build/learning-537-root.txt隔离库保留，不计原生通过。独立SQL参考已取得360条，非词库匹配不足。

直接源码根因：`AppState._queryWordbookSearch`未显式传limit；`DatabaseWordbookRepository.searchWordsLiteAsync`默认limit=100；worker `_searchWordbookLite`返回`totalCount: entries.length`。因此可见总数/搜索scope实际均截到100；PLAN_533前65条验证没有覆盖此边界。不能把本轮失败归于分页手势或扩大测试超时，也不能只改页面totalCount而仍令scope/跳转/练习只看到100条。

下一步必须扩展本切片：完整、稳定顺序的轻量结果身份投影与有界词条页分离，AppState的visibleWords/scope仍完整可达，当前词成员判断不能隐式遍历并hydrate全部结果。优先让后台返回完整匹配ID/数量及有限首批lite行；后续按ID有界取数并保持顺序，代次切换丢弃旧投影。避免简单把默认limit恢复100000或全量WordEntry来“修好”测试。需补>100匹配、末页/回滚/查询代际/当前词作用域回归，再重跑原生300条正反滚动。

当前生产页有界窗口代码与测试尚未提交；全量1586通过是在发现搜索截断前的页面改动上取得，只证明既有回归没有覆盖此缺陷。阶段2窗口/游标仍未完成；此切片继续进行中。无运行中的工具句柄，无新原生运行应重复轮询。

## 完整ID投影实现与复验中

后台搜索在同一读事务返回完整有序ID/数量和至多100条首批，AppState明确请求60条；SearchWordEntries以60条页/4页LRU按主键加载，成员和定位使用ID索引，页面复用WordEntryWindow。定向23项通过，新增305条末页/完整scope及数据库顺序/隔离回归；又补50k ID投影/seed/淘汰反读测试，待全量运行。

原生ids运行exec2691退出1，构建86.8秒，测试5:29在模糊模式等待首行可见超时，日志build/learning-537-ids.log；完整scope恢复后当前词自动定位可使首条离开视口。保留现场，测试现改为独立SQL匹配ID校验已呈现行，再回顶核对首行，未改变生产自动定位语义。新运行exec64055，日志build/learning-537-follow.log、根指针build/learning-537-follow-root.txt，尚未终态，不计通过。13文件分析0 error/warning、6 info（其中新增null-aware风格1项待修，既有构造5项），退出1。

## 原生完整scope的远距离定位缺陷（继续修复）

follow运行exec64055在10分钟超时，11:04报告失败；驱动退出0且尾部出现All tests passed，但失败断言优先，绝不算通过。getMemoryUsage记录Dart heapUsage=4614194992；AOT禁用getStack，未获取调用栈。日志/VM JSON保留build/learning-537-follow*。完整scope恢复后当前词可位于约28k模糊匹配的远端，原可变高SliverList沿未知前缀布局；同时发现_ensureVisibleItemCount在需求已满足时仍扩20条。

新增远端center锚点：距离超过200条时以目标为正向sliver起点，之前的条目用反向sliver惰性展示，避免布局整个前缀；普通顺序滚动保持，回顶重置锚点，查询代次阻止旧定位回调。修复已满足数量仍扩容。50k末词跳转/反向上一词/回顶测试通过，页limit<=60，跳转请求<=10、回顶后<=15；library联合7通过。初次编辑括号编译失败已修并保留日志，不当业务失败复现。

新原生exec37454运行中，build/learning-537-anchor.log、learning-537-anchor-root.txt；尚未验收。全量、最终分析、i18n、真实原生300条正反滚动必须完成后再提交。远端锚点使用局部滚动坐标，测试回顶改为实际回顶按钮；真机触摸与长时内存仍待独立验证。

## 最终验收（2026-11-06）

- exec37454终态退出0，9:06测试通过，Profile构建99.5秒；原始JSON及独立SQL验证见[performance_537](../docs/learning/performance_537/verification.json)。word/fuzzy分别302/297次正向拖动，反向覆盖首300条；四模式200有效样本p95命中/未命中分别381.848/370.567、249.957/237.478、392.675/378.288、396.899/382.760ms，含防抖。50000唯一词/integrity通过，桌面integration_test插件提示保留。
- 全量`flutter test --no-pub`1589通过/3 opt-in跳过（4:33，exec65317退出0）；收尾定向18通过（exec20292），覆盖305条尾页/currentWord、50k末词跳转/反向/回顶及查询代次。14文件分析+提取组件/ui_smoke复查无error/warning，仅AppState5及ui_smoke30既有info，退出1；新增提示清零。
- `flutter build windows --release --no-pub --target lib/main.dart`107.1秒通过（exec13545退出0）。原生通过后仅提取测量组件、修正负向coarse-scroll clamp及key/类型lint，最终全量/定向/Release覆盖；不伪称原生是这些微调后的重新采样。未生成新Android包或验证真机。
- i18n审计16478 keys/1075 placeholders一致；维护3520未引用/417旧source/15 ready、fatal0；旧helper和catalog插值rg均0匹配（退出1表示无匹配），新增/退休0。格式/差异检查通过；未处理历史文案债务。PROJECT_DOMAIN范围/版本核对无需改动。
- 成功回滚阶段VM heapUsage=94930064 bytes，失败时4614194992 bytes；是不同阶段的单次诊断值，不能当峰值/百分比收益/真机门禁。完整已加载词库仍保留，ID及位置索引O(n)，无搜索路径游标/大OFFSET和长时内存仍待后续切片。
- [回归及日志SHA记录](../docs/learning/performance_537/regression.json)。失败/编译错误/超时记录保留；当前无运行中的测试句柄。本轮不涉及真实AI请求、schema迁移、旧owner兼容。
