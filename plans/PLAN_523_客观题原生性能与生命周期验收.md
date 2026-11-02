# 计划523：客观题原生性能与生命周期验收

- 日期：2026-11-02
- 状态：已完成（Windows客观题基线子项）
- 上游：PLAN_453、PLAN_484 G1

## 目标与步骤
1. 扩展真实15k页面采样，分别验证释义选择、拼写的判断反馈与确认至下一题可交互；不把闪卡降级当作客观题成功。
2. 每种题型30轮（5预热/25采样），使用至少3个不同释义的真实词条；核对回执题型、客观正确性、历史、lease/outbox及完整性。
3. Windows原生Debug定向GC/worker观察与Profile时延/帧分别运行，记录失败与测量限制；先复现再决定是否修生产代码。
4. 更新changelog、报告和主计划，验证相称检查并本地提交。

## 边界
仅测试隔离库、凭据与网络；保留用户文件和原生缓存。不引入运行时文案、UI设计或算法改动。三词客观题与历史两词闪卡不是同条件优化前后对比。平台Profile/Debug、RSS/GC对象、判断/持久提交各自记账，不宣称真机、TTS硬件或全堆无泄漏。i18n新增/退休0，产品范围/版本保持。

## 诊断过程（当时未验收）
- 选择题Debug原生30轮通过：90回执、30历史，六次GC页面State均0、worker关闭后0；初次构建59.7秒/测试65秒。日志build/learning-523-choice-debug.log。
- 拼写前两次均完整提交90条但最终GC断言失败：第一引用链经过IntegrationTestWidgetsFlutterBinding.focusedEditable；清除已断言unmounted的测试引用后，第二引用链为Flutter TextInput._lastConnection。两次均中途与最终1个State，不随30轮累积。紧凑引用链保存在docs/learning/performance_523，原始JSON/库/日志保留，不计成功。
- 接替独立无Widget/context的输入客户端后GC降为0；初次探针缺Windows viewId出现PlatformException，仍判失败。已传入tester.view.viewId，下一完整重跑使用spelling-debug-verified；保持接替前原始1个缓存观察，不能描述为自然退出零保留。
- 当时等待Debug、两种Profile及最终分析；随后完成，结果见下方最终验收。生产源码未修改。

## 最终验收
- 选择/拼写各完成Windows Debug及Profile四次原生30轮，真实15k、每轮3词；每份90回执均为指定题型/objectiveCorrect=true、30历史、lease/outbox空、integrity ok。原生断言与只读SQLite独立复核均通过。
- Profile确认至下一题p95：选择77.723ms、拼写91.520ms；判断反馈p95分别42.212/47.447ms。不是同条件优化前后对比、物理输入或Android真机结论，完整帧/边界见[报告](../docs/learning/LEARNING_OBJECTIVE_PAGE_BASELINE_20261102.md)。
- 选择Debug六次GC页面State均0；拼写每次1个框架最后输入连接缓存，明确保留原始观察，最后用独立无Widget/context客户端接替后0；worker关闭后均0。不是自然退出零保留或全堆无泄漏证明。
- 拼写Profile的client=-1 Debug捷径问题已通过注册测试输入通道修正，并断言输入框实际值；允许binding已自动清空，否则须明确unmounted才释放测试引用。此前超时/null断言/探针viewId失败均保留、不计成功。
- 最终Dart目标分析无问题、格式0 changed、差异/本地文档链接及4份JSON/SQLite核对通过。原始日志build/learning-523-choice-{debug,profile}.log及build/learning-523-spelling-{debug,profile}-client.log；数据在docs/learning/performance_523。
- i18n新增/退休0，产品范围/版本不变，无生产修改；Windows Debug/Profile为测试入口，现有Release未改变，不冒充正式发行构建。测量主闭包保留共享try/finally与计时顺序，单轮操作独立函数以避免Finder缓存污染GC，不机械拆分。

## 下一步
同期PLAN_524已取得真实50k并完成导入画像，不再缺样本；继续50k查询/页面及其余首页/搜索/TTS性能。真机/读屏/触控/真实AI服务和应用DELETE边界独立保留，旧迁移兼容暂缓；主计划保持进行中。
