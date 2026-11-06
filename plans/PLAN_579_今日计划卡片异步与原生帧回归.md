# 计划579：今日计划卡片异步与原生帧回归

- 日期：2026-11-06
- 状态：已完成
- 目标：卡片build不再同步计算今日计划，使用PLAN578异步入口，保留预览/启动一致性并复测真实50k密集进度页面。

1. 独立加载控制器串行计算、合并刷新；可见性/请求代次阻止旧成功与旧错误发布；隐藏/销毁取消计划中的刷新，不重复开启worker。
2. null表示暂不可用/快照过期，最多每秒重试且仅可见时执行；错误需明确重试。后台/路由遮盖停止刷新，返回/恢复/每分钟更新。
3. 开始按钮异步重检书/日期/revision/队列，加载时禁用，变化只更新预览而不自动开始；成功启动仍传原展示计划。
4. 单元/widget覆盖乱序、刷新合并、null重试、隐藏/销毁、失败恢复、重复点击和启动时变化；适配现有测试的真实异步等待。
5. 运行全量、分析/格式/i18n检查、正式构建；更新密集原生流程使用异步准备并记录原始帧，独立校验100ID队列/源数据不变。Windows证据不替代Android/IME/TTS/真实AI门禁。

不改视觉基线、调度、持久化、配额及文案；使用原processing/error/retry/changed文本，新增/退休key预期0。异步快照复制/传送仍可能产生短阻塞，必须测帧后给出边界，不预先承诺全部慢帧清零。

## 实施与验收

- 卡片build只读结果；加载器串行执行、合并刷新、丢弃过期成功/错误，隐藏/销毁停止后续任务。null仅可见时每秒重试，错误需显式重试。开始前异步复核书/日期/revision/队列，变化不自动启动；成功仍传原展示计划。
- 17项loader/卡片测试通过；真实hub两项通过；最终全量1686通过/16条件跳过，4:13，exit0。七个Dart文件分组分析无问题，最终格式零变化。
- 首次全量1684通过/16跳过/2个hub失败（4:44）：旧测试未等待真实异步UI，并在卸载后仅等待真实事件循环而未推进fake时钟，导致writer close回调停留。阶段诊断确认页面/队列/初始保存已完成。测试改为有截止的实际条件等待，close必须明确完成且无错误；生产FIFO/退出/租约逻辑未改。初次专项假定零延迟Timer会由无时长pump执行，也已修正。临时DIAG已移除，失败日志保留。
- 原生Profile构建124.5秒/运行1:36、exit0；31次async计划全部100ID一致，真实按钮启动、cursor0/status paused、零回执/事件/租约。独立只读脚本验证50000词和50000合成进度保持、queue/definition一致、integrity ok、源JSON SHA不变。
- 25次测量返回886帧：build p50 0.104ms/p95 0.493ms/max6.502ms，raster max3.328ms，两者均0帧超过16.667ms。对照PLAN576每次返回1个慢帧、build p95 360.385ms，支持本Windows密集场景已移除同步布局阻塞。
- async准备端到端p50 506.537ms/p95 584.208ms；返回阶段p50 599.126ms，含400ms动画。耗时比旧同步函数更长，不能视为CPU减少；原生帧结果不替代Android/IME/TTS/堆峰值或所有场景验收。
- i18n新增/退休0；placeholder missing/mismatch/params均0，维护fatal均0，3520潜在未引用/417旧source/15既有退休ready按边界保留。旧helper与catalog插值扫描零匹配；不执行历史瘦身。PROJECT_DOMAIN产品范围/版本1.0.2+3/schema保持。

证据：[原生](../docs/learning/performance_579/native.json)、[帧汇总](../docs/learning/performance_579/summary.json)、[独立核验](../docs/learning/performance_579/independent.json)。

## 收口

- 正式Release79.5秒、exit0；七文件格式与diff检查通过。全量、Profile、Release按顺序运行。
- [验证及日志SHA](../docs/learning/performance_579/regression.json)记录失败/最终通过和i18n边界；changelog先于PLAN453更新，主计划保持进行中。下一步复核其他首屏/完整会话/持续帧成本及跨端门禁。
