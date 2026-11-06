# 计划576：密集今日计划原生页面验证

- 日期：2026-11-06
- 状态：已完成
- 目标：真实50k词库配合隔离库内50000条同日到期合成进度，核验首页AOT计算、返回页面和启动队列。

## 方法与边界

- 仅新标记沙箱写合成progress，不触达真实用户数据库；词库源SHA校验保持。
- Profile真实AppShell/今日计划卡，首次选择加载、31次函数调用（首+5预热+25测量）、30次遮盖/返回（5预热+25测量），记录原始FrameTiming与单调阶段区间。
- 实际点击今日开始，核对100词队列与独立排序参考；零答题，仅保存初始恢复定义，不应产生回执/事件。
- 不开启额外Timeline/CPU采样；阶段按build开始时间归类，保留采样前/间隙帧，不将动画等待当作计算时间，不把函数p95当作交互p95。
- 测试诊断不改生产/UI/catalog；分析/格式、原生运行与独立SQL核验后更新changelog和主计划，不重复全量/Release。

## 结果

- 实际页面显示Review 100 / New 0 / Deferred 49900；31次函数检查顺序、due/fresh/overflow及完成统计一致，实际点击后PracticeSessionPage的100词队列和数据库持久队列/定义一致。
- AOT实际AppState函数首次355.950ms；5预热后25样本p50 355.749ms、p95 363.154ms、最大364.216ms。不同于PLAN575宿主函数约206ms，不用跨构建比值推断退化原因。
- 30次遮盖/返回前5次预热，后25次109个构建帧：p50 0.129ms、p95 360.385ms、最大366.067ms；25帧超过16.667ms，即每次返回均出现1慢帧。raster最大1.150ms、无raster超预算，瓶颈在UI构建路径。代码中卡片build同步调用_readPlan，实测函数与返回构建成本一致，为移出同步布局提供依据。
- 返回阶段p50 409.577ms、p95 417.973ms，包含400ms路由动画等待；等待与计算重叠，不做相减推算。直调31次同步测试工作单列，不能将其帧延迟当用户交互；按buildStart归类保留全部阶段/间隙/采样前帧，278帧回调标签与实际构建阶段不同。
- 下一步：将今日计划准备移出布局同步路径，保持加载/错误反馈、预览与启动队列一致性、scope/revision/日期变化后的重新校验；不能仅用Future/microtask把同一350ms同步工作挪到UI线程下一轮来宣称解决。

## 验证与边界

- Profile80.2秒、运行1:23/driver exit0，三文件analyze No issues found、format不变、diff通过。保留integration_test插件提示。
- 离线脚本核验34个完整阶段、31次函数样本、25个测量返回组与逐帧build/raster差值和回调时序；本轮不抓Timeline，单调时钟使用PLAN572相同SDK验证过的约定，未重复逐帧Animator匹配。
- 独立SQL：50000词及50000合成progress仍timesPlayed/timesCorrect/consecutiveCorrect=2、昨日日期不变；保存队列/定义100ID、cursor0/status paused、回执0/事件0/lease0、integrity=ok、源JSON SHA不变。只改新沙箱，不代表真实用户进度。
- 测试流程含启动/捕获/异常finally清理，单个集成场景编排略超通常100行；重复返回、函数采样、fixture及帧采集已独立，不机械拆分剩余顺序流程。
- 无生产/UI/catalog/AppI18n变更，新增/退休key0，未重跑i18n/全量/Release；范围/版本保持。Changelog先更新，主计划继续，真机/IME/TTS/真实AI与旧迁移暂缓保持。

命令：独立标记沙箱，PROFILE_DATASET=real50k、REAL_50K_SOURCE既有样本、RUN_DENSE_TODAY_PROFILE=1、CARGO_BUILD_JOBS=2，`flutter drive -d windows --profile --no-pub --driver integration_test/support/learning_profile_driver.dart --target integration_test/learning_dense_today_page_profile_test.dart`；`python docs/learning/performance_576/summarize_page.py <root>`；三个新增integration文件analyze/format。

证据：[页面摘要](../docs/learning/performance_576/summary.json)、[原始采样](../docs/learning/performance_576/native.json)、[独立SQL](../docs/learning/performance_576/independent.json)、[验证](../docs/learning/performance_576/regression.json)。
