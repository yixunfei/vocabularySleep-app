# 计划499：原生练习页面性能与生命周期验收

- 创建日期：2026-10-31
- 状态：已完成（Windows页面采样子项；G1/H1整体继续）
- 主线：[PLAN_453](PLAN_453_学习与练习深入优化执行计划.md)、484-G1

## 实施
1. 复用原生进程测试隔离协议，真实15k导入、生产main/AppShell/AppState及真实练习页面。
2. 5轮预热后25轮页面进入、确认至下一题可交互、完成返回；收集FrameTiming和RSS，GC后检查页面State/worker残留，不把对象计数当完整堆泄漏证明。
3. 发现问题先复现再修复；不降低备份/所有权/持久化安全要求。运行原生集成、分析及相称回归。
4. 更新changelog、报告、当前入口并本地提交。

## 边界
仅操作标记隔离目录；拒绝覆盖已有库，禁外网、不访问真实凭据。Windows Debug与设备Profile分开。页面进入采用Navigator驱动真实路由，答题点击真实按钮，不把它描述为完整首页入口点击。无UI设计变更；i18n预计新增/退休0，保留历史债务。Android/50k/语音硬件独立待验。

## 结果
- [完整报告与重现命令](../docs/learning/LEARNING_NATIVE_PAGE_BASELINE_20261031.md)：真实应用Debug/Windows Profile均完成30轮页面流程、60回执/30历史和数据库完整性核对。
- Debug初始及5/15/25/30轮、关闭后的页面State GC计数均0；一个复用worker关闭后0。Profile下一题p95 99.482ms，frame build p95 16.372ms/max75.769ms，不宣称稳定达标。
- 初次失败是Finder缓存引用链与VM getInstances取样污染；提取单轮函数后验证，不放宽零残留断言。初轮框架错误处理器冲突及Profile安装DLL权限问题的处理与证据见报告，失败不计成功。
- 最终`dart analyze`三个文件无问题；格式0 changed。Debug构建60.7秒/用例54秒，Profile成功重试构建17.4秒/用例约39秒；两个实际测试分别通过，退出0。Windows native plugin未检测告警保留，driver与JSON/SQLite证据同时验证。
- 没有应用运行时改动，不运行无关全量回归或发布构建；不把旧1290结果算成本轮。已检查PROJECT_DOMAIN，产品范围/版本不变。i18n新增/退休0，未触达文案。
- 测试主闭包约130行保留共享资源try/finally；单轮交互独立函数，避免Finder生命周期污染堆观察，不为行数机械拆分资源所有权。

## 下一步
G1冷启动备份/worker/事务/发布分段及Profile慢帧归因；首页入口、搜索呈现、TTS/其他题型及完整堆稳定性仍待。H1跨端/窄屏最终门槛、Android、50k真实样本、应用DELETE、语音硬件独立保留。PLAN_453为唯一当前进度入口。

## 文档验收
66个本地文档链接存在；Debug/Profile JSON身份、60回执/30历史/25采样数核对通过；格式0 changed，`git diff --check`通过。原有未跟踪资料保持原样，不推送发布。
