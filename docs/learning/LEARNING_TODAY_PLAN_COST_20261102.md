# 今日计划计算成本优化（PLAN_528）

2026-11-02，固定ECDICT真实50k样本，Windows原生Profile。此报告只确认今日计划计算成本下降，不将桌面结果视作Android真机验收。

## 改动与行为边界

AppState增加默认关闭、Release关闭的`learning.today.counts`与`learning.today.plan`分段。调度器只保留配额内的新词，今日计划按需跳过未使用的七日预测，过滤范围改为惰性遍历；进度与当日事件稀疏时只遍历这些ID，密集时保留原范围遍历。仍逐次实时派生，无跨日缓存、schema迁移或答案写入改动。其他调用默认仍获得完整七日预测。

保留重复ID最后值/首次位置、无效ID排除、当日唯一词完成数、新词/复习配额、词书范围不匹配、到期排序和不可修改队列。独立冻结a006f4d旧算法作为测试oracle，600组固定随机输入比较稀疏/密集、UTC记录、重复词、配额与外部词ID；另验证惰性范围遍历次数及默认七日结果。测试专用参考实现不进入运行时代码。

## 同入口前后采样

两组均沿用PLAN_527纠正后的入口，`selectionChangedByHarness=false`，各30轮、前5轮预热、60回执。以下分段统计包含181次计划派生，单位ms，均为p95：

| 指标 | before | after |
| --- | ---: | ---: |
| 今日已答SQL | 6.739 | 6.900 |
| 今日计划派生 | 10.036 | 6.566 |
| PracticeTodayPlanCard构建 | 15.788 | 12.948 |
| 下一题交互（25样本） | 84.162 | 83.259 |
| 全阶段帧构建 | 19.839 | 21.222 |

计划派生p95下降约34.6%，卡片构建p95下降约18.0%；181次重建未减少。SQL未修改，整页帧p95没有改善，不能声称全页达标。宿主非独占、每组单次运行，帧统计含导航/预热/settle，嵌套trace不能相加为独占CPU时间。剩余SQL、其他页面构建及加载成本仍需分别归因。

无追踪第三组同样30轮通过：下一题p95 76.607ms、全阶段帧构建p95 18.779ms，加载等待1.129241秒。日志出现少量引擎frame time clamping提示，保留原始记录；结果并非无异常计时或无慢帧证明。

## 证据与复现

前后页面JSON、trace摘要及原始trace路径/字节/SHA256见[performance_528](performance_528/verification.json)。完整trace保留build隔离目录，指针`build/learning-528-{before,after}-root.txt`。解析器核验60次提交、30轮和1次备份且无未结束learning片段；引擎采集边界事件不冒称全部闭合。

复现使用PLAN_525的real50k环境变量、独立标记目录，以及`flutter drive --no-pub -d windows --profile --endless-trace-buffer --dart-define=LEARNING_PERFORMANCE_TRACE=true --target integration_test/learning_page_profile_test.dart --driver integration_test/support/learning_trace_driver.dart`。无追踪改用`learning_profile_driver.dart`并去掉追踪选项。三组独立只读SQLite检查50,000词/唯一词、60回执、空outbox/lease及integrity=ok。

## 验证进度

默认与开启追踪各34项针对性测试通过，含真实SQLite目标流程。全量1540项通过/3 opt-in跳过（4:17、退出0）；五文件分析0 error/warning、5条既有AppState info，格式0 changed与差异通过。Windows Release124.0秒、正式入口ARM64目标Android Debug28.8秒及[包核对](performance_528/android-build-verification.json)通过；二者在最后纯括号lint修正前完成，最终代码再经分析和追踪测试，行为不变。完整[回归记录](performance_528/regression-evidence.json)与[i18n扫描](performance_528/i18n-scans.json)已保存。16478 key/1075占位key审计通过；维护3520潜在未引用、417旧source、15 ready，fatal0/blocked0。i18n新增/退休0，无UI文案改动；不清理历史key。AppState既有超大文件仅增加必要计时包装，无产品范围或1.0.2+3版本变更。旧迁移兼容暂缓，完整搜索/TTS、真机与真实AI服务继续独立待验。

原生逐帧JSON/trace摘要为机器证据，保留完整帧而不按源码行数限制拆分；源码增量保持职责边界。
