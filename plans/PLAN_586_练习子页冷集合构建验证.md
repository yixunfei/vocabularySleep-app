# 计划586：练习子页冷集合构建验证

- 日期：2026-11-06
- 状态：已完成（诊断切片；阻塞待修）
- 目标：补齐584/585未覆盖的freePractice子页冷集合分组build，基于真实50k三收藏定位同步派生对首帧的影响。

1. 扩充既有隔离原生目标：每次重新加载原词书，在任何直接集合getter之前点击真实practice-free-entry；确认freePractice页面实际存在、首次构建后匹配ID正确，再退出。重复六次，每次都因新scope/version失效集合缓存。
2. 原始buildStart划分cold_subpage阶段，保留帧间隔、build/raster和包含动画等待的墙钟，不把首次路由耗时当纯CPU或操作p95。
3. 独立原词书50000/三收藏副本/匹配ID/SQL完整性/源SHA；只诊断，无生产改动，不重复585全量/Release。
4. 如确认同步阻塞，下一步针对该实际消费者准备异步读取与过期保护，不能通过预热测试掩盖问题。

i18n新增/退休0；外部门禁及暂缓项保持。

## 结果

- 六次真实freePractice路由打开共220帧，每次恰有一个build>16.667ms：166498、165361、167255、164069、166504、167425us；首次raster31.939ms，后五次最大0.751–0.829ms。阶段墙钟594.709–604.726ms含400ms等待，不能相减当CPU；buildStart最大间隔178.532ms。
- 每次同书选择均走清空旧scope→重新加载，集合version失效；测试在冷打开前不读取practiceFavoriteEntries/practiceTaskEntries，真实点击practice-free-entry，确认PracticePage.freePractice存在后才断言集合。普通首页getter预热测试不能替代此结果。
- 独立SQL验证50000源词、三个收藏副本、[1,25001,50000]匹配、integrity_check与源SHA通过；原生Profile77.4秒、流程0:51、2项通过、session29619已exit0。单文件分析无问题，最终format/diff通过。
- 仅集成诊断改动，无生产代码，不重复585全量/Release；i18n新增/退休0，无相关改动不重跑审计。范围/schema/版本不变，原始帧包含慢帧完整保留。

## 后续

同步集合匹配仍在freePractice的_PracticeWordBuckets.build路径；该场景稳定约166ms构建阻塞已实证。下一步将集合准备移出同步Widget构建，保留task/favorite语义、顺序/重复/范围和缓存失效；异步输入快照、读库错误、scope/加载代次/集合身份/版本/可见性与过期结果必须校验。不能仅延后到主线程下一轮执行，也不能通过提前读取getter预热回归掩盖问题。这里只定位路径和现象，没有额外Timeline证明独占CPU归因；其他派生与密集历史独立保留。

证据：[原始](../docs/learning/performance_586/native.json)、[阶段与SQL](../docs/learning/performance_586/summary.json)、[命令日志SHA](../docs/learning/performance_586/regression.json)。命令为新标记root/真实JSON/RUN_COLLECTION_PAGE_PROFILE=1/RUN_COLLECTION_COLD_SUBPAGE=1，既有collection Profile目标与driver；独立`summarize_cold.py <root> <source>`。本单次Windows六轮不替代操作p95、设备、IME/TTS/真实AI及主计划整体门禁。
