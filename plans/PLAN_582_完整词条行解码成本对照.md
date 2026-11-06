# 计划582：完整词条行解码成本对照

- 日期：2026-11-06
- 状态：已完成（诊断切片）
- 目标：核对当前100ID批量完整读取中SQL、行复制、fromMap与字段解析成本，比较直接SQLite Row与复制Map，避免按假设优化。

1. 只读真实50k源库，保持生产全字段投影与100ID批次；阶段使用Stopwatch分段累计，不含断言时间。
2. 三轮交替直接Row/复制Map，均逐词fromMap后立即fields/compact，所有完整内容SHA与既有冻结值一致；源SHA前后保持。
3. 若直接Row有稳定明显收益，再实施局部生产修改并补回归；否则记录不采用，依据最大成本选择后续方向。
4. 不变更恢复校验、SQL schema、UI、i18n或安全备份，不把宿主微基准称为页面收益。读取源库不写不清理。

## 结果

- 六次真实50k全字段内容SHA均为既有冻结值5e2103c88123702583fcb6eb78012ac493506d0fa341b716b90b8810df7dbffa；源库SHA f37618fd790c43451d880590836ceab3f8510719a2a2669b17de3db2ecaacdc5前后保持。源库只读、每批100ID、无字段fallback的夹具条件显式断言。
- 复制Map的三样本中位：SQL369.113ms、行复制36.719ms、fromMap2531.113ms、fields/compact157.676ms；直接Row：SQL385.026ms、fromMap2515.002ms、fields/compact156.381ms。各阶段中位不可相加视为真实页面中位，逐词Stopwatch有开销。
- **保持生产路径不变**：直接Row没有足够明显稳定的收益，复制成本占比小；下一步优先JSON解码和字段构造，不能据此减少完整字段或跳过校验。此前首次Map.from近似已替换为生产逐列复制并重新跑完，初始日志保留。
- 设置REAL_50K_DATABASE与FULL_WORD_ROW_REPORT，`flutter test --no-pub test/full_word_row_profile_real50k_test.dart`：1项33秒通过/exit0；默认1条件跳过/exit0。单文件analyze无问题/exit0，format与diff检查通过。
- 仅新增opt-in诊断测试，未改生产/UI/catalog/AppI18n，新增/退休key0、不重跑i18n/全量/Release，沿用579生产验证。产品范围/版本不变。单次宿主交替样本不替代页面/AOT/真机验收，主计划继续。

证据：[原始样本](../docs/learning/performance_582/rows.json)、[中位与验证](../docs/learning/performance_582/regression.json)。
