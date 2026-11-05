# 计划531：遮挡期间今日计划派生抑制

- 日期：2026-11-05
- 状态：已完成
- 主线：PLAN_453，承接50k计划卡181次重建证据。

## 步骤
1. 用真实Navigator覆盖/返回页面，验证TickerMode可见性与计划读取次数。
2. 仅在TickerMode禁用期间保留已显示计划，避免无用查询；恢复时重新派生，可见刷新与开始前校验保持。
3. 验证隐藏期间提交、返回、首次隐藏、错误恢复等边界，执行目标分析/测试及50k原生追踪。
4. 更新changelog、主计划和证据后提交。

## 边界
不改变答案事务、调度、配额、跨日时间规则、文案或路由行为。隐藏快照仅用于不可交互的旧页面；不能当作全局计划缓存或替代开始前验证。真机/TTS/完整搜索仍独立待验。

## 当前实现与验证

计划卡通过TickerMode继承依赖判断Navigator完全遮挡，隐藏期间只保留上次显示计划，恢复时重新读取；可见周期刷新及开始前校验未改。两项新测试在原实现均失败，修复后与既有测试合计12项通过。覆盖真实Navigator覆盖/返回、隐藏修订变化、开始读取最新版本、首次隐藏及错误恢复。

修改前日志build/learning-531-before.log，目标通过日志build/learning-531-target.log。原生真实50k追踪正在运行，exec会话85827，日志build/learning-531-trace.log，根目录指针build/learning-531-trace-root.txt；须轮询同句柄并核对结果，尚未验收/提交。下一步原生证据、适当回归及i18n整理后更新changelog/主计划。

分析52512已结束：两条info（TickerMode.of弃用，改为TickerMode.valuesOf(context).enabled；测试WordEntry加const）。待85827原生结束后改，避免构建中改动源码，然后重跑目标测试/分析。

## 原生证据与采样修正

85827已成功结束，快速作答场景查询179次、卡片183次，查询p95 1.788ms、卡片8.728ms；与历史181次相比收益不足，不据此宣称优化有效。现有采样在按钮启用后立即作答，未等待入场动画结束。

新增可选PROFILE_SETTLE_FLASHCARD_ROUTE=1，闪卡进入计时结束后等400ms，并断言背后计划卡TickerMode已禁用，再开始答题计时；输出记录settledFlashcardRoute，默认快速场景不变。新场景必须单独做旧实现对照，不能与旧快速数据混用。正在运行exec87160，日志build/learning-531-settled.log，指针build/learning-531-settled-root.txt。

两处lint已修正：TickerMode.valuesOf(context).enabled及测试const。最终12项目标测试通过、两文件分析无问题。i18n审计16478 key/1075占位key、缺失/不匹配/params0；维护3520未引用/417旧source/15 ready，fatal0。尚待旧helper/插值扫描、原生新场景对照和适当回归；未提交。

settled优化版87160已成功结束：查询121次、卡片241次，查询p95 1.616ms、下一题70.011ms。不能用卡片构建次数宣称优化；需同场景基线。基线exec40709正在运行，日志build/learning-531-baseline.log、指针build/learning-531-baseline-root.txt。期间计划卡源码临时恢复HEAD；命令finally会从build/learning-531-card-optimized.dart逐字节还原，结束后须核对，勿在运行中修改该源码。旧helper/catalog插值扫描均0，证据build/learning-531-scans.json。

## 最终结果

40709基线成功，源码已逐字节恢复优化版。同等待场景查询181→121、卡片累计1264.723→846.304ms，下一题p95 83.956→70.011ms；卡片构建181→241，不称减少重建。三组SQLite/trace独立核对通过。最终全量1573通过3 opt-in跳过（4:12、退出0），三文件分析无问题、格式/差异通过。原生Profile验证通过，正式发行构建与真机本切片未重复。报告[可见性评估](../docs/learning/LEARNING_PLAN_VISIBILITY_20261105.md)，证据performance_531。主计划保持进行中，继续其他可见状态计算/加载、完整搜索与TTS等验收。
