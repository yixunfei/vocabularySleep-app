# 计划548：普通词条文本清洗快速路径

- 日期：2026-11-06
- 状态：已完成（清洗快速路径切片）
- 目标：避免普通词头/释义重复执行无效转义替换与拆行，降低集合及调度同步派生成本。
- 实施：对原清洗函数做保守快速判断；其余输入沿原路径。独立冻结原实现作随机/边界对照，真实50k前后同命令采样。
- 风险：Unicode首尾空白、嵌套转义、NUL及换行规则必须保持；不改变持久身份、文案内容或清洗调用次数。
- 验证：冻结清洗对照、现有字段/身份/状态测试、真实50k集合/调度、全量/分析；保留单次采样和服务层边界。
- 不处理：异步架构、迁移、全局缓存、真实设备/IME/TTS；不能把服务耗时降低当所有帧达标。

## 实施与阶段证据

- 新增一个复用RegExp保守识别NUL/CR/LF/TAB/反斜线/连续空格；均无时只需原有trim。其余仍走原完整算法，未加缓存、未改变嵌套转义的多次处理语义。
- 独立冻结原算法，覆盖全部0–255单字符、Unicode空白及10000组随机拼接，对一次和两次清洗分别核对；联合字段/集合身份/状态/调度36项通过。
- 同源真实50k串行最终2项通过，匹配ID/排序/计数及源库SHA不变。集合单次375.659→209.531ms，历史468.095→230.034ms；同日期调度最终221.859ms（仍读取50000标量词头），独立日期35.783ms。不是p95或严格统计性能保证。
- 首轮两个真实测试并行结果仅作为功能检查，最终用于报告的测试显式`--concurrency=1`，无其他本任务重型进程并行；之后才启动全量/Release。
- 2文件分析无问题、格式无变化、diff检查通过；Windows Release正式main.dart 99.6秒通过。
- 不触达产品文案/catalog/AppI18n，i18n新增0/退休0，未重跑审计；PROJECT_DOMAIN范围/schema/1.0.2+3不变。

- 最终全量`flutter test --no-pub`：1632通过/7条件跳过，4:04，exit0。真实测试：`flutter test --no-pub --concurrency=1 test/collection_matching_real50k_test.dart test/learning_scheduler_real50k_test.dart`；构建：`flutter build windows --release --no-pub --target lib/main.dart`。
- [回归/日志哈希](../docs/learning/performance_548/regression.json)、[变更前](../docs/learning/performance_548/before.json)、[变更后](../docs/learning/performance_548/after.json)、[调度](../docs/learning/performance_548/scheduler.json)。
- 下一步仍需降低未解析历史/集合与同步计划成本，检验完整会话/随机定位、峰值内存与真机；本切片不关闭这些门禁。
