# 计划554：词条已解码字段复用

- 日期：2026-11-06
- 状态：已完成（本切片；PLAN_453仍进行中）
- 目标：减少fromMap读取完整词条时的重复entry_json解码与已解码字段的JSON往返。
- 范围：只在已由jsonDecode得到的字段结构中直接解析；公开fromJsonMap对任意调用输入继续沿用原序列化语义。字段normalize/merge和身份校验保持不变。
- 验证：先记录旧实现真实50k全部完整内容摘要；字段解析对照、现有词条/恢复/数据库测试；新实现阶段画像/完整恢复及源SHA、全量、分析、正式构建。
- 风险：错误JSON和异常字段的fallback不能改变；字段顺序、重复合并及多次清洗语义不能改变。单次耗时不当p95，峰值与真机仍待。
- 边界：无UI/catalog/schema、canonical/旧owner兼容改动。

## 实施与阶段结果

- `parseFieldItemsJson`继续负责JSON输入，已解码入口复用完全相同的字段解析/异常回退；只有fromMap中的entry_json与extension_json使用已解码路径。公开fromJsonMap仍先序列化字段，保留自定义toJson输入行为。
- entry_json每行只解码一次，rawContent恢复和结构化词条共用结果；错误/非Map JSON继续走原legacy字段fallback。未减少normalize/merge次数或更改内容清洗规则。
- 2000组冻结旧解析器对照、异常JSON/raw-only回退、自定义toJson输入及现有测试通过：51联合专项，最终10模型专项。
- 真实50k优化前后完整内容SHA均为`5e2103c88123702583fcb6eb78012ac493506d0fa341b716b90b8810df7dbffa`；所有完整字段与身份及源SHA一致。单次解码12878982→12079226µs，批量hydrate17885028→16803188µs；阶段独立不相加、不当p95。
- 实际worker独立副本注册545241µs、完整重开恢复18884553µs；上轮552为19790299µs（非配对统计基准）。50000身份/顺序/定义、SQL完整性及空租约通过，源库不变。18.9秒仍未达标。
- 4文件格式通过；分析0 error/warning及2既有prefer_initializing_formals info，exit1如实记录；未修改无关构造参数。全量1649通过/10条件跳过（4:12，exit0）；Windows正式入口Release100.6秒通过（exit0）。
- i18n新增0/退休0，无文案/catalog/AppI18n改动，未重跑审计。PROJECT_DOMAIN范围与版本1.0.2+3不变；无schema/format变更。
- 后续：本次仅去重JSON工作，完整字段normalize/merge仍多轮；优先补实际完整队列页面/峰值采样，结合主线程与worker证据决定更大优化。真机/IME/TTS/真实AI门禁和暂缓事项不变。
