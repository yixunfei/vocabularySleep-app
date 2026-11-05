# 计划559：恢复词条等价字段驻留收敛

- 日期：2026-11-06
- 状态：已完成（本切片；PLAN_453整体仍进行中）
- 目标：仅当完整派生fields与原字段逐成员完全等价时，恢复词条只保留派生字段表示，并标明可直接使用，避免同时驻留原字段和Expando派生副本及接收端再派生。
- 保守条件：rawFieldsJson必须为空；key/label、String或String列表值、style四项、tags/media逐项完全相等。多层转义、重复key/legacy覆盖或任何不等价输入继续原路径，不简化字段。
- 风险：copyWith使用原字段而不是getter，不能无条件物化，否则会改变多轮清洗结果；用冻结原对象的完整字段/显示/序列化及copyWith对照验证。此方法仅用于DB读取创建的恢复快照，仍遵守WordEntry不可变使用约定。
- 验证：边界/随机对照、既有数据库/恢复/模型、真实50k完整内容SHA（554以来词条解码未变）、同558实际页面/独立SQL/源SHA、全量/分析/Release。
- 边界：不改schema/i18n/canonical/旧owner；内存和耗时收益须实测。

## 实施与阶段结果

- WordEntry新增私有已解析字段存储状态；仅逐成员完全相等且无rawFieldsJson的DB快照可compact，持有一份派生fields并直接读取。copyWith仍走普通构造，输入字段值与旧原字段完全一致；不等价时返回原对象。
- 独立word_field_equivalence按key/label、String/String列表、style四项、tags、media全部成员和顺序比较；不做清洗或近似比较。新对象复制字段列表，不依赖原词条Expando跨isolate。
- 59联合回归通过；最终3专项含2000组原始/已解析混合输入及copyWith对照，同时断言确实覆盖压缩与回退两类；保留rawFieldsJson、转义及legacy覆盖。实际worker富字段/恢复异常回归在联合中通过。
- 真实50k全部字段与未压缩解码对象相等，SHA为`5e2103c88123702583fcb6eb78012ac493506d0fa341b716b90b8810df7dbffa`，与554旧实现一致，源库不变。此前WordEntry最后变更为554，历史摘要作内容oracle，不当本轮重新采集耗时基线。
- 同558实际页面Profile构建83.6秒、运行1:28/exit0；RSS采样最大678555648→631402496 bytes，进程高水位710610944→641359872 bytes。684样本/最大间隔52426µs；仅单次桌面观察，不是精确堆峰值/泄漏证据。
- 进入5686432→6535370µs、续练21368765→22088757µs，无速度收益；2479帧最大构建15663µs、0帧>16667µs，光栅最大17107µs。全部50000题位/ID/定义ID、两回执/事件、cursor2/paused、SQL完整性/租约/源SHA独立通过。
- 4文件最终分析0 error/warning及2既有prefer_initializing_formals info（exit1）；新增括号info修正，运行后仅该风格改动。Windows Release106.1秒通过；全量1660通过/10条件跳过（4:19，exit0），4文件最终格式通过。
- i18n新增0/退休0，无catalog/AppI18n/文案改动，未重跑审计；PROJECT_DOMAIN范围/1.0.2+3不变，schema/canonical/旧owner边界不变。
- 下一步优先剩余完整解码CPU：只读抽样1000行显示entry_json仅rawContent、extension_json存fields，未发现两个字段列表重复，不能按“重复解码同一字段列表”臆测优化。继续检查多轮文本清洗，并以冻结行为和真实50k等价保护；约22秒与约602MiB采样峰值仍未达标。
