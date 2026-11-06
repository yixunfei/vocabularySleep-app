# 学习与练习深入优化整体验收证据记录（PLAN_453）

> 2026-11-06 PLAN627：校准[真机SOP](LEARNING_PRACTICE_DEVICE_PROFILING_SOP.md)，[只读前置检查](device_preflight_20261106.json)确认素材/参数/引用，ADB为空。未安装或实测，物理设备/峰值/交互与暂停迁移门禁继续未完成；不得以准备文档替代验收。

> 2026-11-06 PLAN626：[未知排名查询实验](performance_626/README.md)834页一致、源SHA保持；ID子查询仍线性扫描，未替换生产或把原2.2标完成。下一步聚焦目标设备/峰值/交互与暂停迁移门禁，保留未知排名和完整JSON树限制。

> 2026-11-06 PLAN625：[窗口缓存诊断](verification_625/README.md)补齐实例命中/缺失/淘汰快照，原2.8设施已具备；开启17通过、关闭13通过/4专用跳过。生成50k计数验证不代替真实设备性能；未知锚点分页、峰值、暂停迁移仍待。

> 2026-11-06 PLAN624：[原46项矩阵差异](performance_624/acceptance_delta.md)更新至623证据，补首页selector构造诊断（学习/练习p95 1/101µs）；58Widget/6解析器/原生两项通过。窗口命中计数仍缺，原2.8恢复未完成；真机/峰值/暂停迁移保持边界。

> 2026-11-06 PLAN623：[学习摘要异步化](performance_623/README.md)后真实50k学习/练习各25次p95 69.875/68.260ms，均<300ms，学习慢build14→0。全量1796/22及Windows80.2秒/Android41秒检查通过，当前业务/正式基线623。首轮超时保留，未证实其原因；真机/峰值/暂停迁移仍未验收。

> 2026-11-06 PLAN622：[已加载词书首页各25次](performance_622/README.md)学习/练习p95 55.162/83.545ms、max56.695/83.701ms，全部<300ms；但学习49帧14慢build，同步today.plan全在build内，下一项异步化并复测。此为桌面已加载词书/预热场景，不是冷启动或跨页计划对象缓存。业务/正式基线621，真机及暂停迁移仍待。

> 2026-11-06 PLAN621：[恢复大行更新合并](performance_621/README.md)后混合100题切题p95 71.764ms，三类均达100ms门槛；事务p95 34.173ms。完整队列/恢复定义queue SHA/回执/事件通过，1慢raster16.697ms保留。全量1788/22、Windows87.5秒/Android48秒及包检查通过；当前业务/正式产物基线621。下一项缓存首屏，真机与暂停迁移仍待。

> 2026-11-06 PLAN620：[混合100题功能通过但性能未通过](performance_620/README.md)，切题p95 110.022ms/三类均超100ms，反馈p95 36.900ms通过；607切题帧1慢raster。下一步拆分worker事务（p95 64.969ms，包含于往返），不把功能测试通过当性能门禁通过。615业务/正式产物保持，缓存首屏、真机和暂停迁移仍待。

> 2026-11-06 PLAN619：[真实50k拼写100题](performance_619/README.md)反馈p95 37.104ms、切题p95 90.152ms/max95.993ms，全队列/100正确回执/事件和操作帧通过。首轮诊断输入通道失败保留并修正；混合、缓存首屏、真机IME/触控仍待。业务/正式产物保持615，暂停迁移不重启。

> 2026-11-06 PLAN618：[真实50k释义选择100题](performance_618/README.md)反馈p95 34.332ms、切题p95 80.837ms（max119.669ms），独立SQL/全部正确回执与零慢操作帧通过。补充617闪卡证据；拼写/混合、缓存首屏及物理设备仍待。业务/正式产物保持615，暂停迁移不重启。

## 文档信息

- **日期**：2026-10-07
- **配套计划**：[`PLAN_453`](../../plans/PLAN_453_学习与练习深入优化执行计划.md)
- **性质**：整体验收证据固化（阶段 6 收尾）。本记录汇总各阶段的可复现验证证据，不构成真机性能结论。

## 当前验收复核（2026-11-06，PLAN_612）

PLAN_617补充：[100次真实UI答题](performance_617/README.md)桌面flashcard无弹窗场景就绪p95 85.626ms<100ms，max114.294ms保留；534答题帧0慢build/raster。50000队列/定义和100回执/事件/SQL/素材通过，原生2项、2文件分析/格式、9项Python通过，仅诊断。下一项客观题计时边界与重复样本；不推广真机或其他题型。

PLAN_616复测：[当前完整会话/恢复](performance_616/README.md)原生2项、50000内容/ID/SQL/源SHA通过，当前进入5.150秒/恢复11.794秒。12解析器测试通过，但全量Timeline存在缺失起点；实际备份回传和500组选定内容事件独立通过。1512阶段帧0慢build/3慢raster，RSS采样613.96MB非峰值。仅诊断，615业务全量及正式SHA保持；下一项连续答题p95。

PLAN_615补充：[完整字段修复](verification_615/README.md)通过6项旧代码失败复现，新增9项/94联合/最终1785全量与22跳过；六文件分析/格式、Windows Release94.9秒和Android Debug57秒通过。真实50k/241895字段与原SHA保持。必要字段读取改变成本，旧性能时间保持历史事实；下一步当前完整会话/恢复基线。

PLAN_614补充：[固定投影与范围](verification_614/README.md)、[回归](verification_614/regression.json)117专项、全量1776/21（5:39）、六文件分析无问题/格式、Release95.9秒通过；真实50k只读字段一致且源SHA保持。旧schema导入/其他领域保留，未宣称性能收益。下一项直接合并/upsert完整字段保留验证。

PLAN_613复核：[46条要求与七项指标矩阵](verification_613/README.md)及[本轮验证](verification_613/regression.json)已固化。Node24通过；全仓分析0 error/4 warning/134 info，退出1，未称全绿。正式Android Debug42秒构建及包检查通过，保留失败日志/旧包；无真机。612业务源码/全量/Windows产物经哈希核对，历史试验不重复执行。

PLAN_612补充：[页面API契约](performance_612/README.md)最多100条，超额明确拒绝、非正请求不查询，坐标/总量不截断，未使用宽默认入口移除。[75联合、8页面、4最终契约、全量1776/21、4文件分析0 error/warning/7既有info、格式/i18n及Release94.1秒](performance_612/regression.json)通过。611真实50k/原生证据保留未重复；不声称新性能收益。下一步按453原验收审计剩余本机/外部/暂缓项，全部未完成门禁保持。

PLAN_611补充：[已知目标首窗](performance_611/README.md)采用1个标量锚点与当前DB排序，真实50k834窗口lite投影一致；48k宿主p95 1398→215µs，首屏仍直接查询。实际25目标SQL/可命中行与未加载状态通过，p95 50.657ms、842操作帧零慢build/raster。[54联合、全量1772/21、9文件分析0 error/warning/5既有info、格式/i18n及Release76.9秒](performance_611/regression.json)通过。无目标OFFSET和其他门禁继续；下一项分页请求上限/宽默认契约，不宣称显著整页或设备提速。

PLAN_610补充：[延迟分页offset坐标修复](performance_610/README.md)不再截100000；100181合成SQLite3项失败回归修复，正确跨页/缓存/末页且主词表未加载。[48联合、全量1766/21、2文件分析0 error/warning/5既有info、格式/i18n、真实50k正反各834页及Release77.2秒](performance_610/regression.json)通过。此为正确性修复，不是首次随机OFFSET成本或手机性能验收；下一项评估已知目标游标复用。

PLAN_609补充：[重复首次自动滚动修复](performance_609/README.md)有旧代码失败回归及前后真实50k证据；首次310.183→34.998ms，25次最大52.951ms，p95约52.7ms基本不变，882操作帧零慢build/raster。目标/SQL/源SHA及主词表未加载保持。[8页面、全量1763/21、4文件分析0 error/warning/30既有info、13项Python、格式/i18n及Release76.6秒](performance_609/regression.json)通过。下一项延迟分页offset截断边界；不外推冷缓存/真机/峰值。

PLAN_608补充：[25个首次分散目标](performance_608/README.md)全部目标/可命中行/SQL通过，deferred保持未加载。就绪p95 52.492ms，首次300.463ms保留；896操作帧2慢build/2慢raster，不是冷缓存或真机证明。[2文件分析/格式、10项Python与606冻结摘要/正式SHA](performance_608/regression.json)通过；仅诊断，606全量/Release保持。下一步检查首次跳转与任意OFFSET实际成本。

PLAN_607补充：[五范围200次跳转](performance_607/comparison.json)全部目标/可命中行/SQL通过，deferred保持未加载；word/meaning范围26518/17355条，fuzzy/all各50000条。6708操作帧2慢build/2慢raster保留，近端p95约269–282ms、远端35–53ms；不同冷随机页尚未覆盖。[1文件分析/格式、6项Python及正式产物SHA核对](performance_607/regression.json)通过，仅诊断不重跑606全量/Release。

PLAN_606补充：[前缀候选计划](performance_606/regression.json)保持完整匹配/排序，远端宿主p95 7.463ms。实际已加载无搜索近/远各20轮目标/可命中行与独立SQL通过，页面就绪p95 282.361/35.599ms，最多120驻留词；1245操作帧无慢build，1帧raster17.129ms保留。52联合、全量1762/21、5文件分析/格式、3项Python与Release72.1秒通过。下一项筛选范围前缀及未加载随机窗口，不外推真机与所有OFFSET。

PLAN_605补充：[前缀目标复用](performance_605/regression.json)减少重复查找，补未加载词库按ID定位；7专项/实际Widget与真实50k三目标25轮一致通过。49k目标查询p95 Indexed135.406ms（旧280.179ms），仍有同步扫描，不是页面/真机帧证据。全量1760/21、5文件分析0 error/warning（35既有info）、Release75.4秒及i18n检查通过。下一步覆盖索引候选与必要的后台执行，首次任意OFFSET等仍待。

PLAN_604补充：[worker回传](performance_604/backup.json)首次和恢复均完整，恢复备份4.080秒中复制1.807/完整性2.264秒，保护规则保持。默认/Trace各25专项、2文件分析/格式、3项Python、真实50k全字段/持久状态、[Release76.7秒](performance_604/regression.json)通过；601全量仍为最新全量。下一步随机定位/大OFFSET，不重复已完成备份诊断；恢复8.366秒仍未达门禁。

PLAN_603补充：[备份分段](performance_603/entry_backup.json)首次备份2.926秒中复制0.953/完整性1.963秒；恢复短生命周期worker事件缺失，分析器明确拒绝，未外推。25专项、1文件分析/格式、4项Python、完整50k内容与持久状态、[Release77秒](performance_603/regression.json)通过。仅诊断，无性能优化结论；下一步补齐worker诊断传递，所有保护与外部门禁保持。

PLAN_602补充：[完整会话/恢复](performance_602/regression.json)实际两项通过，新增采样后恢复全部字段SHA校验，独立50000队列/定义/两答案/租约/SQL/素材SHA通过。进入5.293秒未改善，恢复8.659秒；1275操作帧零慢build、1帧raster17.443ms，采样RSS609.86MB。仅诊断，601全量及正式产物SHA保持；下一步核对565实验后处理具体备份/检查成本，不省略安全契约。

PLAN_601补充：[等价清洗优化](performance_601/regression.json)全量1757通过20条件跳过（5:01）、68专项、4文件分析/格式、3项Python与正式Release82.0秒通过。20轮完整Review中位2.698秒、p95 3.189秒，较599中位改善而尾部收益有限；8394操作帧无慢build/raster，完整内容/SQL/源SHA通过。RSS末点更高，不称内存改善。下一步复测完整50k练习与恢复，其余门禁保留。

PLAN_600补充：[完整Review等待](performance_600/repeat_wait.json)两次原生确认主成本为完整词条解码压缩2.562/2.520秒，SQL取行约0.45秒、排序15/21ms；没有字段回退，不把嵌套跨度相加。两轮完整SQL/内容/SHA、35专项、6文件分析/格式、4项Python、Release78.4秒通过，[回归](performance_600/regression.json)明确仅诊断且未重跑全量。下一项fromMap内部JSON/字段构造的具体重复成本；既有Row/Map对照及缓存不重复，其他门禁不变。

PLAN_599补充：[Profile20轮](performance_599/profile_summary.json)每轮全50000内容校验，60阶段9172帧零慢build/raster，149秒RSS采样最大549.86MB，后四退出点约396–408MB；[Debug10轮](performance_599/debug_summary.json)GC后Review页面/状态及集合widget均0，WordEntry固定130。总堆仍增长且诊断记录持有内存，约2.5分钟不代表长期/手机峰值或全应用无泄漏。完整SQL/字段/内容/SHA、2文件分析/格式、4项Python与两原生流程通过，[回归](performance_599/regression.json)明确未重跑全量/正式Release。重复打开Review就绪p95仍3322.439ms，下一项定位完整准备等待，其他门禁不变。

PLAN_598补充：[相同设置免写入](performance_598/regression.json)18专项与全量1757通过19条件跳过（4:55），5文件分析/格式、Release81.4秒通过。真实50k两场景完整内容/SQL/源SHA和原设置字节一致；已有正确设置收藏/任务零写入、检查6.649ms，首次必要修复75.894ms仍在，[对照](performance_598/comparison.json)。同一SQL保证每次重新判断，保留类型修复与595有效性；已有设置启动5.631秒且最大build37.892/raster86.751ms，不能视为冷绘制/完整恢复/峰值及真机门禁通过。

PLAN_597补充：[后台设置准备](performance_597/regression.json)最终全量1754通过19条件跳过（4:51），13文件分析无问题、6项Python校验与Release74.8秒通过。三轮真实50k完整内容/SQL/源SHA及设置TEXT/字节一致通过；[三轮写入](performance_597/comparison.json)95.797/25.556/26.666ms保留首次反证，不能声称稳定25ms或无阻塞。595完整有效性与发布屏障保留；最终启动5.482秒、最大build32.160/raster81.011ms及Review3.191秒仍待，其他真机/峰值/完整恢复门禁不变。

PLAN_596补充：[启动分段](performance_596/final_startup.json)最终105.513ms间隔与99.542ms收藏保存对齐，整理排序21.403/编码21.836/设置写入56.295ms；完整启动帧仍有30.913ms build/82.418ms raster。仅新增显式Trace诊断，尚未优化该保存路径；[验证](performance_596/regression.json)专项和三次真实50k内容校验通过、Release74.1秒，未重跑全量。ring截断、跨界规则修正及首稿编译失败保留；不能将样本差异当提速或追溯归因595未记录时间戳的间隔。

PLAN_595补充：[异步恢复接线](performance_595/regression.json)8项竞争/重置/写锁专项及最终1750通过18跳过（5:12），分析0 error/warning与8既有info，Release77.3秒通过；[真实50k](performance_595/summary.json)完整收藏/Review/字段/SQL/源SHA通过。整体启动6.018秒，计时器最大间隔162ms仍需分段；七阶段629帧零慢build，progress raster31.055ms与Review等待3.750秒仍保留。当前已接AppState并保护过期结果，不能沿用594“未接线”为当前状态；仍不构成整个启动/真机/内存门禁通过。

PLAN_594补充：[只读成员扫描](performance_594/native_host.json)完整50000身份/源SHA/SQL通过，43195条无顶层UID仍保留完整回退；[最终回归](performance_594/regression.json)1742通过18条件跳过（4:52）、5文件分析/格式通过，初次夹具与专项超时记录保留。服务未接AppState，页面仍使用592同步恢复；宿主后台事件循环响应不等于页面/真机验收。未重跑Profile/Release，下一步刷新合并与过期保护后再测实际入口。

当前业务源码与正式Windows/Android产物基线为PLAN_615；PLAN_613的46条矩阵保留复核时事实，615修复完整字段读取。旧性能计时属于各自源码，不直接当当前性能。下表及[46条矩阵](verification_613/README.md)优先于历史记录。真实50k已具备，不再下载；引用历史报告不代表本轮重跑。主计划仍进行中，不能按勾选比例判断完成。

| 原始验收范围 | 最新直接证据 | 当前结论及缺口 |
| --- | --- | --- |
| 阶段0：真实数据与可重复基线 | [真实50k逐条来源与导入](LEARNING_REAL_50K_BASELINE_20261102.md)，[589独立核对](performance_589/summary.json) | 50000条真实词库、导入画像与Windows样本完成；Android型号/系统和同设备比较仍缺 |
| 阶段1：canonical迁移 | 472–475设计、离线UID和内存三表试验，见历史索引 | 按用户2026-11-01指示暂缓；不把设计当真实库迁移，也不擅自恢复实施 |
| 阶段2：分页、搜索、范围完整性 | [538全库服务遍历](performance_538/native-profile.json)、[540窗口与快照](performance_540/regression.json)、[547实际滚动](performance_547/regression.json)、[611已知锚点](performance_611/regression.json)、[612页面边界](performance_612/regression.json) | 单页最多100，完整ID、60条/4页词条窗口、相邻游标/已知锚点与测试场景成立；不意味着所有随机OFFSET/其他扫描消失，长时峰值和真机仍未验 |
| 阶段2：今日计划与集合构建 | [579返回首页](performance_579/summary.json)、[589冷打开](performance_589/comparison.json)、[593密集排序](performance_593/comparison.json)、[598设置与启动](performance_598/comparison.json) | 今日计划/自由练习冷打开及密集Review排序对应慢build已处理；595后台恢复、597后台编码、598相同设置免写入已接线。601完整Review中位2.698秒/p95 3.189秒，首次修复75.9ms及冷绘制仍待；不能外推为所有报表/真机通过 |
| 阶段2/3：完整会话、恢复与内存 | [616当前基线](performance_616/README.md)、[599历史循环](performance_599/regression.json) | 615代码当前完整50000内容/恢复SHA、ID与SQL通过；进入5.150秒/恢复11.794秒，1512阶段帧0慢build/3慢raster。全量Trace部分缺失，选定内容/备份实际回传独立有效。599短时对象释放不代表当前长时/手机峰值，流畅帧不证明加载快 |
| 阶段3：学习闭环与提交 | [Android恢复](android_520/result.json)、[双进程所有权](android_522/result.json)、[612全量](performance_612/regression.json) | 目标/计划/质量/错因、恢复与幂等已有专项和回归；真机仍待。业务应用使用WAL，DELETE协议测试不是应用DELETE模式验收；旧owner兼容按用户要求暂缓 |
| 阶段4：窄屏、触摸、键盘、TTS | [589横屏/键盘/2x字体与重试](performance_589/regression.json)、[535平台回调与包](verification_535/regression.json) | Widget与桌面证据只覆盖相应场景；真实IME、触摸/滚动竞争、读屏、TTS及低端Android待验。535旧回调防护不等于停止已开始音频 |
| 阶段5：AI可选且离线可用 | [503实施与专项](../../plans/PLAN_503_AI辅助学习实装与验证.md) | 授权设置/入口/缓存/限流/取消/降级已实现；fake/注入HTTP不等于真实服务商验收。未新增在线请求或读取凭据 |
| 阶段6：当前回归与发行 | [615回归及构建](verification_615/regression.json)、[615 Android](verification_615/android.json) | 最终1785通过/22条件跳过（4:58）、94联合、六文件分析无问题/格式、Windows Release94.9秒、Android Debug57秒；全仓分析保留613的0 error/4 warning/134 info及退出1。612 i18n审计保留，本轮新增/退休0，未验物理设备 |

PLAN_591补充：[progress冷打开](performance_591/regression.json)已采两次六轮原生稀疏场景、各319帧/零慢build，就绪约202–229ms，首次raster各有约27ms慢帧；源库/副本/ID/SQL/SHA独立通过。首次45秒就绪超时未归因，保留失败，不能用后续通过宣称修复。下一项为密集集合/Review；没有历史进度的稀疏progress不代表密集报表验收。当前产品仍589，本轮仅诊断。

PLAN_592补充：[密集收藏与Review](performance_592/regression.json)发现并修复启动/刷新仅恢复100成员（默认查询限制）；现100条分批完整读取，203回归和实际50000成员/全内容SHA通过。产品基线更新至592，最终全量1722通过17跳过、Release85秒；首次全量两项进程测试失败、专项复核与4并发全量通过均记录。密集Review就绪3.207秒，到期/弱项/字母排序仍有80.253/97.759/27.283ms慢build，下一项处理排序；本切片不证明同步成员扫描成本、历史密集报表或真机门禁完成。

PLAN_593补充：[Review后台准备对照](performance_593/comparison.json)保留全内容，最终四排序158帧最大build1.770–3.511ms/零慢build及raster，就绪41.556–75.136ms。产品基线更新至593，[全量1738通过17跳过/Release77.2秒](performance_593/regression.json)；中间样本首轮两raster慢帧、当前progress首轮27.320ms仍保留，不能声称所有冷帧达标。Review完整准备3.120秒不作墙钟改善结论；下一项同步特殊集合成员恢复扫描/OFFSET，原整体与外部门禁继续。

### 阈值与证据口径

[开发指南](LEARNING_PRACTICE_DEVELOPMENT_GUIDE.md)要求缓存命中首屏<300ms、15k搜索p95<250ms（至少20次）、下一题p95<100ms、写入不阻塞主isolate、有限hydrate窗口、导入不超过设备安全内存余量及真机无持续掉帧。当前证据不能替代这些目标的真机验收：

- 589冷打开墙钟含异步就绪和400ms停留，不能据此判定缓存首屏300ms是否达标；帧耗时和就绪时间分开统计。
- 583/616两次答案不是p95；617已补100次桌面flashcard样本且p95=85.626ms，其他题型与设备尚缺。50000词完整恢复不是缓存首屏同一场景。
- 547只覆盖两种查询前300条正反滚动；538全库服务遍历不是整库UI滚动。
- 堆采样、进程RSS采样与精确峰值不同；桌面单次最大值不证明手机导入安全余量。
- 首轮raster慢帧仍保留；首页帧起点间隔包含闲置，不直接据此断言主线程阻塞。

### 下一步及完成所需证据

1. **本机下一切片**：617的100次桌面flashcard就绪p95=85.626ms，已满足该场景原100ms目标。接着核对释义选择/拼写/混合的反馈与下一题操作边界并补重复样本，再补缓存首屏300ms；不把一种题型通过代表全部场景。
2. **剩余本机性能**：完整恢复墙钟、首次raster、未覆盖扫描/随机定位与长时内存。已有对应场景通过不重复同样切片；需要明确新覆盖或新假设，且不能削弱备份、身份校验或内容保留来提速。
3. **外部门禁**：按[真机SOP](LEARNING_PRACTICE_DEVICE_PROFILING_SOP.md)补型号/系统/构建和15k/50k相同步骤，实际IME/触摸/TTS/读屏、导入峰值；真实服务商仅在另行授权调用时验证，原AI接口验收允许fake。无设备时继续本机项，但不标整体完成。
4. **用户暂缓/不支持范围**：canonical迁移与旧owner兼容保持暂缓。应用DELETE不是当前可选模式，不为补验收而切换活动库。

2026-11-06只读ADB盘点仅emulator-5554（x86_64），无物理设备；未操作该模拟器。产品范围、版本1.0.2+3和schema未变，PROJECT_DOMAIN已核对无需修改。

## PLAN_536–551历史复核（保留原始结论，不作为当前待办）

本次核对基于PLAN_536复核及PLAN_537–551当前源码/原始JSON，而非旧聊天或旧完成率。下方10-07记录仅说明当时交付；其中“无50k素材”“AI授权UI未实现”“恢复尚未接页面”等早期描述不再代表当前状态。主计划仍未完成，不能用阶段条目勾选数计算整体验收通过率。

PLAN_540补充：显式整书完整ID＋60条/4页，进度/今日计划/词道ID筛选，播放后台稳定快照及失效隔离。100001边界、真实50k全库正反/快照、Windows页面9:00通过；98次Dart堆观察75.0–163.7MB，非峰值/RSS。最终1616通过/5跳过、分析0 error/warning及7既有info、Release101.2秒；[完整证据](performance_540/regression.json)。旧计数保留对应历史切片，不作最新结论。

PLAN_541–542补充：精确文本聚焦避免逐词解码；到期队列按索引排序，耗尽配额只计数。最新全量1622通过/6条件跳过、4文件分析0问题、Release99.7秒通过，[542证据](performance_542/regression.json)。同日期50k仍需线性读词头，单次约1.12秒，不算帧率门禁通过；非空集合匹配继续待办。541的78专项与80秒构建见[541证据](performance_541/regression.json)。

PLAN_543补充：同日期复习用标量词头替代全部lite词条解码；同源50k单次约296ms、词条缓存60，非p95或帧率门禁。最新全量1625通过/6跳过、9文件分析0问题、Release101.4秒通过，[543证据](performance_543/regression.json)。下一步非空集合及同步计划/完整会话成本与持续帧；外部设备门禁仍保留。

PLAN_544补充：任务/收藏缓存先按标量身份匹配，命中项才解码；切书期间使用loaded owner。真实50k三键及反向与旧完整身份一致，单次379ms不是帧率/真机结论。最新全量1629通过/7跳过、11文件分析0 error/warning与2既有info、Release97秒通过，[544证据](performance_544/regression.json)。练习历史匹配及同步标量扫描仍待。

PLAN_545补充：历史匹配按标量候选读取，保留归一化身份、旧词头和记录代表覆盖。最终39专项、真实50k及源SHA通过；单次474ms不是帧率证据。全量1630通过/7跳过，最终局部补充另经专项；8文件分析无问题、Release84.7秒通过，[545证据](performance_545/regression.json)。同步扫描、完整会话及持续帧继续待办。

PLAN_546补充：已有完整身份记录优先解析，2000词及跨书同形词两条路径查询2→0，旧词头仍查当前scope。67专项/恢复25项及2文件分析通过，[546证据](performance_546/regression.json)。本轮未重复全量/构建/50k计时；未解析历史/集合扫描与持续帧门禁仍待。

PLAN_547补充：真实50k word/tion前300双向fullyLive滚动帧采样，原生4:01通过；5453/5404帧，build p95 0.942/0.867ms、raster 0.542/0.416ms，超过16.67ms帧1/0。SQL/原始帧独立复算和缓存240通过，[547证据](performance_547/regression.json)。只支持本桌面测试滚动场景，不能替代完整显示节奏、同步派生/所有操作、峰值内存或真机门禁。

PLAN_548补充：普通文本清洗快速路径与旧算法10000组独立对照通过；真实50k集合单次376→210ms、历史468→230ms，源SHA及调度顺序不变。全量1632通过/7跳过、36专项、2文件分析/格式及Release99.6秒通过，[548证据](performance_548/regression.json)。这不是UI/真机p95；同步扫描、完整会话与设备门禁仍未完成。

PLAN_549补充：每题干扰项采用有界均匀抽样，真实50k宿主100题p95 4469→112µs；初始化仍约913ms，额外索引列表尚未测峰值。7专项/真实1项/全量1635通过8跳过，分析/格式与Release99.3秒通过，[549证据](performance_549/regression.json)。不能替代完整会话UI/恢复准备/真机门禁。

PLAN_550补充：大队列内容索引后台准备与页面双就绪门禁接通，退出/停用/重试、富字段100/101分界通过。真实50k worker894ms期间父timer89次/最大间隔12.9ms，不当UI帧率。全量1642通过8跳过、32联合/最终7守卫、7文件分析/格式及Release104.5秒通过，[550证据](performance_550/regression.json)。完整队列物化、恢复保存、复制峰值和真机仍待。

PLAN_551纠正完整队列缺口：此前50k内容测试未经过恢复门禁，原1MiB/10k限制会拒绝整个作用域。现统一50000条/16MiB，真实独立副本注册及关闭/重开后完整恢复50k顺序/身份/SQL/源SHA通过；恢复29.6秒仍未达性能门槛。42专项/真实1项/全量1644通过9跳过，分析0 error/warning及1既有info、Release103.2秒通过，[551证据](performance_551/regression.json)。页面启动/答题/峰值/设备不能由容量测试替代。

| 验收范围 | 当前直接证据 | 结论与缺口 |
| --- | --- | --- |
| 阶段0：15k/真实50k画像、采样可复现 | [真实50k来源/逐条对应/导入报告](LEARNING_REAL_50K_BASELINE_20261102.md)；[535当前回归与命令](verification_535/regression.json) | 真实素材与桌面画像已具备；设备型号/系统/采样条件仍空缺，未证明真机目标 |
| 阶段1：canonical字段/映射/失败回滚 | 472–475设计与内存试验，见下方历史索引 | 用户2026-11-01明确暂缓迁移/兼容；不把设计/内存试验当完整真实库迁移，不擅自恢复实施 |
| 阶段2：40–100窗口/游标、按需查询 | [537实现与验证](../../plans/PLAN_537_词库页面有界按需窗口.md)：页面60条/4页LRU，搜索完整ID/数量与解码页分离；远端双向sliver锚点及50k末词跳转/回滚/回顶测试 | 页面累计前缀与搜索100条截断已修；**组合任务仍未完成**，538已补延迟相邻页双向游标及[真实50k全库服务遍历](performance_538/native-profile.json)；首次随机OFFSET、全量已加载词库/宽默认值、长时峰值与真机门禁仍待 |
| 阶段2：搜索与分页正确性 | [537四模式200样本及两模式前300条正反滚动](performance_537/search-page-profile.json)，[独立核对](performance_537/verification.json) | 独立SQL顺序/唯一性通过，覆盖原100条边界；Windows含防抖p95 237–397ms。未覆盖全50k滚动/真机IME，原533前65条不能证明无截断 |
| 阶段2：切题/写入/慢帧与内存 | [531三组真实50k库核对](performance_531/verification.json)，[同场景原始页面结果](performance_531/settled-page-profile.json) | 桌面行为/采样有效；帧率、导入峰值、设备安全余量、同设备前后对照仍未达成。未建立“无持续掉帧”结论 |
| 阶段3：恢复、提交幂等、计划、质量/错因/报告 | [Android备份恢复](android_520/result.json)、[Android应用双进程锁与恢复](android_522/result.json)；当前全量包含目标/计划工作流、质量持久化、结果回顾测试 | 真实SQLite和模拟器应用证据覆盖对应场景；不能外推低端真机或未测跨端。当前业务库启动/导入请求WAL，DELETE独立协议与备份不能称应用DELETE运行 |
| 阶段4：375dp、操作可达、键盘/手势、TTS状态 | 目标/计划/AI七语言大字与键盘Widget回归；[535实际页面回调竞争及Android包核对](verification_535/regression.json)、[APK](verification_535/android-build.json) | 阶段4整体验收未完成；Widget尺寸模拟不等于IME/触摸/读屏/真机。535只防旧回调启动，不停止已开始音频，534只防过期失败回退 |
| 阶段5：默认关闭、凭据隔离、离线/失败/取消可用 | `ai_study_controller.dart`、`ai_study_controller_test.dart`、`ai_study_ui_test.dart`和`openai_compatible_provider_test.dart`；[503实施与54项专项](../../plans/PLAN_503_AI辅助学习实装与验证.md) | 设置授权UI已实现，不能再列为缺失；注入HTTP/fake provider不证明真实服务商连通性。未在本轮读取密钥、启用在线或发起付费请求 |
| 阶段6：测试/分析/i18n/文档与发布 | [535原始回归日志SHA与结果](verification_535/regression.json)、[正式Android包核对](verification_535/android-build.json) | 最新539全量1601通过/4 opt-in跳过及Windows Release通过，见[回归记录](verification_539/regression.json)；真实50k服务专项证据保留538记录；分析0 error/warning、5既有info。不是全项目零lint、真机业务验收或全部性能门禁通过。历史证据仍保留 |

设备只读核对：2026-11-05 `adb devices -l`只有emulator-5554和emulator-5556，均sdk_gphone64_x86_64；无物理设备。不操作/重启现有模拟器。真实50k素材已到位，不再以素材缺失作为阻碍。

### 当时的后续安排（已由上方PLAN_590取代）

1. **优先本机后续**：PLAN_537已修页面累计前缀、100条搜索截断和远端未知前缀布局，保持完整搜索scope。538已补无搜索延迟相邻页游标及全库服务遍历，539已修目录隐式整书读取及三种排序定位，540已补显式整书按需索引与稳定会话，继续核对首次随机OFFSET、文本焦点/非空集合扫描、密集到期排序/完整会话成本及持续UI帧；不以缓存上限代替整页保留量和设备峰值证据。
2. **性能证据**：537真实50k前300条双向滚动已通过，桌面回滚时Dart堆约95MB是单次观测，不是峰值或达标证明。540已补98次主isolate堆观察（非峰值）及初始60/最终240词条保留；继续长时帧与不同密度验证，区分UI窗口、ID投影、完整会话快照；无需重新下载素材。
3. **外部验收**：按[真机SOP](LEARNING_PRACTICE_DEVICE_PROFILING_SOP.md)填写实际设备/系统/构建，采集15k/50k首屏、搜索、下一题、写入、hydrate、峰值内存与帧率；实际触摸/键盘/IME/TTS/读屏和真实服务商验证独立完成。模拟器或桌面通过不能替代。
4. **用户暂缓**：canonical完整迁移与旧owner兼容保持暂停实施范围，不创建隐性兼容承诺。应用DELETE不是当前用户可选模式；将来若纳入支持，需先明确一致策略并完整验收，不能通过切换活动库“补绿”。

上述复核识别了具体未完成项，不是全计划完成审计通过，也不宣称逐个历史测试用例已重新人工审阅。

## 一、整体验证命令结果（2026-10-07 复核）

> 2026-10-30 复核说明：下文保留 10-07 的原始交付记录与计数，当前状态以 [PLAN_453](../../plans/PLAN_453_学习与练习深入优化执行计划.md) 顶部摘要为准。阶段 0 的真机模板未填，阶段 3 的快照恢复仅在服务层验证、尚未接实际会话页；阶段 4 原“5/6”标题与两项未完成清单不一致，不能用于计算验收完成率。本机新验证见 [PLAN_479](../../plans/PLAN_479_重装后复核与练习生命周期收尾.md)。

| 验证项 | 命令 | 结果 |
|---|---|---|
| Flutter 全量测试 | `flutter test --no-pub` | **1048 项全部通过** |
| Node 脚本测试 | `node --test scripts/tests/*.test.js` | **24 项全部通过** |
| i18n placeholder 审计 | `node scripts/audit_i18n_placeholders.js` | missing=0、mismatch=0、missingParams=0 |
| 完整代码分析 | `flutter analyze --no-pub` | **0 error**；4 warning（未跟踪临时工具 `tool/list_s3_wordbooks.dart`，不属本计划范围）；131 info（既有风格 lint） |
| 格式与 diff | `dart format`、`git diff --check` | 通过 |

## 二、六阶段交付与证据索引

### 阶段 0：基线与数据画像（5/6）

- 15k 词库静态画像：[`LEARNING_PRACTICE_BASELINE_20260927`](./LEARNING_PRACTICE_BASELINE_20260927.md)（PLAN_454）
- 回归固定：63 项判题/SM-2/播放/迁移/搜索测试（PLAN_454）
- 桌面 Stopwatch 基线：9 操作 × 25 次（PLAN_476，`build/profile-learning-operations-20261007.json`，标注非真机）
- 真机采样 SOP：[`LEARNING_PRACTICE_DEVICE_PROFILING_SOP`](./LEARNING_PRACTICE_DEVICE_PROFILING_SOP.md)（PLAN_477）
- **未处理**：50k 采集（无 50k 真实样本，环境/资源依赖）。

### 阶段 1：canonical schema v2（4/6，设计+验证完整）

- 离线映射统计：[`LEARNING_PRACTICE_CANONICAL_MAPPING_20260927`](./LEARNING_PRACTICE_CANONICAL_MAPPING_20260927.md)（PLAN_455，估算减 73.64%）
- 字段规范：[`LEARNING_PRACTICE_CANONICAL_V2_FIELD_SPEC`](./LEARNING_PRACTICE_CANONICAL_V2_FIELD_SPEC.md)（PLAN_472）
- 映射规则：[`LEARNING_PRACTICE_CANONICAL_V2_MAPPING_RULES`](./LEARNING_PRACTICE_CANONICAL_V2_MAPPING_RULES.md)（PLAN_472）
- 迁移 ADR：[`ADR_473`](../../decisions/ADR_473_wordbook_canonical_schema_v2_migration.md)（PLAN_473，双库影子迁移，状态：提议中）
- entry_uid 算法验证：PLAN_474（15k mappingRate=1.0、确定性 true、0 冲突）
- v2 schema 最小闭环验证：PLAN_475（临时内存库三表 15,000 行、rowParity/detailParity=true、抽样全有效）
- **未处理**：schema 实施、完整真实结构库迁移验证（需 ADR 转「已接受」+ 复制数据库）。

### 阶段 2：查询、导入和内存性能（8/8 完成）

- 显式列查询 + 默认 limit 100 + `_inflateWordEntry` 去重 + 慢查询日志（PLAN_457）
- FTS5/前缀索引迁移成本评估：[`LEARNING_PRACTICE_SEARCH_INDEX_EVALUATION`](./LEARNING_PRACTICE_SEARCH_INDEX_EVALUATION.md)（PLAN_465，实测 FTS5 可用）
- hydrate 缓存 LinkedHashMap LRU O(1)（2026-10-07）
- 导入流式化现状评估（PLAN_466，当前架构已满足字面要求）
- 搜索取消/代际提交复核（既有机制满足）
- 练习事件队列 O(1)（`Queue.removeFirst()`）

### 阶段 3：学习闭环与会话引擎（7/7 + 验收达成）

- 接口抽离：`LearningScheduler`/`PracticeSessionEngine`/`QuestionGenerator`（PLAN_459）
- 质量四档 + 旧记录解释：`AnswerQuality`（PLAN_460）
- 错因规则建议：`LocalWeakReasonAdvisor`（PLAN_460）
- 目标模型 + 进度聚合：`LearningGoal`/`LearningProgressService`（PLAN_461）
- 只读派生层接入：`learningProgressReport`/`learningDailySchedule`（PLAN_467）
- 目标 settings 持久化：`learning_goal_v1` KV 通道（PLAN_468，零 schema 迁移）
- 3 步目标向导 UI：`PracticeLearningGoalCard`/`LearningGoalSetupSheet`（PLAN_469，23 个新 i18n key）

### 阶段 4：移动端 UX（5/6）

- 练习首屏重排：快速启动卡前移（PLAN_462）
- 详情/统计/导入高级选项/算法设置拆子页或抽屉（复核已满足）
- 切题/输入/TTS/错误反馈状态明确（复核已满足）
- selector/局部 ValueListenableBuilder 重建范围控制（复核已满足）
- **未处理**：文字/触摸/键盘/手势/横竖屏检查、低端 Android 真机回归（需真机/窄屏）。

### 阶段 5：全局 AI 辅助接口（6/6 完成）

- 接口层：`AiAssistantGateway`/`AiCapability`/取消/错误模型/`NoopAiProvider`/本地模板（PLAN_458）
- 真实 provider：`OpenAiCompatibleProvider`（PLAN_470，默认关闭、最小上下文、错误分类）
- DI 接线：`AppDependencies.aiAssistantGateway`（PLAN_471，默认 enabled=false，key 走 secure storage slot）
- **未处理**：设置页授权 UI（需用户决策，涉及隐私凭据）。

### 阶段 6：整体验收与文档闭环（6/6 完成）

- 测试全绿、analyze、i18n 专项、模块文档（PLAN_463/464）、必要 ADR（ADR_473）、真机限制与未处理项记录（本记录）。

## 三、剩余项与外部依赖（明确分类）

1. **50k 真实词库样本**（阶段 0）：本地/远程最大 15k，需另行获取。
2. **真机/窄屏环境**（阶段 0 真机型号、阶段 4 真机检查/回归、性能真机验收）：SOP 已备（PLAN_477），桌面基线已备（PLAN_476），待真机执行。
3. **真实迁移实施**（阶段 1 schema 实施 + 完整真实库验证）：设计/算法/机制验证完整（PLAN_472-475），需 ADR_473 转「已接受」+ 复制真实结构数据库。
4. **AI 设置页授权 UI**（阶段 5）：需用户授权决策（隐私凭据），provider/DI 已就绪（PLAN_470/471）。

## 四、结论边界

- 本记录的所有「性能」数据均为**桌面基线**（PLAN_476），不构成真机性能结论（开发指南第五章）。
- 所有「设计/验证」均为离线/临时库证据（PLAN_472-475），不构成已实施的迁移。
- 学习闭环已面向用户可用（PLAN_467-469）；AI 已具备可接线的真实 provider 与 DI（PLAN_470/471），默认关闭。
