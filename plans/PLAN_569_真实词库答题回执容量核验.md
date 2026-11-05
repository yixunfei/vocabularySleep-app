# 计划 569：真实词库答题回执容量核验

- 日期：2026-11-06
- 状态：已完成
- 目标：核验真实50k全部词条通过实际提交/恢复模型，避免将前两题页面成功泛化为全部词条可提交。

## 步骤与边界

1. 只读既有真实50k源库，逐词使用完整WordEntry解码与实际PracticeSessionSubmission序列化。
2. 遍历三种已解析题型、记住/未记住，携带页面偏好与全部合法错因；使用PracticeRecoveredAnswer验证回执，记录UTF-8字节分布与最大词条ID。
3. 检查源库SHA不变，执行专项/默认跳过、分析与格式；仅测试与文档，不改生产容量、schema或文案。

不证明任意导入词库、自由文本、真实AI建议或所有偏好排列均能提交；不替代SQLite逐题提交、真机和持续帧验收。i18n新增/退休0，不重跑未触达的catalog审计。

## 验证结果

- 全部50000词条、三题型×两答题结果，300000份提交及恢复模型通过；携带全部合法错因与accepted建议、默认偏好和实际题型。最大6090 bytes（ID44879），p95 1091、中位733、最小597，均低于16384 bytes。
- 源库SHA仍为f37618fd790c43451d880590836ceab3f8510719a2a2669b17de3db2ecaacdc5；未更改生产限制。
- `REAL_50K_DATABASE=<既有只读源库> RECEIPT_AUDIT_REPORT=build/learning-569-receipts.json flutter test --no-pub test/practice_receipt_real50k_test.dart`：1通过，15秒，exit0；无环境变量时1条件跳过，exit0。
- `flutter analyze --no-pub test/practice_receipt_real50k_test.dart`：No issues found，exit0；格式/差异检查通过。仅审计测试，无生产改动，不重复全量/构建。
- [容量证据](../docs/learning/performance_569/receipts.json)、[验证摘要](../docs/learning/performance_569/regression.json)。Changelog先更新，主计划继续进行；下一步继续会话准备/内存与完整性能门禁，不为此数据集提高容量上限。
