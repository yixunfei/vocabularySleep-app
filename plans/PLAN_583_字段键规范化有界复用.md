# 计划583：字段键规范化有界复用

- 日期：2026-11-06
- 状态：已完成
- 目标：减少完整字段构造中反复执行相同字段键trim/别名查找/正则规范化的成本，保留全部原规则。

真实50k结构核对：50000份entry_json只有rawContent；extension_json均为fields，包含normalized_word/source/source_entry各50000次、pronunciations41895次。字段解析与多次合并重复规范化同一组短key。

1. 冻结当前字段键规则作独立对照；只缓存精确输入String到String，最多128项、单键不超过256 UTF-16单位，超过限制直接计算；正则复用。不缓存可变字段对象，不省略合并轮次。
2. 覆盖全部别名、自定义大小写/中文/Unicode/空白/符号/超长key及缓存清空，再运行既有字段/词条/恢复测试。
3. 真实50k六次完整哈希与阶段数据对照582；若无收益则撤销生产候选，不为微小收益增加状态。有效才继续全量、正式Release及原生验证。
4. 不改UI/catalog/数据库/队列与恢复校验；记录新增/退休key0、性能边界和未完成门禁。

## 执行与验证

- 候选已实现：精确String缓存最多128项、输入超过256单位旁路，三条正则复用；输入字符总量最多32768 UTF-16单位；结果为有限别名或同一短键的规范化值。Unicode小写可能扩展字符，不把结果长度简单等同输入长度；不含Map对象开销。原别名/大小写/中文规则保持，空结果同样可缓存。
- 冻结规则独立保留；全部别名、5000随机Unicode输入及其反序/大写/包裹空白/重复读取、长键与清空覆盖通过。字段/词条/恢复联合34项通过，三文件分析无问题。
- 真实50k六次完整内容SHA一致、源SHA保持；Map路径fromMap中位2531.113→2218.061ms，fields/compact157.676→92.022ms。直接Row仍无明确必要，不改查询路径。当前仅宿主阶段证据，非页面收益。
- 全量测试session39544已exit0：1687通过/17条件跳过，4:17，日志build/learning-583-full.log。已顺序启动无trace原生完整队列，session49988仍活跃，日志build/learning-583-native.log，root见build/learning-583-root.txt。后续先收取该句柄终态并复用580完整队列/帧校验，再正式Release；不要重启活跃句柄或与其他原生构建并发。尚未提交候选，主计划未完成。

- 原生session49988已exit0：Profile82.3秒/流程1:03、2项通过；完整50000ID队列/恢复定义、cursor2、两回执事件、租约0、integrity_check和源SHA独立通过。进入5.027414秒、恢复10.159501秒，相比580恢复9.760384秒未改善，不宣称整体恢复提速。各阶段build/raster零帧超过16.667ms，RSS采样最大610938880字节/进程高水位621494272字节，单次Windows非峰值/跨端验收。
- 正式Release已顺序启动，session14219活跃，日志build/learning-583-release.log。结束后归档、更新changelog和主计划并提交；不重复全量或原生。

## 最终结论

正式Release session14219已exit0，78.7秒；三文件最终格式与diff检查通过。所有本轮句柄结束，未重启/并发构建。保留候选：宿主解码及字段派生收益明确、规则/完整内容/全量/原生一致性验证通过；不把单次原生进入变快归因为本改动，恢复总延迟未下降。生产新增19行/删除4行，仅字段键规范化；i18n新增/退休0，无UI/catalog/AppI18n改动，不重跑审计。产品范围、版本1.0.2+3、schema保持。

证据：[宿主完整内容与耗时](../docs/learning/performance_583/rows.json)、[原生帧及耗时](../docs/learning/performance_583/summary.json)、[独立数据库](../docs/learning/performance_583/independent.json)、[验证与日志SHA](../docs/learning/performance_583/regression.json)。

后续转向PLAN453未完成的非空集合扫描/持续滚动路径；完整50k恢复仍约10秒、安全备份与全内容校验保持，不以继续微优化替代其他待办。真机/IME/TTS/真实AI与用户暂缓迁移兼容仍独立保留。
