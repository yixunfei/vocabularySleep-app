# 真实50k加载归因与并发请求修复

对应[PLAN_527](../../plans/PLAN_527_真实50k加载与慢帧归因.md)，版本1.0.2+3。以PLAN_524固定真实50k、生产异步导入及新隔离库运行；完整主计划仍进行中。

## 已确认的问题与修改

1. 同一选择代次的两次`loadSelectedWordbook`会发起两次后台读取，靠generation丢弃旧结果。新增回归在原实现明确失败（期望1次，实际2次）；现改为共享未完成请求，并在busy通知前登记，防止同步监听器重入。成功/失败均释放，仅同词书且同generation共享；切书/重选仍允许新请求，旧请求不能清除新请求句柄，dispose/恢复时清除登记。
2. busy同步监听器若切书，旧加载会把selectedWordbook改回去。第二条失败回归为期望词书72、实际71；现在查询开始前再次检查generation/选择/dispose，过期请求直接返回，保留原有查询完成后的检查。
3. 轻量词条解码重复规范化primary_gloss两次。现在仅规范化一次并在meaning/primaryGloss中复用，空值回退及原文本清理规则不变。

增加默认关闭且Release关闭的静态Timeline分段：load、worker_load、sql、decode、progress_cache、publish。沿用既有机制，不记录用户词条、答案或密钥，不把嵌套区间相加。七项新增状态回归覆盖共享、发布一次、失败重试、切书/重选、旧请求完成、新请求继续、dispose、busy重入和busy中切书。

## 采样入口纠正与可比性

第一次时间线显示2次读取/解码、仅1次发布。随后确认采样代码在启动页已自动加载目标书时又显式select同一词书，主动开启新generation。这两次读取不能全部当成产品的“同代次重复请求”，因此没有把时间线2→1直接归因于共享修复。

保留旧采样入口的前/中两组，供比较解码复用的观察值；最终入口只在目标词书确实不同时选择，记录`selectionChangedByHarness`，当前结果为false。此时自动加载和测试方等待共享同一请求，最终带追踪只有1次SQL、解码和发布。共享本身的因果证据来自相同调用序列的失败/通过回归。

| 组别 | 采样入口 | SQL/解码次数 | 单次解码ms | 测试入口等待加载ms |
| --- | --- | ---: | ---: | ---: |
| before | 原入口，重复选择 | 2 | 1510.372 / 1549.223 | 1909.004 |
| after | 原入口，重复选择 | 2 | 879.064 / 883.194 | 1233.628 |
| trace-final | 避免重复选择 | 1 | 772.792 | 1099.198 |
| plain-final | 避免重复选择，无追踪 | 不采分段 | 不采分段 | 1091.044 |

以上加载数据是单次观察，不称为p95；入口等待是初始化完成后等待当前目标加载，不等同冷启动/首帧。trace-final完整load段1099.331ms，包含worker 980.660ms，其中SQL195.299ms、decode772.792ms；publish118.608ms含progress_cache118.603ms。前后宿主非独占，且最终入口发生变化，不把所有差值归因为产品优化。

## 页面与剩余成本

四组各30轮、60回执、30历史；题型flashcard、50k/唯一词、outbox0、lease0及SQLite完整性独立核对见[验证结果](performance_527/verification.json)。最终无追踪下一题p95为80.760ms，帧构建p95为21.000ms；仍有慢帧，未宣称达到无持续掉帧或真机性能要求。

PracticeTodayPlanCard在三份时间线中均重建181次，p95分别17.786/19.890/17.431ms；这是明确保留的下一项。当前不引入未经失效验证的计划缓存、不改变今日队列/排序/配额/跨日逻辑。全量解码和进度缓存也仍有成本，不把约1.1秒当作加载优化的最终目标。

## 证据与复现

- 原生JSON和追踪摘要在[performance_527](performance_527/verification.json)。完整timeline保留各build隔离目录，摘要记录SHA256/大小；原始路径指针为build/learning-527-{before,after,trace-final,plain-final}-root.txt。
- 追踪命令沿用：`flutter drive --no-pub -d windows --profile --endless-trace-buffer --dart-define=LEARNING_PERFORMANCE_TRACE=true --target integration_test/learning_page_profile_test.dart --driver integration_test/support/learning_trace_driver.dart`；无追踪用learning_profile_driver.dart并去掉两个追踪选项。环境变量/标记目录规则见PLAN_525，数据集real50k。
- 三份trace均覆盖60次提交、30轮和1次安全备份。解析器新增拒绝未结束learning片段的检查，两项新增Python回归防止“轮数完整但加载未结束”假通过；引擎采集边界可保留。三份无未结束learning片段，unmatchedEnds为3/9/3，unfinishedAsync为1/4/4，明确不冒称所有引擎事件闭合。
- 原native integration_test插件探测提示保留，以实际driver、结果JSON和独立库核对为证据。两条原实现失败日志分别为build/learning-527-regression-before.log与build/learning-527-reentrant-before.log。

没有schema/版本/产品范围变化，旧迁移兼容继续暂缓。i18n新增/退休0，调用语义不变；AppState既有超大文件只增加必要请求登记和追踪入口，不做无关拆分。Android真机、完整搜索呈现/TTS及真实AI仍独立待验。

## 最终验证

默认联合61项及最终开启追踪7项通过；全量1537项通过、3项opt-in跳过（4:15、退出0），Python70项通过。六文件分析0 error/warning、5条既有构造info，使用--no-fatal-infos明确保留，退出0；格式0 changed与差异检查通过。Windows Release92.4秒、正式入口ARM64目标Android Debug75.4秒及[包核对](performance_527/android-build-verification.json)通过；Debug三ABI边界不变，旧包保留build/recovery-527-before/app-debug-before.apk。

i18n新增/退休0，16478 key/1075占位key审计通过；维护报告3520潜在未引用、417旧source、15 active ready，fatal0/blocked0，未应用清理。旧helper与catalog Dart插值扫描无匹配，结果见[i18n扫描](performance_527/i18n-scans.json)；完整验证计数见[回归记录](performance_527/regression-evidence.json)。本切片完成，计划卡重建及剩余加载成本继续在主计划推进。
