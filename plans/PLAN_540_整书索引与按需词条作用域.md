# 计划540：整书索引与按需词条作用域

- 日期：2026-11-06
- 状态：已完成（本切片；主计划仍进行中）
- 主线：PLAN_453阶段2；延续537–539。

## 目标
显式加载大词库保持全部词位/学习scope可达，但不在发布时解码并持有整书WordEntry。后台返回完整有序ID与有限首批，主isolate按60条/4页查询。去除该显式全书入口的100000隐式截断；普通有界查询保持limit/offset。

## 步骤
1. 将搜索专属按需列表提升为通用索引列表，提供完整ID/成员位置。后台增加整书索引读取；Repository宽请求返回按需列表，小请求保持有界读取。
2. AppState发布/进度/报告只读ID的路径使用投影，避免立即解码；今天计划与调度按ID选候选，仅为必要新词/到期词读取内容，保持排序、计数、配额和重复ID语义。
3. 审计播放/练习消费者，对明确全量输出与内部无谓物化分别验证，不以60条截断替代完整scope。
4. 覆盖完整数量、分页/末词/缓存/查询失效、今日计划与调度同义、真实50k发布/内存及原生页面回归。全量/分析/构建通过后更新changelog、主计划并提交。

## 边界
ID/位置索引仍O(n)标量；明确要求无限复习/批量输出可能产生完整内容，不宣称所有操作常数内存。持久化/恢复仍须完整题目集合，不改schema或SM-2规则。原始数据/旧改动保留，真机/在线AI和用户暂缓迁移兼容不计本切片完成。若发现懒列表跨数据库变更的生命周期风险，必须在提交前解决或显式保留本切片未完成。

## 实施过程与失败记录（历史，当前结论见末节）

- 已将SearchWordEntries重命名为IndexedWordEntries，未保留兼容别名；宽getWordsLiteAsync通过后台完整ID/首60条投影返回按需列表，明确整书入口传-1代替100000，普通limit/offset保持。
- AppState进度/报告/成员/定位读取ID投影；今日计划改为ID→位置映射，调度对索引列表只解码必要新词/到期词，预测按ID计数。保留重复ID最后条目、排序/配额语义。
- 初次导入置于library指令前导致编译失败，已修正；build/learning-540-first.log保留。随后56项启动/重载/并发加载/窗口/worker/调度/今日计划通过，build/learning-540-target.log。新增真实SQLite2000词“显式加载→进度报告→今日计划”未新增页读取，初始最多60条；末词与当前词访问只追加一页，仍<=240。该测试加既有随机计划对照共11通过，build/learning-540-bounds.log。
- **当时尚未解决、禁止当时提交（现已修复，见最终验收）**：preparePlay后删除未缓存的第1201词，旧播放列表按ID读页缺项抛StateError。新增回归`prepared playback retains its original scope across deletion`确实失败，build/learning-540-lifecycle-before.log，终态退出1。此前完整lite列表天然保留旧scope，不能让惰性化破坏它。当前没有运行句柄，未跑最终全量/原生50k/Release，不算540完成。
- 下一步先处理会话稳定快照：审计_preparePlayImpl/_startPlaySession/_syncPlaybackToSelectedWordbook与练习会话持有；需要在播放准备/启动前异步获取稳定所选ID内容，或有同等寿命隔离的方案。不要在UI线程强制同步遍历50k来补错，也不要删除失败测试/吞掉短页/返回错位词。稳定快照若仍需全量内容，须如实记录会话内存边界，不能宣称全局常数内存。
- 另有消费者待查：_practiceEntriesFromWords按完整词表建立两张映射，集合/词道派生仍可能逐条扫描；焦点仅有word文本时还走_words.indexWhere。应继续减少无谓解码并保持旧排序/同形词/追踪身份语义。去重/未知ID/DB代次失效、>100k完整性、50k实际发布与页面性能均需补验证。
- 当前所有540改动未提交，上一稳定提交e830814c；主计划仍进行中。旧迁移/兼容继续暂缓，未使用真机或真实AI。

## 2026-11-06 继续实施：稳定快照与派生审计

- 已修复上述失败：IndexedWordEntries提供可验证ID/顺序的不可变快照；数据库词库和搜索scope在worker单读事务中按100 ID批次构造会话内容。prepare/play及切书播放在发布前等待快照，并检查会话/词书代次；停止、切书、销毁或较新请求不能被旧快照覆盖。仅快照阶段忽略过期词书错误，已发布播放异常仍按原会话错误处理。
- 删除后原播放scope回归通过；31项播放/worker/并发加载联合通过，30项词道/练习消费者/重载通过。增加快照等待时销毁和较新请求覆盖测试，待最终全量。首次全量1611通过/4跳过/1失败（3:57），失败为旧测试要求播放器与页面列表对象相同；改为验证完整ID/词头同序，并保留页面窗口、版本、记忆缓存不被替换断言。修正测试nullable编译错误后启动/100001索引边界19项通过。所有失败日志保留，首次全量不算通过。
- MemoryLaneSelector按ID和进度先筛选再读候选页；空任务/收藏不扫整书；练习追踪映射只保留请求key，避免同一scope重复扫描。非空收藏/文本匹配仍可能全扫描，但不再建立整书两张WordEntry映射。PracticeSessionPage已有List.of和PracticeSessionSnapshot不可变题目副本，未改变持久题目集合。
- 真实50k原生SQLite服务专项通过：首次保留60、全书正反50000 ID/词头顺序一致、最多240保留词条、50000会话快照完整且不可变、源库SHA不变。单次加载37674微秒、快照1013206微秒，只作为本机单次观测，不作为p95/真机性能。build/learning-540-index-real50k.json/log。
- 宽worker读取与AppState同步搜索改为显式limit；显式全scope传-1，普通有界查询保持。词头focus扫描、非空收藏匹配、大量到期词排序及显式全量练习仍有O(n)内容读取/输出，不宣称全部消费者已常数内存；作为后续独立优化项。
- Windows原生真实50k页面测试运行中：build/learning-540-root.txt、build/learning-540-native.log；主isolate每5秒采样见build/learning-540-memory-samples.jsonl，不能当严格峰值。此后仍需最终全量/分析/Release、证据与提交。

## 最终验收

- 最终全量`flutter test --no-pub`：1616通过、5 opt-in跳过，4:11，退出0。真实50k服务专项另行设置REAL_50K_DATABASE执行，未以跳过当验收。100001完整性、停止/切书/销毁/覆盖、书本/搜索播放删除后快照及记忆词道稀疏读取均包含在最终回归。
- Windows Profile实际页面9:00通过，完整JSON已生成且终态退出0；四模式各命中/未命中25样本，p95毫秒：all373.692/370.456、word253.242/252.962、meaning383.488/372.260、fuzzy380.946/366.465，包含防抖。word/fuzzy前300正反顺序与SQL核对。显式整书单次加载138182微秒，初始保留60/最终240；未将单次加载当p95。
- 主isolate每5秒共98采样，覆盖约486秒，heap观察75010000–163730512字节，末次79527216；未强制GC，不是严格峰值、RSS或真机。原生页面测的是索引/搜索/窗口路径；最终播放异常阶段守卫和显式limit签名补充由最终全量/Release验证，不扩张为原生播放验收。
- `flutter analyze --no-pub`对17文件：0 error/warning，7既有info（5 AppState初始化、2既有测试const），退出1如实保留。18个改动Dart格式检查0变化、git diff --check通过。`CARGO_BUILD_JOBS=2 flutter build windows --release --no-pub --target lib/main.dart`101.2秒成功，退出0。
- i18n新增/退休0，`node scripts/audit_i18n_placeholders.js`16478key/1075占位全部缺失/不匹配0；`node scripts/maintain_i18n_catalog.js --limit 20`3520未引用/417旧source/15 ready、fatal0；旧helper和catalog Dart插值扫描无匹配（rg退出1表示无匹配，结合审计结果判断），不处理历史整理。
- 已核对PROJECT_DOMAIN、版本1.0.2+3、schema及领域未变；无需新增领域说明。长期证据：[regression](../docs/learning/performance_540/regression.json)、[真实50k索引](../docs/learning/performance_540/indexed-native.json)、[页面](../docs/learning/performance_540/search-page-profile.json)、[堆观察](../docs/learning/performance_540/memory-observations.json)。保留源素材/数据库/旧失败日志和无关改动。

## 后续独立范围

文本focus/非空集合扫描、密集到期排序及完整练习快照仍可能O(n)读内容；本轮解决空闲整书保留与生命周期，不把这些成本隐藏成“已全部有界”。下一步分别测量并优化这些消费者及持续UI帧；首次随机OFFSET、完整设备/IME/TTS/真实AI门禁仍待。canonical迁移/旧owner兼容按用户指示继续暂缓。以上不是PLAN_453完成声明。
