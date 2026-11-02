# 计划 453：学习与练习深入优化执行计划

## 基本信息

- **创建日期**：2026-09-27
- **状态**：进行中
- **负责人**：Codex
- **范围**：单词内容精简、移动端性能、专业学习闭环、全局 AI 接入预留
- **前置设计**：[`PLAN_452`](./PLAN_452_学习与练习模块专业化扩展设计方案.md)
- **开发基线**：[`LEARNING_PRACTICE_DEVELOPMENT_GUIDE`](../docs/learning/LEARNING_PRACTICE_DEVELOPMENT_GUIDE.md)

## 当前进度（2026-11-02，继续开发从这里开始）

本计划仍在进行中；当前代码版本为 1.0.2+3。PLAN_454–477 已交付查询优化、学习服务、目标持久化/向导、AI provider/DI 和离线迁移试验；不能继续沿用“运行时代码尚未修改”的早期摘要。本轮环境复核和练习生命周期修复见 [PLAN_479](PLAN_479_重装后复核与练习生命周期收尾.md)。

| 主线 | 已有证据 | 仍待完成 |
| --- | --- | --- |
| 性能与数据画像 | 15k静态/桌面基线、查询/缓存优化、真实50k样本、异步导入/字段画像及Windows三题型查询/页面基线、英文词稀疏检索优化、同代次加载共享与解码复用、今日计划派生及今日统计SQL成本降低 | 卡片重建及其他慢帧、剩余加载成本优化、完整搜索呈现/TTS、Android真机性能与内存 |
| canonical v2 | 字段/映射设计、UID 验证、临时内存三表闭环 | 按2026-11-01用户指示暂缓迁移与兼容，不列本轮功能补全待办 |
| 学习闭环 | 调度/质量/错因接线、目标向导、持久提交、Windows WAL恢复与Android模拟器续练/真实锁失败重试/首末题精确事务故障、Android双进程所有权竞争；未知旧owner保留拒绝 | 应用DELETE与真机、完整性能与跨端门禁；旧owner兼容暂缓 |
| 移动端体验 | 练习首屏、子页、局部刷新；练习加载/退出生命周期修复 | 完整跨端/键盘/触摸与低端 Android 真机回归 |
| AI 辅助 | PLAN_503 实装授权设置、安全凭据、全局/词条/反馈/结果/回顾入口、五类能力、缓存/限流/取消/本地降级 | 在线默认关闭；真实服务商与 Android 真机验收保留独立边界 |

**2026-11-02 今日统计查询优化完成**：[PLAN_529](PLAN_529_今日统计查询路径评估.md)新增日期覆盖索引及有界路径选择，保持语义与schema版本。L盘真实50k对照SQL p95 7.034→1.767ms、卡片13.179→10.339ms、全阶段帧19.019→14.214ms；下一题/写事务p95略增，索引空间和写入成本明确保留，未称全面提速。六新增/52联合、全量1546通过3跳过、分析/格式及Windows Release/Android Debug与包核对通过。首次K盘满失败未采信，诊断副本校验后移L，原生重新同盘对照。**下一步优先导入回滚错误保真（磁盘满时ROLLBACK掩盖原错）**，然后卡片通知、其他慢帧/加载与完整搜索/TTS；真机/真实AI仍待，旧迁移兼容暂缓。

**2026-11-02 今日计划计算成本优化完成**：[PLAN_528](PLAN_528_今日计划计算成本优化.md)减少新词分配/七日无用预测/完成数扫描，600组旧算法对照保持队列与配额语义。相同入口50k计划派生p95 10.036→6.566ms、卡片15.788→12.948ms，仍181次重建；SQL与整体帧未改善，不宣称全页达标。无追踪下一题p95 76.607ms，三组30轮及独立库检查通过；默认/追踪各34项、全量1540通过3跳过、分析/格式/i18n及Windows Release/Android Debug与包核对通过。**下一步今日统计SQL与卡片通知范围、其他慢帧和剩余加载成本**，完整搜索/TTS、真机及真实AI边界仍待，旧迁移兼容暂缓。

**2026-11-02 加载归因与并发修复完成**：[PLAN_527](PLAN_527_真实50k加载与慢帧归因.md)实现同代次共享加载/失败释放，修复busy监听器切书被旧加载覆盖，复用解码释义；七项新增失败/重入/代次回归通过。纠正采样重复选择并分开比较口径，最终50k单次SQL/解码/发布，无追踪等待1.091044秒、下一题p95 80.760ms；全量1537通过3跳过、Python70、分析/格式/i18n、Windows Release92.4秒与Android Debug75.4秒/包核对通过。**下一步优先PracticeTodayPlanCard重建成本（30轮181次、构建p95约17.431ms）及剩余加载成本**；帧p95仍21ms，完整搜索/TTS、真机和真实AI边界保留，旧迁移兼容暂缓，主计划仍进行中。

**2026-11-02 真实50k英文词搜索优化完成**：[PLAN_526](PLAN_526_真实50k搜索扫描成本优化.md)用有界探测减少低命中英文词搜索的大行扫描，同步和后台路径共享策略；高命中窗口保留原顺序扫描，其他模式/分页/schema不变。原生长词命中p95 145.025→5.881ms、word无结果135.135→5.837ms，30轮及独立库核对通过；13新增/53联合、最终1530通过3跳过、分析/格式、Windows Release84.6秒与正式入口Android Debug70.6秒/包核对通过。下一步50k全量加载与慢帧归因；本轮不是完整搜索UI或真机性能验收，旧迁移兼容暂缓，主计划仍进行中。

**2026-11-02 真实50k原生基线完成**：[PLAN_525](PLAN_525_真实50k查询与原生页面采样.md)完成固定样本三题型Profile及拼写Debug各30轮，独立SQLite核对和默认15k回归通过，分析/格式通过。Profile下一题p95为80.390/89.532/91.652ms；全阶段帧构建p95约20.656–23.618ms、选择加载约2.1秒，未宣称无慢帧。下一步定向归因50k全量加载、慢帧与包含搜索扫描成本；完整搜索呈现/TTS、Android真机和真实AI门槛继续保留，旧迁移兼容暂缓。仅测试与证据，主计划仍进行中。

**2026-11-02 客观题原生基线完成**：[PLAN_523](PLAN_523_客观题原生性能与生命周期验收.md)完成真实15k选择/拼写各30轮Debug/Profile原生流程，每份90回执/30历史和题型/正确性/SQLite完整性独立核对通过。Profile下一题p95分别77.723/91.520ms；拼写框架最后输入连接保留1个页面，接替后释放0，证据明确区分，不声称自然零保留或全堆无泄漏。目标分析/格式通过，仅测试与文档。下一步使用PLAN_524已取得的真实50k继续查询/页面/内存采样；真机与真实AI等门槛独立保留。

**2026-11-02 真实50k资源与画像完成**：[PLAN_524](PLAN_524_S3真实50k词库获取与验证.md)按用户要求复核S3后取得固定版本ECDICT，生成50,000真实唯一英文词的可导入样本，逐条来源及Git对象/哈希核对通过；原始数据/许可证保留。生产异步导入50k总数/唯一词/无空词及integrity通过，单次49.262302秒、库354263040 bytes和字段画像已固化，Python68项及目标分析/格式通过。当前不再缺50k素材，后续继续50k查询/页面/设备性能；PLAN_523客观题基线已完成，真机与真实AI服务仍独立待验，旧迁移兼容暂缓。

**2026-11-02 Android所有权验收完成**：[PLAN_522](PLAN_522_Android应用所有权竞争验收.md)完成同UID两个真实应用进程竞争：5301因锁拒绝且原租约/题位/计数不变；5101继续提交，经5682→5988两次重启，最终2回执/2事件/历史1/outbox0、导出完整性ok。新增18项保护测试，Python63项、Dart分析/格式、正式入口ARM64目标Debug36.9秒及无测试入口/资源核对通过；临时输入恢复、专用5584关闭、原5554/5582保持。下一步继续核对剩余跨端/性能验收，真机、50k真实样本、真实AI服务及应用DELETE边界独立保留，旧迁移兼容暂缓。

**2026-11-02 日志模式边界核实**：[PLAN_521](PLAN_521_SQLite日志模式边界核实.md)已完成核实；业务库启动/恢复请求WAL，备份和所有权互斥文件分别使用DELETE。新增2项真实服务测试覆盖DELETE文件转WAL、锁阻止切换失败/解除后重试，恢复用例补模式断言；联合38项及分析/格式通过。历史应用DELETE仍无整应用运行证据，未勾选或删除，具体限制见开发指南。下一步Android真实应用所有权竞争，外部验收门槛继续保留。

**2026-11-02 Android备份恢复验收**：[PLAN_520](PLAN_520_Android后台备份恢复验收.md)已完成；375×667dp模拟器三进程6566→6856→7118，首题后台快照、完成后回滚、两次重启续练，目标7和期限保持；快照1回执/1事件，最终2回执/2事件/历史1/outbox0，导出完整性均ok。Python45项、Dart分析/格式、正式入口ARM64目标Debug22.7秒及包核对通过；专用实例已关闭。下一步所有权竞争及应用DELETE适用性核实；真机/50k样本/真实AI服务独立待验，旧迁移兼容暂缓。

**2026-11-02 安全备份后台化完成**：[PLAN_518](PLAN_518_安全备份后台快照与性能治理.md)已完成桌面响应性治理；新增16项SQLite/服务回归，最终全量1515通过/2跳过，10文件分析无问题，Windows Release及正式入口Android Debug/包核对通过。同库AOT调用线程间隔p95从341.697降至33.098ms，但备份总等待增至812.501ms；原生15k/30冷轮通过，详见[性能报告](../docs/learning/LEARNING_BACKUP_PERFORMANCE_20261102.md)。下一步优先Android后台备份/所有权及应用DELETE验收；真机交互性能、50k样本与真实AI服务独立保留，旧迁移兼容暂缓。主计划仍进行中。

**2026-11-02 七日预览日期修复**：[PLAN_519](PLAN_519_七日预览UTC本地日期一致性.md)已完成；UTC复习记录转本地自然日后分桶，修复凌晨预览错位。固定时间复现后联合30项、最终全量1515项通过（2 opt-in跳过）、10文件分析无问题；Windows Release141.8秒及正式入口ARM64目标Android Debug40.4秒与包核对通过。i18n新增/退休0，1.0.2+3及产品范围保持。安全备份性能切片PLAN_518独立记录，主计划仍进行中。

**2026-11-02 末题故障验收**：[PLAN_517](PLAN_517_Android末题提交确认丢失验收.md)已完成；Android WAL三进程末题确认丢失恢复通过，2回执/2事件/历史1/outbox0且导出完整性ok。Python41项、Dart分析/格式通过，正式入口ARM64目标Debug20.1秒及包核对通过，专用模拟器关闭。下一步可推进PLAN_500保留的G1安全备份性能治理；应用DELETE、Android备份/所有权、真机与外部样本/服务门槛独立保留。

**2026-11-02 故障验收推进**：[PLAN_516](PLAN_516_Android精确事务故障验收.md)完成Android首题before/transaction/ack/consumed四类精确断点终止与新进程生产恢复，四项最终2回执/2事件/outbox0、导出SQLite完整性ok。Python全量41项与两份Dart分析/格式通过；正式入口ARM64目标Debug23.0秒及版本/SDK/ELF/入口检查通过，专用模拟器已关闭。仅测试与文档，i18n新增/退休0，未改生产逻辑。下一步独立末题提交确认丢失/历史完成写入边界；真机/读屏触控/语音/性能、50k真实样本和真实AI服务仍待，旧迁移兼容暂缓。

**2026-11-02 文档校准**：[PLAN_515](PLAN_515_学习开发基线状态校准.md)修正开发指南的过期能力判断，仅文档，不新增功能或验收结论。下一步优先扩展Android控制器支持既有精确fault阶段；现有控制器仅执行first/second/verify，不能把Windows故障证据当作Android验收。真机/性能/50k真实样本及真实AI服务仍待。

**新会话交接（2026-11-01）**：[PLAN_514](PLAN_514_未完成练习学习日与今日统计接入.md)修复未完成/已结束会话不计学习日和跨日整轮归入完成日：只读消费既有每日提交台账，冻结date_key计日，今日已答次数包含重复题位/临时词，历史仅补无台账日、不重复叠加。全局习惯与目标词书掌握/到期/词道范围分开，未新增schema或修改答案事务/SM-2。新增11项真实SQLite/页面回归，联合87项、全量1497项通过（2 opt-in跳过，退出0），8文件分析0 error/warning及i18n专项通过，Windows Release101.1秒与正式入口ARM64目标Android Debug91.0秒通过；包版本/ELF/新代码及无测试入口已核对，完整证据见514。新增/退休key均0，既有功能、1.0.2+3与AI在线关闭保持。下一步继续独立功能问题或外部验收；旧迁移/兼容暂缓，Android精确故障/ARM64真机/读屏触控/语音、设备性能、50k真实样本与真实AI服务各自待验，PLAN_453仍进行中。

**PLAN_513历史结果（2026-11-01）**：[PLAN_513](PLAN_513_目标建议计划设置与七日预览.md)补齐当前已登记三项中优先级功能：目标用量/可达成估算及主动采纳，三步内完整设置复习上限（0不限）/暂停新词/固定或跟随词书，同范围七日已排定到期预览。建议不保证掌握，队列/SM-2/答案事务保持；保存失败/陈旧范围/隐藏无效草稿安全处理。修复已选词书文字裁切与跨日/前台日期刷新，后台/遮挡不轮询聚合。新增37项最终专项通过，全量1486项通过（2 opt-in跳过，退出0），Windows Release81.1秒与正式入口ARM64目标Android Debug41.1秒通过；七语言新增19/退休0、15文件分析0 error/warning且专项审计通过，包版本/ELF/新文案及无测试入口已核对，完整结果见513。既有PLAN_512范围/取消及Android进程/锁失败能力保持，1.0.2+3与AI在线关闭保持。当前登记的高、中优先级功能均已实装；下一步为独立验收或新问题复现，Android精确事务故障/ARM64真机/系统读屏触控/语音、设备性能、50k真实样本与真实AI服务各自待验，旧迁移/兼容继续暂缓，PLAN_453仍进行中。

**PLAN_512历史结果（2026-11-01）**：[PLAN_512](PLAN_512_学习目标范围一致性与取消入口.md)按本轮用户授权完成两项高优先级功能补全：目标掌握/到期/词道与今日计划同词书范围，未绑定跟随当前完整已加载词书，固定目标跨书/缺失/未加载明确提示且可选择目标词书；全局报告保留，连续学习明确标为全局。首页/进度页及空词书/已删除范围均可确认取消目标，恢复默认配额并保留已有进度/事件/回执/会话；共享目标操作先持久化成功再发布，失败保留旧目标、陈旧确认拒绝。新增26项（12项真实SQLite、七语言横竖屏/键盘/2倍字体14项），联合89项、11文件分析0 error/warning及全量1449项通过（2 opt-in跳过，退出0）；Windows Release100.7秒与正式入口ARM64目标Debug63.0秒通过，最终证据见512。i18n新增11/软退休1、纯追加与专项审计通过，历史债务保留，1.0.2+3及AI在线关闭保持。高优先级两项已补，后续功能为目标推荐/可达成提示、完整计划设置与七日预览（中优先级）；Android精确事务故障、ARM64真机/读屏触控/语音、设备性能、50k真实样本与真实AI服务独立待验，旧迁移/兼容继续暂缓，PLAN_453仍进行中。

**PLAN_511历史结果（2026-11-01）**：[PLAN_511](PLAN_511_Android保存锁失败与原答案重试验收.md)在510实际Android流程上补SQLite写锁code5：失败时原题位/回执/事件/任务/outbox/今日复习均0，宿主核对截图后释放锁，原Retry save保留会话题位、quality1与失败前时间，仅落1次。PID3816→4157→4412继续四档/两次重启/报告再练，最终5回执/5事件/2历史/错题0/outbox0与导出SQLite完整性ok；截图/JSON见511。最新Flutter全量1423项通过（2 opt-in跳过，退出0），Python28项、3文件分析/格式及i18n审计通过；正式入口ARM64 Debug21.8秒通过，哈希与510正式包一致，版本1.0.2+3保持。i18n新增/退休0，未改生产逻辑/存储，AI在线关闭，原数据/旧缓存与他项目保留、实例已关闭。**下一项：Android事务内/提交未确认/任务消费的精确故障点**；ARM64真机、读屏触控/完整键盘横屏/语音、G1异步安全备份与设备性能、50k真实样本及真实AI服务独立待验，旧迁移/兼容继续暂缓，PLAN_453仍进行中。

**PLAN_510历史结果（2026-11-01）**：[PLAN_510](PLAN_510_Android隔离构建与练习进程恢复验收.md)补齐Android 17/API37、x86_64独立只读模拟器的375dp/飞行模式实际三进程基础续练：目标向导纠错保存，PID5093→5422→5714保留原会话、目标期限与四档质量，报告再练后5回执/5事件/2历史/错题0/outbox0；导出SQLite再次验证integrity ok。明确先导出再允许测试器卸载的握手，控制器8项保护测试通过；本轮Flutter全量1423项通过（2项opt-in跳过）、Python26项、4文件分析/格式与i18n审计通过。已重建正式lib/main.dart入口ARM64 Debug包（60.9秒，版本1.0.2+3、SDK24/36、原生库/入口/hash检查通过）；截图/原始JSON及边界见510。i18n新增/退休0，旧缓存与APK已保留，本轮实例已关闭，其他项目未动，AI在线默认关闭。**下一项优先Android锁失败重试与事务/未确认提交等故障边界**；ARM64真机/读屏触控/完整键盘横屏/语音与性能、G1异步安全备份、50k真实样本和真实AI服务独立待验，旧迁移/兼容继续暂缓，PLAN_453整体仍进行中。

**PLAN_509历史结果（2026-11-01）**：[PLAN_509](PLAN_509_学习目标输入校验与摘要一致性.md)修复目标向导非法输入仍保存旧值/越界截断和配额摘要滞后：三个字段逐步校验十进制整数与既有范围，错误保留草稿并提示，合法输入同源生成摘要与保存，取消不落盘。新增23项回归（9项真实SQLite工作流及七语言横竖屏/软键盘/2倍字体14项），联合86项、3文件分析、Windows Release140.0秒及全量1423项通过（2项opt-in跳过，退出码0），完整结果见509。i18n新增1/退休0、七语言与registry纯追加且审计通过，历史债务不清理；PLAN_503–508能力和期限编辑边界保留，AI在线默认关闭。下一步继续真实学习主流程独立功能断点；旧迁移/兼容暂缓，Android真机/读屏触控/进程/性能、50k真实样本、真实语音和AI服务各自待验。PLAN_453整体仍进行中。

**PLAN_508历史结果（2026-11-01）**：[PLAN_508](PLAN_508_学习目标编辑保留截止时间.md)修复目标编辑只改配额/词数却提前原截止时间：向导按现有自然日口径展示剩余天数，期限未变且目标有效时保留原始deadline；显式改期限、新建和过期续期仍按所选天数保存，创建时间/词书范围/复习上限保持。新增7项真实SQLite页面回归，覆盖首页/进度两个入口、重复编辑/还原/取消、改期限、新建及续期；联合63项通过，2文件分析无问题，Windows Release117.3秒通过，最终全量1400项通过（2项opt-in跳过，退出码0）。i18n新增/退休0且审计通过，历史债务不清理，PLAN_503–507能力保留、AI在线默认关闭。下一步继续真实学习主流程独立断点；旧迁移/兼容暂缓，Android真机/读屏触控/进程/性能、50k真实样本、真实语音和AI服务各自待验。PLAN_453整体仍进行中。

**PLAN_507历史结果（2026-11-01）**：[PLAN_507](PLAN_507_复习待巩固状态与到期队列一致性.md)修复刚答错/连续正确中断的词虽需巩固，却因未来nextReview被预览及进度摘要漏计：展示层复用错题本既有判定，统计、到期优先排序与启动队列对齐。未改SM-2、存储或通知策略，今日计划仍排除当天已答词。新增7项真实SQLite回归，覆盖初次错/答对后再错、实际答题往返、保存失败/原命令重试/重放及日期正向保护；联合73项通过，5文件分析0 error/warning及1条既有info，Windows Release112.5秒通过，最终全量1393项通过（2项opt-in跳过，退出码0）。i18n新增/退休0且审计通过，历史债务不清理，PLAN_503–506能力保留、AI在线默认关闭。下一步继续独立功能断点；旧迁移/兼容暂缓，Android真机/读屏触控/进程/性能、50k真实样本、真实语音和AI服务各自待验。PLAN_453整体仍进行中。

**PLAN_506历史结果（2026-11-01）**：[PLAN_506](PLAN_506_复习跟读词条身份与游标隔离.md)修复复习预览跟读串用当前词书同拼写词，以及预览/错题本跟读移动学习游标：两个入口改用只读wordDetailsForEntry并校验身份，不改通用选词/播放、答题事务或语音服务。新增5项真实SQLite页面回归，覆盖两种入口的跨书同词/同书词和预览临时词，往返保持身份/释义/游标且不增加答案/事件。联合53项通过、4文件分析0 error/warning及1条既有info，Windows Release141.3秒通过；最终全量1386项通过（2项opt-in跳过，退出码0）。i18n新增/退休0且审计通过，历史债务不清理。PLAN_503–505能力保留，AI在线默认关闭。下一步继续真实学习主流程独立断点；旧迁移/兼容暂缓，Android真机/读屏触控/进程/设备性能、50k真实样本、真实语音硬件和AI服务各自待验。PLAN_453整体仍进行中。

**PLAN_505历史结果（2026-11-01）**：[PLAN_505](PLAN_505_结果再练返回与保存会话列表同步.md)修复保存会话→结果再练→返回后继续练习列表遗漏新会话/旧进度：结果路由替换会提前结束原push等待，列表现订阅practiceRevision并显式跟踪路由可见性，隐藏期间不逐题查询，返回读取已保存状态。保留分页/手动错误重试、再练路由和持久提交协议。新增5项真实SQLite回归，联合87项通过、3文件分析无问题、Windows Release106.3秒通过；最终全量1381项通过（2项opt-in跳过，退出码0）。i18n新增/退休0，审计通过，历史债务不清理。PLAN_503 AI与PLAN_504预览同步实现保留，在线默认关闭。下一步继续学习主流程独立功能断点；Android真机、系统读屏/触控、进程恢复、设备性能、50k真实样本和真实AI服务验收各自记账，旧版本迁移与兼容继续暂缓。PLAN_453整体仍进行中。

**PLAN_504历史结果（2026-11-01）**：[PLAN_504](PLAN_504_复习预览与答题进度同步.md)修复复习预览遗漏练习revision监听：普通答题提交后，已跟踪/到期统计、到期/薄弱排序和下一轮启动队列同步更新；实际练习完成返回也立即呈现已保存进度。保留当前排序与源词单，不恢复每题全局通知，不改保存事务/算法。新增4项真实SQLite回归，包含回滚、重试与重复提交；联合66项通过、2文件分析无问题、Windows Release122.7秒通过，最终全量1376项通过（2项opt-in跳过，退出码0）。i18n新增/退休0，审计通过，历史债务不清理。PLAN_503 AI实现保留，在线默认关闭。下一步继续独立功能断点；Android/系统读屏触控/进程/性能、50k真实样本和真实AI服务验收各自记账，旧版本迁移与兼容继续暂缓。PLAN_453整体仍进行中。

**PLAN_503历史结果（2026-11-01）**：[PLAN_503](PLAN_503_AI辅助学习实装与验证.md) 已完成 AI 辅助学习实装。全局入口在更多页，设置中心可配置在线授权、HTTPS 地址、模型与安全密钥；单词详情/答题反馈/本轮结果/回顾有上下文入口。支持讲解、例句、自测、统计总结、主动问答；只在用户生成时发送预览内容，非问答模式排除隐藏草稿，localOnly/未授权摘要禁止远程发送。默认本地降级，不改判题、SM-2、调度或答案事务。内存缓存32项/15分钟、每分钟6次/单请求在途，取消和配置变更丢弃旧结果；错误草稿不阻止关闭在线/删除密钥。新增40/退休0个七语言 key，历史维护债务未清理。全量1371项通过、2项opt-in跳过，随后最终AI专项54项通过（含新增撤销授权回归）；分析0 error/warning、7条既有info，Windows构建及完整验证见503。本计划整体仍进行中：下一步可继续独立功能断点；Android/读屏触控/进程/性能、50k真实样本与真实AI服务验收各自记账，不恢复旧版迁移/兼容优先级。

**PLAN_502历史结果（2026-11-01）**：用户明确**当前不处理旧版本迁移和兼容，优先补全功能性缺陷**；不再将旧owner/canonical迁移列为当前优先任务。[PLAN_502](PLAN_502_练习启动准备与失败重试闭环.md)修复初始会话准备失败只记日志却仍可答题：准备成功才开放题目/焦点/发音，失败可同会话重试、不支持保存可返回、重复重试不重复建会话；离开后等待快照确认再暂停，完成结果可直接查看，模块重启可继续准备。新增16项回归通过，七语言新增4 key/退休0；最终全量1344项通过（2项opt-in跳过）、Windows Release100.1秒通过、5文件分析无问题，详见502。核实发行平台Android/Windows，Web只有独立受限说明页，本轮不扩展Web。下一步继续检查真实用户主流程的功能断点；设备/读屏/进程/性能验收和AI扩展各自记账，不阻塞可独立修复的功能问题。

**PLAN_501历史结果**：[PLAN_501](PLAN_501_练习跨端布局与键盘可访问性验收.md)推进H1自动化子项，修复保存/失败期间旧题键盘焦点未隔离，以及横屏软键盘+2倍字体下失败卡溢出119px；提交/重试事务不变。新增七语言×两种反馈×横竖屏28组、2组纯键盘确认及2项保存异常交互回归，SQLite回执与结果校验。全量1328项通过、2项opt-in跳过，联合271项、最终可访问性30项与Windows Release构建通过；边界见501验收。**下一步：H1各声明支持平台的持久能力/入口策略核实及完整流程验收**；真机读屏/触控、Android应用恢复和设备性能保留独立门槛。G1异步安全备份/其他题型/TTS完整性能、50k真实样本、应用DELETE仍待，不将PLAN_453标为整体完成。

**PLAN_500历史结果**：[PLAN_500](PLAN_500_学习链路分段追踪与慢帧归因.md)已完成G1分段追踪、慢帧归因及一项定向修复，最终全量1296项通过、2项opt-in跳过；开启追踪目标67项及Python解析2项通过。默认关闭/Release关闭的静态标签Timeline覆盖备份/校验/worker/提交/发布；三次完整Profile各60回执/30轮，冷重开30次。修复任务投影未变仍发全局通知：AppShell构建123→63，本机下一题p95 107.186→75.242ms；任务成员/完整元数据变化仍通知。冷备份p95 238.357ms、worker打开86.154ms（含校验78.338ms），安全步骤保留。当时下一步推进[PLAN_484](PLAN_484_学习练习体系化实用性与性能迭代规划.md) **H1可独立完成的窄屏/键盘/可访问性及跨端流程**；G1异步安全备份另建切片，先覆盖WAL/事务/锁/密钥剥离/失败恢复。其他题型/首页/搜索呈现/TTS/完整堆稳定性、Android/50k真实样本/应用DELETE/语音硬件门槛仍在；PLAN_453不标整体完成。详见[分段报告](../docs/learning/LEARNING_TRACE_ANALYSIS_20261031.md)。

PLAN_499两个原生用例及Debug/Profile构建通过，三文件分析无问题、格式0 changed；本轮未重跑全量，不沿用旧测试数。i18n新增/退休0，无发布。

PLAN_498最终全量1290项通过、2项opt-in跳过；新增持久采样显式通过，目标61项通过。触达测试分析0 error/warning、1条既有info；本轮仅测试/证据/文档，不重建原生包、不触达i18n（新增/退休0）。

PLAN_497新增25项，最新联合38项、最终全量1289项通过（1项opt-in跳过）；Windows Release 77.5秒通过，23文件分析0 error/warning、37条既有info。Windows三个应用进程恢复原四档后，真实结果→报告→错题再练→返回更新最终5回执/5事件/2轮历史/错题0/outbox0、WAL完整性ok。i18n新增12/更新1/退休3，16403 key审计通过；维护3519潜在未引用/417旧source/14 active ready、fatal0/blocked0，不清理历史。完整边界、命令及样例见PLAN_497。

PLAN_496历史验收为全量1264项通过、1项opt-in跳过；核心联合83项、页面联合248项、Windows Release通过。实施及证据见[PLAN_496](PLAN_496_四档回答质量与错因建议接入.md)：详细反馈可选四档，关闭时保留快速Good/Again；客观错误本次Again，客观答对可主观Hard/Again；旧回执按原4/1解释、不臆造客观正确性，原字节重放保持不变。新增20/退休3 key，七语言审计通过；Android/真机触控/设备性能、50k真实性能、应用DELETE等门槛独立保留，PLAN_453仍进行中。

PLAN_494/495历史交付D1：今日计划与学习入口/子页收拢，PLAN_495全量1234项、联合210项与Windows Release通过，详见[PLAN_495](PLAN_495_学习入口协同与练习首页收口.md)。本轮结果单列，不沿用历史测试数。

PLAN_483 已完成 [会话原子提交测试库闭环](PLAN_483_会话原子提交测试库闭环.md)：初始队列一次写入，题位答案、计数、词级进度/事件、checkpoint 和完成历史原子提交，冲突及陈旧草案拒绝。新增 20 项 SQLite 回归，联合引擎 28 项通过，目标分析无问题；DELETE/WAL 下独立进程在事务中/提交后退出重放均通过。当前仅测试库协议，未接运行时：下一步继续统一真实 dashboard 集合、任务同步及提交后发布，补异步执行器和完整恢复元数据，再验真实退出/重启；未迁移真实用户库。

PLAN_484 已完成下一轮任务规划（首个实施子切片 PLAN_485 已交付，整体仍在进行）：围绕可靠可续、每日可用、操作稳定，形成实际链路基线 → 运行时提交 → 恢复 → 今日计划 → 四档质量/错因 → 可行动报告的任务队列；性能治理和窄屏/跨端验收贯穿各切片。该规划提交不改运行时、不新增测试或性能结论，实施进展以如下PLAN_485摘要为准。

[PLAN_485](PLAN_485_真实答题草案与链路基线.md)已完成真实AppState答案草案接线与15k最小基线：固定计数/remembered/weak/错因/tracked/SM-2及答题时间，补7项回归，Flutter全量1115项通过（另1项opt-in采样默认跳过，已显式通过）；实际内存/延迟存储顺序未变。A/B均仅部分完成，下一步是B的真实结构复制库、备份/增量迁移、异步单写执行器与提交后发布，再启用C的恢复入口。具体采样与验证边界见计划和[基线报告](../docs/learning/LEARNING_RUNTIME_BASELINE_20261030.md)，不把桌面AppState耗时当作页面或真机验收。

[PLAN_486](PLAN_486_练习批量保存与备份恢复加固.md)已加固现有原生答案保存：进度/事件/dashboard/remembered同事务flush，失败保留待写，dashboard定时器不再单独提前落盘；安全备份恢复先验证/暂存，保护替换前失败及WAL/锁竞争场景。新增9项真实库回归，联合74项目标通过，最终Flutter全量1124项通过（1项opt-in采样跳过）。此处仍为同步延迟写入；异步执行器、题位账本、任务outbox、提交后UI发布和会话重启续练仍待完成。

[PLAN_487](PLAN_487_真实库异步题位账本与写入隔离.md)已实现真实表上的显式异步writer/题位回执组件：独立isolate连接、有界串行队列、首题/末题/投影/checkpoint/任务outbox同事务、旧同步写入隔离及日期归属。新增24项回归，联合原子保存33项通过；COMMIT失败后事务深度失衡已修复。最终Flutter全量1148项通过（1项opt-in采样跳过），目标分析0 error/warning、5条既有info。组件尚未接实际启动/答题入口，下一切片协调所有旧写入方的所有权交接并接提交后UI发布，再完成任务消费者及恢复元数据；不能直接打开worker让旧设置链继续写同一投影。

[PLAN_488](PLAN_488_实际答题提交后发布与保存反馈.md)已接实际答题页的持久提交与保存反馈：AppState协调旧队列/设置/任务写入，worker提交窗口持有lease，成功后才更新页面题位与真实投影缓存，失败保留原命令重试；首题/末题不再双写旧接口。新增9项真实状态/数据库（含页面集成）及3项Widget回归，最终Flutter全量1160项通过、1项opt-in采样跳过；目标分析0 error/warning、35条既有info，i18n新增4 key、退休0且审计通过。下一切片收口任务outbox的幂等消费与完整恢复元数据、孤儿lease核实和实际退出/重启续练；质量四档、今日计划及设备性能仍待。

[PLAN_489](PLAN_489_练习任务待办幂等消费与确认.md)已完成484-B1：任务词书/任务集合/待办删除确认同事务，提交后及启动补消费，人工任务操作先处理旧意图，页面销毁不再跳过任务副作用。新增7项回归，全量1167项通过（1项opt-in采样跳过），最终49项目标及Windows Release构建通过；完整验证见实施计划。i18n新增/退休均0且审计通过。下一项为484-C1版本化完整恢复契约与所有权恢复；未验证整应用进程重启或Android设备，不将AppState重建等同于完整续练。

[PLAN_490](PLAN_490_练习写入所有权与孤儿租约恢复.md)已完成484-C1所有权子切片：writer独立SQLite进程互斥、版本化owner、原生启动在旧写入前核实孤儿lease；旧/未知owner保留拒绝，不按PID/时间抢占。新增9项回归，全量1176项通过（1项opt-in采样跳过），联合58项与最终9项独立协议/启动重试回归通过，目标分析无问题，Windows Release通过；完整验证见实施计划。C1仍部分完成，下一步完整快照/迁移/实际读取API与保留策略；本轮不等于真实应用进程恢复或C2继续入口完成。

[PLAN_491](PLAN_491_完整练习快照迁移与恢复读取.md)已完成C1剩余：账本v2事务迁移、完整队列/身份/偏好/轮换定义、首题前保存、确认质量/错因/收录回执、有界列表/恢复读取/放弃与保守保留策略。新增16项回归，全量1191项通过（1项opt-in采样跳过），联合73项及最终29/7/1项复验通过；19文件分析0 error/warning、37条既有info，Windows Release通过；i18n新增/退休0且审计通过。C1完成，下一项C2实际继续入口与页面恢复，再C3整应用进程验收；旧v1缺上下文不可续、legacy owner保留拒绝，不宣称已完成应用重启续练。

[PLAN_492](PLAN_492_练习继续入口与实际页面恢复.md)已完成C2：练习页单一保存会话入口，按未完成优先分页选择，实际页面沿用原ID/顺序/偏好/回执，完成直接查看结果，支持结束确认/取消/安全失败。新增18项真实页面回归，联合82项、全量1209项通过（1项opt-in跳过），最终18项页面复验通过；七语言新增20 key、退休0，审计通过。下一项C3实际应用进程/故障恢复，不能把Widget页面或AppState重建当成整应用重启证据；10文件分析无问题、Windows Release最终构建通过，详见实施计划。

[PLAN_493](PLAN_493_真实应用进程恢复验收.md)已完成 C3 的 Windows WAL 子项：实际应用覆盖提交前/事务中/未确认/任务消费后/末题后终止与重启、活跃 writer 双进程竞争、锁失败重试和备份恢复。修复备份或重置后学习目标缓存未失效；两项修复前失败回归及真实页面/重启复验通过。Flutter 全量 1211 项通过、1 项 opt-in 跳过，联合目标 40 项与 Windows Release 构建通过；DELETE 为独立协议证据，Android 与设备性能仍待。

历史证据见 [2026-10-07 验收记录](../docs/learning/LEARNING_PRACTICE_ACCEPTANCE_EVIDENCE.md)，保留原始时间与数据；本轮结果单独记录，不覆盖旧证据。

PLAN_479 已完成：收尾练习加载/退出生命周期修复、补 5 项边界回归并修正搜索测试日志清理竞争；最终 Flutter 1055 项、Node 24 项通过，Windows Release 在 K: 构建通过。静态分析仍有既有 4 warning/132 info；Android 真机和实际会话重启恢复不在已验收范围。

同日代码审计已完成，见 [PLAN_480](PLAN_480_代码审计与缺陷回归修复.md)：修复专注初始化销毁竞争与统计截断、学习队列/报告到期统计不一致、空会话和恢复列表隔离，以及计算器保存队列与损坏文件备份恢复；新增 8 项失败回归。最终 Flutter 1063 项、Node 24 项通过，debug bundle 构建通过；静态分析保留原有 4 warning/132 info。该审计不改变主线下一步，也不代表会话引擎已经接入实际答题页。

2026-10-30 继续优化切片见 [PLAN_481](PLAN_481_实际答题行为基线与重复提交防护.md)：完成实际答题行为基线和重复提交防护，新增 10 项回归，修复题型切换旧回调、弹窗重入、即时模式旧回调跳题及模块禁用后的待确认提交。最终 Flutter 全量 **1073 项通过**，目标分析 0 error/warning（30 条既有 info），i18n 检查通过。本地备份提交为 `94f3f2b7`（`zn/backup-before-learning-20261030`）；恢复资料保留在开发工作区，不混入功能提交。PLAN_481 未包含引擎接线，不将该切片结果表述为重启恢复验收；接线进展见下方 PLAN_482。

PLAN_482 已完成会话题位身份、快照一致性校验和实际答题内存引擎接线，详见 [执行切片](PLAN_482_会话题位身份与实际答题接线.md)。新增 12 项领域回归和 3 项 Widget 回归，修复跨题位/取消后新反馈的旧桌面确认回调；最终 Flutter 全量 **1088 项通过**，目标分析 0 error/warning（30 条既有 info），i18n 检查通过。持久化、四档质量和错因建议未在本切片接入。

## 目标

1. 在不丢失用户学习记录和自定义内容的前提下，减少词库冗余字段、重复序列化和详情解析开销。
2. 让学习、搜索、导入、练习切题和答题持久化在手机上保持稳定响应，并以真机数据验收。
3. 将现有词级练习扩展为“目标、计划、主动回忆、间隔复习、错因诊断、报告和恢复”的学习闭环。
4. 预留可插拔的全局 AI 辅助接口，默认关闭或本地降级，不影响离线学习和本地判题。

## 启动时依据（2026-09-27，非当前实现清单）

- `assets/en_zh_15000_wordbook.json` 为 15,000 条、32,480,966 bytes；静态画像确认大量空数组，`normalized_word` 去首尾空白后唯一值为 15,000，重复组为 0。跨字段内容冗余仍需阶段 1 单独量化，不把同词面字段冗余解释为重复词条。
- `WordEntry` 同时保留旧字段、动态字段、恢复内容和序列化兼容逻辑。
- `words` 表包含兼容列、搜索列、`source_payload_json`、`extension_json` 和 `entry_json`；详情查询存在 `SELECT *`。
- `getWords`、`getWordsLite`、搜索方法默认限制为 100000，分页尚未统一为有界游标窗口。
- 练习会话页约 1887 行，练习首页约 1042 行，错题本约 1123 行，`app_state_practice.dart` 约 1384 行。
- 当前已有 lite query、懒加载、缓存、selector、PracticeRepository 和 SM-2，但缺少完整的目标/计划/会话恢复中层。
- 当前代码库没有 LLM chat-completion 调用；AI 只能作为后续可选能力接入。

## 范围与不处理项

### 本计划范围

- canonical wordbook v2 的字段审计、体积基线、迁移设计和分阶段落地。
- 查询、搜索、导入、hydrate、答题写入和页面重建性能。
- 学习计划、复习调度、题型策略、诊断、会话恢复、进度报告和可选激励。
- 全局 AI gateway、provider 边界、隐私策略、本地降级和缓存接口。

### 明确不处理

- 本计划不引入账号、云同步、服务端排行榜或强制联网。
- 本计划不删除用户学习记录、收藏、任务、错题、自定义词条和历史导出能力。
- 首轮不重写 SM-2；算法替换必须另建 ADR 和迁移策略。可先在现有算法上增加质量反馈和调度层。
- 不把 AI 用作判题、调度或数据迁移的唯一依据。
- 不在没有设备数据和失败复现前宣称完成性能治理。
- 不进行全量 i18n 历史 key 清理；只维护本轮实际新增或修改的 key。

## 阶段计划

### 阶段 0：基线与数据画像

**目标**：建立可比较的性能、体积和行为基线。

- [x] 记录当前可访问 15k 词库文件大小、字段覆盖率和 `normalized_word` 重复率；报告见 [`LEARNING_PRACTICE_BASELINE_20260927`](../docs/learning/LEARNING_PRACTICE_BASELINE_20260927.md)。
- [x] 补采50k词库文件大小、导入时间、数据库大小和真实运行时字段非空率。（PLAN_524：固定ECDICT版本，50,000原始记录逐条对应，无合成/重复；样本35,993,952 bytes，生产异步导入49.262302秒、SQLite354,263,040 bytes、运行时覆盖及完整性通过。仅桌面单次画像，50k页面与真机性能独立待验。）
- [x] 记录学习首页、搜索、详情、练习首屏、下一题和答题写入的 profile 数据。（PLAN_476 完成桌面 Stopwatch 基线：9 操作 × 25 次，p50/p95/min/max；明确标注「桌面基线，非真机」，真机 profile 仍需后续采集）
- [x] 固定并运行当前判题、SM-2、播放、数据库迁移、词条和词库搜索相关回归测试（63 项通过）。
- [ ] 明确首轮 Android 真机型号、系统、构建类型和采样步骤。（PLAN_477 已完成 [`LEARNING_PRACTICE_DEVICE_PROFILING_SOP`](../docs/learning/LEARNING_PRACTICE_DEVICE_PROFILING_SOP.md)；2026-10-30 复核：设备型号/系统仍未填写，仅完成 SOP，不能将整项标为完成）
- [x] 产出 15k 静态数据画像报告，不修改运行时格式；50k/SQLite/profile 补采项另行保留。

**验收**：任何后续优化都能与同一设备、同一词库规模和同一操作步骤比较。

### 阶段 1：词库 canonical schema v2 设计与迁移试验

**目标**：去掉运行时冗余，同时建立可回滚迁移。

- [x] 定义主词条、结构化详情、检索投影、媒体引用和用户扩展的最小字段集合。（PLAN_472 完成 [`LEARNING_PRACTICE_CANONICAL_V2_FIELD_SPEC`](../docs/learning/LEARNING_PRACTICE_CANONICAL_V2_FIELD_SPEC.md)）
- [x] 明确 `wordbook.v1` 输入到 v2 的映射、重复去除规则、空字段规则和内容保留规则。（PLAN_472 完成 [`LEARNING_PRACTICE_CANONICAL_V2_MAPPING_RULES`](../docs/learning/LEARNING_PRACTICE_CANONICAL_V2_MAPPING_RULES.md)）
- [x] 设计 `entry_uid` 不稳定时的学习记录映射与冲突报告。（PLAN_472：entry_uid 稳定生成建议 + old→new word_id 映射率可测量 + 四类冲突报告要求；PLAN_474 在 15k 样本上离线验证算法 mappingRate=1.0、确定性 true、0 冲突）
- [x] 编写离线迁移统计工具，对现有 15k 词库生成 before/after 体积、字段保留和风险报告；报告见 [`LEARNING_PRACTICE_CANONICAL_MAPPING_20260927`](../docs/learning/LEARNING_PRACTICE_CANONICAL_MAPPING_20260927.md)。
- [ ] 为 SQLite 增加新 schema 版本、备份、事务、失败恢复和迁移状态。（设计已由 PLAN_472/473 完成：ADR_473 双库影子迁移 + 备份先行 + 分批事务 + 状态机 + 回滚策略；实施留测试库验证切片，需 ADR 转「已接受」）
- [ ] 先在测试数据库和复制样本上验证，再考虑真实用户数据库迁移。（PLAN_474 完成 entry_uid 算法 15k 离线验证（mappingRate=1.0）；PLAN_475 在临时内存库完成 v2 schema 最小闭环验证（三表 15,000 行、rowParity/detailParity=true、抽样全有效）；完整迁移的测试库验证需复制真实结构数据库 + ADR 接受，留后续切片）

**验收**：迁移报告能逐条说明保留、合并、丢弃和无法映射的内容；失败不会破坏原库；用户进度映射率可测量。

### 阶段 2：查询、导入和内存性能

**目标**：让大词库在手机上按需、可取消、可分页地运行。

- [x] 所有运行时查询改为显式列，移除详情热路径的 `SELECT *`。（PLAN_457 完成）
- [x] 统一 40～100 条页面窗口和游标分页，避免 100000 默认限制和大 OFFSET。（PLAN_457 完成默认 limit 调整）
- [x] 评估 SQLite FTS5、前缀索引和当前包含搜索的迁移成本。（PLAN_465 完成评估文档；实测 FTS5 可用，结论：无真机 p95 数据前不迁移，FTS5+trigram 为中期方向，前缀索引仅限 word 精确场景且不静默替换包含搜索）
- [x] 详情只加载当前词及必要相邻词；限制 hydrate cache，并使失效可观测。（既有 lite 投影 + 64 条 LRU 上限 + `_setWords`/`_clearSelectedWordbookWords` 失效点已满足；2026-10-07 将 LRU 由 Map+List 改为 `LinkedHashMap`，touch/evict 降为 O(1)）
- [x] 导入采用分块/有界队列/批量事务，避免同时保留完整字节、完整字符串和完整对象树。（PLAN_466 评估：分块/有界让出/批量事务当前架构已满足；主 isolate 经 `TransferableTypedData` 零拷贝转移不并存 string/对象树；worker isolate 内完整对象树为 JSON 单文档格式根本限制，进一步流式化需增量解析器大改，需真机 OOM 证据再评估）
- [x] 搜索请求支持取消和代际提交，旧结果不能覆盖新查询。（既有 `WordbookSearchStore` generation/signature 机制已满足，2026-10-07 复核测试 `serializes workers, commits latest query`、`disposing ignores an in-flight search result` 通过）
- [x] 练习事件队列改为 O(1) 出队结构，并把批量写入移出答题帧。（2026-10-07 完成：`_pendingPracticeMemoryEvents` 由 `List.removeAt(0)` 改为 `Queue(ListQueue).removeFirst()`；批量写入本就在 debounce Timer 中异步执行）
- [x] 为页面 selector、列表窗口、缓存命中和慢查询增加 debug/profile 指标。（PLAN_457 完成慢查询日志）

**验收**：目标设备上搜索 p95、首屏、下一题和答题写入达到指导文档指标；无持续掉帧；内存峰值和数据库体积有前后数据。

### 阶段 3：学习闭环与会话引擎

**目标**：从“做题并记录”扩展为可持续的长期学习流程。

- [x] 抽离 `LearningScheduler`、`PracticeSessionEngine` 和 `QuestionGenerator` 接口。（PLAN_459 完成：接口 + 纯逻辑默认实现 + 18 项测试；未接 AppState）
- [x] 支持新词配额、到期复习、逾期处理、每日上限、范围筛选和继续学习。（PLAN_459 调度层完成：配额/上限/逾期排序/范围/恢复；UI 接入留后续切片）
- [x] 将回答质量细化为 Again/Hard/Good/Easy 或等价本地化模型，并保留旧记录解释。（PLAN_460 完成：`AnswerQuality` 四档 + SM-2 quality 映射 + 旧 remembered/事件质量双向解释；PLAN_496已接实际答题、事件/恢复/结果）
- [x] 增加会话 ID、暂停、恢复、异常退出恢复和重复提交幂等性。（PLAN_459 会话引擎完成：会话 ID 注入、暂停/恢复、快照恢复、同词幂等）
- [x] 保留 flashcard、释义选择、拼写、mixed，后续再增加听辨、例句填空等题型。（PLAN_459 题型策略保留四题型；新题型扩展点已在接口预留）
- [x] 将错因从手工标签扩展为本地规则建议，用户可采纳或忽略。（PLAN_460 完成：`LocalWeakReasonAdvisor` 只读规则，输出建议+依据；PLAN_496显式采纳/修改/忽略进入回执）
- [x] 增加目标、每日计划、连续学习、词道分布、未来 7 日到期和学习报告。（PLAN_461 完成：`LearningGoal` 模型 + `LearningProgressService` 聚合服务；PLAN_467 已将报告/当日队列以只读派生 getter 接入 AppState，目标持久化与 UI 留后续切片）

**验收**：用户可在 3 步内建立目标（PLAN_469 已验证）；目标 settings 持久化已有测试（PLAN_468）。PLAN_491/492 已交付磁盘恢复契约和继续入口，PLAN_493 完成 Windows WAL 应用进程及故障恢复子项；Android 仍待验。PLAN_494/495已接今日计划与入口，PLAN_496已接四档质量/显式错因建议及Windows四档进程恢复；旧练习行为继续以切片回归保护。

### 阶段 4：移动端 UX 与可访问性收口

**目标**：在 375 dp 窄屏上形成稳定、单手可用的学习主流程。

- [x] 学习/练习首屏按“状态、下一步、主操作、辅助设置”重排。（PLAN_462 完成练习首屏重排：快速启动卡前移至 Next 卡后、统计快照卡后移至历史卡后；学习首屏留后续切片）
- [x] 将详情、统计、导入高级选项和算法设置拆入子页或抽屉。（2026-10-07 复核代码证据：词条详情在 `word_detail_page.dart` 子页；练习统计在 `practice_review_page.dart` 子页、错题本在 `practice_notebook_page.dart` 子页；词本管理/导入高级选项在 `WordbookManagementPage` 子页（library/more/help_center 三入口）；播放模式/连续路径在 Play 页经 `_continuousPathExpanded` 折叠、Round 设置经 `roundCollapsed` 折叠）
- [x] 练习切题、输入、TTS 和错误反馈保持明确的加载/禁用/失败状态。（2026-10-07 复核代码证据：答题按钮在 `pendingFeedback != null` 时禁用（`practice_session_page.dart` 801/813 行）防重复提交；拼写输入在 `_objectiveAnswered` 后禁用（1210 行）；TTS `previewPronunciation` 失败经 `_setMessage` 给出用户错误反馈（`app_state.dart` 2244+）；切题推进同步 setState、答题写入走 debounce 异步不阻塞切题帧）
- [ ] 检查文字换行、触摸尺寸、键盘顶起、滚动手势和横屏/窄屏布局。（需真机/窄屏回归，留后续）
- [x] 使用 selector 和局部 `ValueListenableBuilder` 控制重建范围。（2026-10-07 复核：`_PracticePageRebuildToken` 36 字段相等性 token 经 `appStateProvider.select` 精确控制重建；`practiceRevisionListenable` 局部 `ValueListenableBuilder` 承载高频练习更新独立 revision 通道，不触发全局 AppState 重建）
- [ ] 完成低端 Android 真机交互回归，记录未解决的平台差异。（需真机，留后续）

**验收**：首屏可识别当前任务，主操作始终可触达；无明显遮挡、跳动、手势冲突或错误状态混排。

### 阶段 5：全局 AI 辅助接口与实装

**目标**：建立可插拔、可主动授权的 AI 学习辅助与数据边界，不让 AI 成为学习链路依赖。

- [x] 新增 `AiAssistantGateway`、`AiCapability`、请求/响应、取消和错误模型。（PLAN_458 完成）
- [x] 提供 `NoopAiProvider` 与本地模板 provider，默认关闭且可测试。（PLAN_458 完成）
- [x] 预留全局入口和上下文入口协议：当前词、练习反馈、报告和设置页。（PLAN_458 完成 `AiAssistantContext`：当前词/当前题/弱因/用户选择的摘要；UI 入口接线留给后续切片）
- [x] 设计上下文裁剪、隐私级别、缓存键、过期、限流和清空策略。（PLAN_458 完成隐私级别三档 + 能力作用域缓存键 + `clearCache` 协议；过期/限流随真实 provider 切片落地）
- [x] 预留 secure storage key slot，但没有用户授权和真实 provider 前不发送网络请求。（PLAN_458 确认复用既有 `SecureKeyValueStore` blob 协议；本切片无网络依赖，`rg` 扫描零匹配）
- [x] 未来 provider 必须走依赖注入、超时、取消和离线降级；不在 build 中预取。（PLAN_458：`AiAssistantService` 构造注入 provider、20s 超时、取消 token、降级链）

- [x] PLAN_503 按本轮用户指示实装授权/设置、全局与上下文入口、五类能力、本地化降级、实际缓存/过期/限流/取消及隐私守卫（验证边界见子计划）。

**验收**：关闭 AI、无 key、离线、请求失败和取消时，学习与练习全部可用；接口可由 fake provider 测试；没有上传整本词库的路径。

### 阶段 6：整体验收与文档闭环

- [x] 既有测试与新增测试全绿。（2026-10-07 复核：完整 `flutter test --no-pub` 1009 项全部通过，含 PLAN_457-462 新增 69 项）
- [x] 运行目标 `flutter analyze`、格式检查和 `git diff --check`。（2026-10-07 复核：`flutter analyze --no-pub` 0 error；4 warning 均在未跟踪的临时工具 `tool/list_s3_wordbooks.dart`，不属本计划范围；128 info 为既有风格 lint）
- [x] 触达 i18n 时运行 placeholder audit、maintenance report 和旧 helper 扫描。（PLAN_464 复核：placeholder 审计 missing=0/mismatch=0；维护报告 fatal 全 0、activeRetirements=0；代码文件旧 helper 零匹配；catalog 无 Dart 插值泄漏；本轮新增/退休 key 均为 0）
- [x] 更新 `PROJECT_DOMAIN.md`、`modules/practice/README.md`、学习模块 README 和 changelog。（PLAN_463 完成三处文档同步；无独立学习模块 README，已在 practice README 与开发指南统一收口）
- [x] 更新风险清单、迁移报告、性能报告和必要 ADR。（PLAN_464：风险清单见下「风险与缓解」表更新；迁移报告已有 PLAN_455 canonical 统计；性能报告以 PLAN_457 慢查询日志 + 阶段 0 画像为基线，真机性能数据待补；本阶段未引入新架构决策，无需新 ADR——AI gateway/learning 服务层均为 PLAN_453 既定方向的具体实现）
- [x] 记录真机限制、未处理项和后续计划编号。（PLAN_464 记录 + 2026-10-07 整体验收证据固化 [`LEARNING_PRACTICE_ACCEPTANCE_EVIDENCE`](../docs/learning/LEARNING_PRACTICE_ACCEPTANCE_EVIDENCE.md)：六阶段交付索引、整体验证命令结果、剩余项外部依赖分类、结论边界）

## 风险与缓解

| 风险 | 影响 | 缓解 |
|---|---|---|
| 迁移误删词条或进度 | 高 | 复制数据库、事务迁移、映射报告、失败回滚和抽样核对 |
| 去重导致释义/例句丢失 | 高 | 先做统计报告；只合并确定重复；保留无法判定项并标记 |
| 查询优化改变搜索结果 | 中 | 固定排序、搜索回归样本、旧新结果对比和边界测试 |
| 新调度破坏旧 SM-2 | 高 | 算法接口隔离、旧行为 golden test、版本字段和可回退策略 |
| 页面拆分造成状态断裂 | 中 | 先抽纯服务和 selector，再拆 UI；每步保留 widget smoke |
| AI 上传敏感内容或成本失控 | 高 | 默认关闭、最小上下文、明确授权、缓存优先、限流和无网络降级 |
| 大文件继续膨胀 | 中 | 设计期即拆分职责；超限立即拆分，不做机械 part 堆叠 |

## 验证命令基线

```powershell
flutter test --no-pub
flutter analyze --no-pub
dart format --output=none --set-exit-if-changed <触达文件>
git diff --check
node scripts/audit_i18n_placeholders.js
node scripts/maintain_i18n_catalog.js --limit 20
```

专项命令由各阶段计划补充。没有执行的命令不得写入“通过”。

## 执行记录

### 2026-09-27

- 完成学习/练习模块只读现状审查。
- 确认词库重复字段、运行时冗余序列化、查询默认窗口过大、练习大文件和缺少全局 LLM 接口等问题。
- 新增开发指导文档；本计划作为后续切片总入口。
- 本轮未修改代码、数据库、词库资源和 i18n catalog。

### 2026-09-27（阶段 0 首个执行切片）

- 新增 [`PLAN_454`](./PLAN_454_学习练习阶段0基线与数据画像.md) 和只读画像脚本 `scripts/profile_learning_wordbook.js`。
- 对 `assets/en_zh_15000_wordbook.json` 完成静态画像：32,480,966 bytes、15,000 条、`normalized_word` 重复组为 0。
- 生成基线报告；Node 回归 11 项、既有目标 Flutter 回归 63 项通过。50k、SQLite 和真机 profile 仍未采集，不据此宣称性能改善。
- PLAN_454 的离线切片完成；下一切片优先补齐固定 50k 样本、复制数据库及设备采样方案。全量测试、SM-2 更细粒度的算法 golden 和真机验收仍需按后续改动补充。
- PLAN_455 的 canonical 映射统计完成；15k 候选 JSON 估算减少 73.64%，但不代表 SQLite 体积或迁移可执行性。
- [`PLAN_456`](./PLAN_456_远程词库下载与低模型清理交接.md) 完成离线下载与内容清理交接：远程 32 个词库共 387,000 条已保存到 `L:\wordbook2.0`，提供两轮逐条复核提示词、哈希清单及 32 份独立启动文本；语义清理尚未执行，运行时迁移仍未开始。

### 2026-09-30（词库清理交接执行方式修订）

- 根据大规模词库的实际会话成本，将 PLAN_456 交接方式改为“一份词库一个主会话、一次性启动”。执行模型在主会话内部自动拆分并连续推进子任务，默认 20 条（长内容 5～10 条、上限 40 条）仅作为上下文和验证边界。
- 同步更新主提示词、开发指南、changelog 和 32 份参数化启动提示词；保留两轮逐条复核、可追溯补丁、`progress.json` 与 `CONTINUE_PROMPT.md` 断点机制。
- 本次只调整交接文档和本地启动文本，不修改 Flutter 运行时、数据库、词库原始文件或 i18n catalog。

### 2025-01-28（阶段 2 查询性能优化切片）

- 完成 [`PLAN_457`](./PLAN_457_查询性能优化切片.md)：查询性能优化切片。
- 将 `getWords`、`hydrateWordEntry` 等热路径的 `SELECT *` 改为显式列查询，减少数据传输量。
- 将默认 `limit` 从 100000 调整为 100，避免大词库一次性加载过多数据。
- 优化 `_inflateWordEntry` 避免重复查询 `word_fields` 子表。
- 为 `getWords` 添加慢查询日志（>50ms 时记录警告）。
- 所有现有测试通过（35 项数据库测试 + 搜索相关测试）。
- 本次未修改学习语义、数据库 schema 或 i18n catalog。

### 2026-10-07（阶段 2 事件队列与搜索代际复核）

- 练习事件队列 O(1) 化：`_pendingPracticeMemoryEvents` 由 `List` + `removeAt(0)`（O(n)，flush 内逐事件调用导致 O(n²)）改为 `Queue(ListQueue)` + `removeFirst()`（O(1)）。FIFO 顺序与失败重试语义不变；批量写入本就在 debounce Timer 中异步执行，不在答题帧。
- 搜索取消与代际提交复核：既有 `WordbookSearchStore` 的 generation/signature 机制已满足 PLAN_453 要求——`schedule()` 递增 generation 使旧请求失效，`complete()` 双校验防止旧结果覆盖新查询，`cancel()` 清空 pending；AppState 提交前再校验词本与 signature。隔离 worker 层无硬中断 API，结果在提交前被丢弃即可。
- 验证：`flutter test --no-pub test/app_state_practice_test.dart`（12 项通过，含队列重试、暂停生命周期 flush、延迟持久化）；`test/app_state_wordbook_search_test.dart` 搜索代际测试通过；`flutter analyze` 修改文件无新增问题；`dart format` 与 `git diff --check` 通过。
- 未修改学习语义、数据库 schema、搜索行为或 i18n catalog。

### 2026-10-07（阶段 2 hydrate cache LRU 优化）

- `_hydratedWordCache` 由 `Map` + `List` 顺序跟踪改为单个 `LinkedHashMap`：touch = 删除重插（O(1)），evict = 删除首个 key（O(1)）。此前每次缓存命中 `List.remove()`、每次淘汰 `removeAt(0)` 均为 O(n)（n≤64）。
- 淘汰顺序（LRU）、64 条上限与 `_setWords`/`_clearSelectedWordbookWords` 失效点不变；「限制 hydrate cache、失效可观测」一项确认满足。
- 验证：`flutter test --no-pub test/database_service_test.dart test/app_state_init_test.dart`（52 项通过，含动态字段 hydrate、按需 hydrate、大词本延迟 hydrate）；分析与格式检查通过。

### 2026-10-07（阶段 5 AI 辅助接口预留切片）

- 完成 [`PLAN_458`](./PLAN_458_全局AI辅助接口预留切片.md)：新增 `lib/src/services/ai/` 接口层——`AiAssistantGateway`/`AiAssistantProvider` 抽象、`AiCapability` 五类能力、`AiCancellationToken`、错误模型八类、隐私级别三档、能力作用域缓存键、`NoopAiProvider` 与 `LocalTemplateAiProvider`、`AiAssistantService`（降级链 + 20s 超时 + 取消 + 运行期开关 + `clearCache` 协议）。
- 新增 11 项单元测试覆盖：noop 默认、模板确定性、主备降级、关闭 AI 快速失败、取消不重试、超时、失败可捕获、缓存键稳定。
- 边界确认：无网络依赖（`rg` 零匹配）、未接 DI/页面/AppState/数据库/i18n；secure key slot 复用既有 `SecureKeyValueStore` blob 协议，真实 provider 切片再落地 key 读取。
- 验证：11 项新测试通过，12 项既有练习测试不受影响，分析与格式检查通过。

### 2026-10-07（阶段 3 学习调度与会话引擎接口抽离）

- 完成 [`PLAN_459`](./PLAN_459_学习调度与会话引擎接口抽离切片.md)：新增 `lib/src/services/learning/` 三个接口与纯逻辑默认实现——`LearningScheduler`/`Sm2LearningScheduler`（到期/逾期排序、新词配额、每日上限溢出、未来 7 日到期计数，只读复用 `MemoryLaneSelector` 语义）、`PracticeSessionEngine`/`DefaultPracticeSessionEngine`（不可变快照、会话 ID 注入、暂停/恢复、快照恢复、同词幂等跳过）、`QuestionGenerator`/`DefaultQuestionGenerator`（弱因→题型映射 + 确定性轮换，保留四题型）。
- 新增 18 项单元测试；实现中修正两处设计并以注释标注：调度排序对连败无 nextReview 采用恢复优先；会话幂等语义为「同一 wordId 一次会话只记录一次答案，重复出现跳过并推进游标」。
- 边界确认：未修改 SM-2 算法、quality 映射、`AppState`、页面、数据库、i18n catalog；调度/引擎/题型均未接线，UI 接入与目标/计划持久化留后续切片。
- 验证：18 项新测试通过；47 项既有测试（practice + database）不受影响；`flutter analyze lib/src/services/learning/` 无问题；格式与 diff 检查通过。

### 2026-10-07（阶段 3 回答质量细化与错因规则建议）

- 完成 [`PLAN_460`](./PLAN_460_回答质量细化与错因规则建议切片.md)：新增 `AnswerQuality` 四档模型（again/hard/good/easy → SM-2 quality 1/3/4/5），`fromRemembered`/`fromSm2Quality` 与现有 `remembered ? 4 : 1` 完全对齐并测试固定 round-trip；新增 `LocalWeakReasonAdvisor` 只读规则引擎（单词级主导弱因 → focusReason、连续错误 → reduceNewWords、整体弱因分散 → spreadPractice），输出建议+依据+优先级，不写入状态。
- 新增 18 项单元测试（质量映射/旧记录解释/storage、单词级与整体级规则）。
- 边界确认：未修改 SM-2、`MemoryAlgorithm`、quality 调用点、AppState、页面、数据库、i18n；四档接入答题流与建议 UI 留后续切片。
- 验证：18 项新测试通过；25 项既有测试（practice + scheduler + engine）不受影响；分析与格式检查通过。

### 2026-10-07（阶段 3 学习目标与进度聚合服务）

- 完成 [`PLAN_461`](./PLAN_461_学习目标与进度聚合服务切片.md)：新增 `LearningGoal` 模型（目标词数/期限/每日新词与复习配额，`dailyNewTarget` 均摊剩余词数不超配额、`isAchievable`、storage 序列化）与 `DefaultLearningProgressService`（词道分布读 memoryState、未来 7 日到期分桶、连续学习天数从会话历史按自然日推导、今日已复习、目标 mastered 计数）。
- 新增 22 项单元测试；实现中修正一处测试构造（过期目标可达成性需 createdAt 早于 deadline）。
- 边界确认：纯模型/只读服务层；未修改 AppState、页面、数据库、i18n、SM-2；未引入持久化，目标/报告 UI 与 repository 留后续切片。
- 验证：22 项新测试通过；25 项既有测试不受影响；分析与格式检查通过。

### 2026-10-07（阶段 4 练习首屏信息层级重排）

- 完成 [`PLAN_462`](./PLAN_462_练习首屏信息层级重排切片.md)：练习首屏按「状态 → 下一步 → 主操作 → 辅助设置 → 详情」重排。快速启动卡（4 主操作）从第 9 位前移至 Next 卡后，统计快照卡后移至历史卡后；286 行原子移动，零逻辑/文案/状态/事件改动。
- 测试适配：ListView 懒构建使位置敏感断言失效，两个练习页 smoke 测试改为「先验证首屏 Quick start 再滚动到 round-setup 卡」；属合理位置更新，非逻辑回归。
- 验证：完整 `test/ui_smoke_test.dart` 148 项全部通过；`flutter analyze` 页面文件无问题；格式与 diff 检查通过。真机窄屏回归无设备，记录为后续项。

### 2026-10-07（阶段 6 模块文档收口与全量验收复核）

- 完成 [`PLAN_463`](./PLAN_463_学习练习模块文档收口切片.md)：`modules/practice/README.md` 新增 PLAN_453 能力清单与接入边界、开发指南「已有能力」补服务层小节、`PROJECT_DOMAIN.md` 补阶段 2-5 条目。纯文档，零代码。
- 全量验收复核：完整 `flutter test --no-pub` **1009 项全部通过**（含 PLAN_457-462 新增 69 项）；`flutter analyze --no-pub` **0 error**（4 warning 均在未跟踪临时工具 `tool/list_s3_wordbooks.dart`，不属本计划范围；128 info 为既有风格 lint）。
- 阶段 6「既有测试与新增测试全绿」「运行目标 flutter analyze、格式检查和 git diff --check」两项据此勾选。

### 2026-10-07（阶段 6 收尾：i18n 专项、风险清单与未处理项记录）

- 完成 [`PLAN_464`](./PLAN_464_阶段6收尾_i18n专项风险清单与未处理项记录切片.md)。
- **i18n 专项复核**：placeholder 审计 missing=0/mismatch=0；维护报告 fatal 全 0、activeRetirements=0；代码文件旧 helper（`pickUiText`/`_lifeText`/`_lifeCatalogPairText` 等）零匹配；catalog 无 Dart 插值泄漏；本轮 PLAN_457-462 新增/退休 key 均为 0。3505 unreferenced + 417 staleRegistrySources 为历史债务，按计划不清空。
- **风险清单现状**：迁移/去重/调度风险（高）均未触发——本阶段所有改动均为纯服务层与 UI 重排，未触碰数据库迁移、词条删除合并、SM-2 算法；查询优化风险（中）已由固定排序 + 全量测试 + 搜索回归覆盖；页面拆分风险（中）由「先抽纯服务再接 UI」策略与 148 项 UI smoke 覆盖；AI 风险（高）由默认关闭 + 零网络依赖 + 最小上下文模型覆盖；大文件风险（中）——新增服务文件均 < 300 行、模型 < 150 行，符合规模约束。本阶段未引入新架构决策，无需新 ADR（AI gateway 与 learning 服务层均为 PLAN_452/453 既定方向的具体实现）。
- **真机限制**：阶段 0 的 50k 词库画像、SQLite 体积、真机 profile 仍未采集（无设备/环境）；阶段 2 的搜索 p95、首屏、下一题、答题写入真机指标，阶段 4 的低端 Android 交互回归均无法在无真机条件下验收。所有「性能改善」结论仅以单元测试与代码分析为据，未做真机宣称。
- **未处理项与后续计划编号建议**：
  1. 阶段 2：导入流式化已由 PLAN_466 评估为「当前架构已满足字面要求，进一步流式化需真机证据」；FTS5/前缀索引评估已由 PLAN_465 完成，迁移实施需先补 50k/真机 p95 基线（建议 PLAN_467）。
  2. 阶段 3 接入：learning 服务层接入 `AppState` + 目标/进度持久化 + UI（需先固定旧练习行为 golden test；建议 PLAN_468，风险最高）。
  3. 阶段 4：练习会话页切题/输入/TTS 状态明确化的真机验证、窄屏手势回归（需真机；建议并入 PLAN_468 或单独 PLAN_469）。
  4. 阶段 5 真实 provider：OpenAI 兼容 HTTP provider + secure key slot 读取（建议 PLAN_470）。

### 2026-10-07（阶段 2 搜索索引与导入流式化评估）

- 完成 [`PLAN_465`](./PLAN_465_搜索索引FTS5前缀索引迁移成本评估切片.md)：产出 [`LEARNING_PRACTICE_SEARCH_INDEX_EVALUATION`](../docs/learning/LEARNING_PRACTICE_SEARCH_INDEX_EVALUATION.md)。实测 FTS5 可用（SQLite 3.43.2）；确认 4 模式全前导通配符致 B-tree 索引无效、搜索列可建外部内容表；决策建议为无 50k/真机 p95 数据前不迁移，FTS5+trigram 为中期方向。
- 完成 [`PLAN_466`](./PLAN_466_导入流式化现状评估切片.md)：逐行审查后台 worker 与兼容路径，确认分块/有界让出/批量事务已满足，主 isolate 经 `TransferableTypedData` 零拷贝不并存 string/对象树；worker isolate 内完整对象树为 JSON 单文档格式根本限制，进一步流式化需真机 OOM 证据。导入路径回归（原子性/字节流/worker 动态导入）含于 1009 项全绿套件。
- 两项均为只评估不实施；阶段 2 八项任务至此全部有结论（6 项实施 + 2 项评估），阶段 2 的真机验收数据（50k/SQLite/profile）仍待阶段 0 补采。

### 2026-10-07（阶段 3 学习派生层只读接入）

- 完成 [`PLAN_467`](./PLAN_467_学习派生层只读接入切片.md)：`AppState` 新增 `learningProgressReport`（范围=已跟踪词∪当前词本）与 `learningDailySchedule({dailyReviewLimit, newWordQuota})` 两个只读派生成员，委托 PLAN_459/461 的纯服务；**未新增写入路径、未持久化、未改 UI/判题/SM-2/数据库**。
- 范围设计：报告范围取「已跟踪进度词∪当前词本词」并集 id（全局报告语义，避免依赖词本加载状态）。
- 新增 5 项测试（空报告、词道分布、今日会话计入、空队列、派生不改既有 getter）。
- 验证：5 项新测试通过；27 项既有测试不受影响；`flutter analyze` 0 error；格式与 diff 检查通过。
- 后续：目标持久化（repository/DB schema）与报告页/目标向导 UI 为阶段 3 的下一批接入子切片（PLAN_468），需先固定旧练习行为 golden test。

### 2026-10-07（阶段 3 学习目标 settings 持久化接入）

- 完成 [`PLAN_468`](./PLAN_468_学习目标settings持久化接入切片.md)：`SettingsService` 新增 `learning_goal_v1` KV 通道（`loadLearningGoal`/`saveLearningGoal`/`clearLearningGoal`，缺失/损坏返回 null，与 `practiceDashboard` 同模式）；`AppState` 新增 `learningGoal` getter（懒加载缓存）与 save/clear 写入路径，通知复用 `_practiceStore.notifyChanged()` 单一通道。**零 schema 迁移**（new-only baseline 禁止加表，settings KV 无需迁移），未改判题/SM-2/练习写入。
- 新增 6 项测试（null 默认、round-trip、重启持久化、清除、损坏容错、不影响练习计数器）。
- 验证：6 项新测试通过；23 项既有测试不受影响；`flutter analyze` 0 error；格式与 diff 检查通过。
- 后续：报告页/目标向导 UI（阶段 3 最后一批接入，PLAN_469）与阶段 4 真机验证。

### 2026-10-07（阶段 3 学习目标卡片与 3 步向导 UI）

- 完成 [`PLAN_469`](./PLAN_469_学习目标与进度卡片目标向导切片.md)：首个新增 i18n key 的切片。新增 23 个 `practice.learning.*` key（7 语言，CSV 与 registry 同步，registry 纯追加 560 行未触碰已有行）；新增 `PracticeLearningGoalCard`（空目标引导/进度条/连续天数/今日到期/每日新词目标/词道分布）与 `LearningGoalSetupSheet`（3 步向导：词数→期限→每日新词配额→摘要保存，默认值+上一步/取消）；卡片插入练习页快速启动卡之后（保持 PLAN_462 首屏结构）。阶段 3 验收「3 步内建立可执行目标」达成。
- 实现中修正两处：卡片位置由 Next 卡后移到快速启动卡后（避免把 Quick start 挤出首屏致 smoke 失败）；registry 初版被脚本重序列化产生 74 万行无意义 diff，改为文本级纯追加后用 `git reset --soft` 合并为单个干净提交。
- 新增 5 项 widget 测试（空态、进度态、向导 3 步保存、上一步、取消）；`_FakeAppState` 补 5 个新成员。
- 验证：5 widget + 16 目标相关 + 4 练习页 smoke 通过；i18n 审计/维护报告通过（fatal 全 0、23 key 全被引用）；`flutter analyze` 0 error；格式与 diff 检查通过。

### 2026-10-07（阶段 5 OpenAI 兼容 provider 落地）

- 完成 [`PLAN_470`](./PLAN_470_OpenAI兼容AI_provider切片.md)：新增 `OpenAiCompatibleProvider`（184 行），实现 `AiAssistantProvider`。`isAvailable` 双条件（enabled + key 非空），key 惰性读取不缓存明文，请求体仅 model/messages/prompt + 单条 system 约束（无词库/历史/用户标识），错误分类 offline/timeout/providerFailure/invalidResponse/missingCredentials/unavailable，`refreshAvailability()` 不在 build 中预取。
- 新增 11 项测试（可用性双条件、降级、最小请求体断言、Bearer 头、错误分类、取消不发 HTTP）。
- 验证：11 项新测试通过；11 项既有 AI 接口测试不受影响；`flutter analyze` 0 error；格式与 diff 检查通过。
- 未接 DI/AppState/UI/设置页（接线留后续切片）；默认仍关闭，`AiAssistantService` 降级链（PLAN_458）在无 key/未授权时降级到本地模板。

### 2026-10-07（阶段 5 AI provider DI 接线）

- 完成 [`PLAN_471`](./PLAN_471_AI_provider_DI接线切片.md)：`SettingsService` 新增 `ai_assistant_enabled_v1` 布尔开关（KV 通道零 schema 迁移，默认 false，不存凭据）；`AppDependencies` 组装 `OpenAiCompatibleProvider`（enabled/key reader 委托 settings/secure storage slot `ai_assistant.api_key.v1`）+ 本地模板 fallback → `AiAssistantService`，暴露为 `aiAssistantGateway` 依赖。不在启动时 `refreshAvailability()`，用户不开启即等于无 AI。
- 新增 4 项测试（默认降级、无 key 降级、双条件可用、activeProviderId 反映 fallback）。
- 验证：4 项新测试通过；22 项既有 AI 测试不受影响；`flutter analyze` 0 error；格式与 diff 检查通过。
- 未接设置页 UI/AppState AI 调用入口/新 i18n key（用户授权流程留后续切片，需用户决策）；endpoint/model 为常量占位，设置页切片再暴露编辑。
