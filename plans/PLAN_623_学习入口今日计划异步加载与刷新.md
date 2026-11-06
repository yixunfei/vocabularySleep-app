# 计划623：学习入口今日计划异步加载与刷新

- 日期：2026-11-06
- 状态：已完成
- 背景：622真实50k学习首页49帧14慢build，25次同步today.plan均在build内。

## 实施与约束
1. StudyPracticeEntry保留现有布局/文案/入口行为；provider和practiceRevision监听外层，内部Stateful展示使用已有LearningTodayPlanLoader/learningTodayPlanAsync，避免loader通知反过来不断触发新读。
2. 词书/loaded/version/busy/import/目标/进度变化使结果失效；分钟定时、应用恢复与路由可见性刷新。隐藏不发新读取，过期/离开后的异步结果丢弃。
3. Widget正负例验证不用同步API、异步摘要、进行中失效、错误与重试、词书及revision、隐藏/恢复、分钟刷新、卸载晚回包；既有真实AppState计划/首页窄屏/入口回归保持。
4. 真实50k同622条件复测首屏和帧，原生trace确认同步today.plan不再出现在学习build；如仍慢如实记录。目标/全量测试、分析/格式、i18n审计维护扫描，正式Windows/Android构建核验。
5. 不引入业务计划结果缓存、不改题目队列/授权/业务数据；新增退休key预计0。先changelog后453，更新指南并提交；手机/峰值/暂停迁移继续保留。

## 验证结果
- [完整证据](../docs/learning/performance_623/README.md)：学习/练习各25次p95 69.875/68.260ms，慢build/raster均0，全部<300ms；学习就绪比622略慢，构建预算改善。
- 新增8项、41早期联合、全量1796通过/22跳过（5:00），3文件分析/格式；原生84.2秒/0:49两项、正式Windows80.2秒/Android41秒及入口/版本/ELF/catalog/备份检查通过。
- 旧实现同步调用反例失败；本轮初次原生34样本超时保留，启动settings错误已修复，超时因果未独立确认。测试夹具API/等待问题失败亦保留。
- i18n新增0/退休0；audit_i18n_placeholders.js零错误（16479/1075），maintain_i18n_catalog.js --limit 20 fatal0，未引用3520/陈旧source417/退休15保留；旧helper与catalog插值扫描无匹配。
- 指南与changelog已同步；无范围/schema/版本变化。未做真机、峰值或暂停迁移；不重复616完整恢复测试，不把本轮首页结果代替整书恢复成本。
