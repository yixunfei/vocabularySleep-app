# 计划572：完整练习帧时间归因

- 日期：2026-11-06
- 状态：已完成
- 目标：厘清完整50k进入/续练慢帧，避免使用回调送达阶段推断构建发生阶段。

## 范围

1. 只扩展integration_test采样：记录Timeline时钟阶段边界、采样开始点、FrameTiming原始build/raster时间与frameNumber、回调时间。
2. 新标记沙箱运行真实50k Profile和endless完整Timeline；验证时钟范围与帧事件对齐，识别采样开始前的延迟帧、边界帧和各阶段内部帧。
3. 汇总慢帧对应的框架布局/绘制/GC事件，不将inclusive重叠耗时相加，不宣称仅凭重叠即确定根因。
4. 全部队列/两回执/事件/SQLite/源SHA独立验证；分析/格式及追踪完整性验证。诊断测试无生产/UI/catalog改动，不重跑全量和Release。

风险：Timeline采样有额外开销，时间戳需用事件匹配检查，不把单次Windows结果当作p95/真机；完整原始trace仅保留本机沙箱，仓库存摘要。现有无追踪PLAN571事实不覆盖或重写。

## 时间对齐与结果

- 本机Flutter3.44.1的`FrameTiming`文档规定原始epoch非DateTime；Dart Timeline.now使用VM嵌入单调时钟。最终使用Timeline内Animator::BeginFrame的frame_number与FrameTiming.frameNumber精确匹配，1233帧最大差2us/p95 1us，逐帧校验build/raster差值和回调先后。
- 初始最近Dart Frame启发式断言被5229us偏差拒绝；原始事件表明Animator已开始、GC先于Dart Frame运行，故改为精确引擎帧编号匹配，没有放宽阈值掩盖偏差。初始日志保留。
- 27帧回调标签与按构建开始时间的阶段不同。采样前2帧，其中帧2576 build20.199ms、raster16.456ms发生在captureStart前；送达标签却是enterFullQueue。同线程重叠BUILD16.858ms、LAYOUT16.418ms、today.plan8.492ms、IncrementalMark5.140ms等；这些嵌套/重叠不可相加，不能仅凭重叠确定唯一根因。
- 进入阶段388帧最大build13.092ms/raster16.101ms；续练717帧最大build9.250ms/raster1.150ms；本次阶段内无build>16.667ms。保留采样前慢帧，不将其排除后声称整应用无慢帧。PLAN571没有这些原始戳，历史4个慢帧归因不可重建，保持历史事实。
- 下一步优先复核首页首次布局/今日计划与GC重叠、扩大持续交互帧证据；不据本次追踪临时重构PracticeSessionPage。

## 验证

- 初始analysis/build因缺dart:ui FramePhase导入exit1，未启动页面；补导入后单文件analyze无问题、format不变、diff检查通过。
- Profile92.1秒，实际1:03/driver exit0；endless Timeline365345事件，全部6页面阶段、read/register/commit/backup预期跨度完整，完整性解析exit0。保留integration_test插件提示。
- 全部50000队列/定义ID、cursor2、两回执/事件、integrity=ok/租约0及源JSON SHA独立通过。
- Python两项测试覆盖延迟送达/边界与多线程嵌套span；真实分析严格逐帧ID/时钟匹配。仅测试诊断，不跑全量/Release；生产与版本/范围不变。i18n新增/退休0，不触达catalog/AppI18n/文案，审计未重跑。

命令：新标记沙箱及真实JSON变量，`flutter drive -d windows --profile --no-pub --endless-trace-buffer --dart-define=LEARNING_PERFORMANCE_TRACE=true --driver integration_test/support/learning_trace_driver.dart --target integration_test/learning_full_queue_profile_test.dart`；`python docs/learning/performance_564/summarize_trace.py <root>`；`python docs/learning/performance_572/analyze_frames.py <root>`；`python -B -m unittest discover -s docs/learning/performance_572 -p test_analyze_frames.py`；`flutter analyze --no-pub integration_test/learning_full_queue_profile_test.dart`，同文件format检查。

证据：[帧归因](../docs/learning/performance_572/frames.json)、[完整trace摘要](../docs/learning/performance_572/trace-summary.json)、[独立SQL](../docs/learning/performance_572/independent.json)、[验证与失败日志哈希](../docs/learning/performance_572/regression.json)。原始trace留标记沙箱，原始frame报告入native.json便于后续复核。Changelog先更新，PLAN453仍进行中；真机/IME/TTS/真实AI与旧迁移暂缓保持。
