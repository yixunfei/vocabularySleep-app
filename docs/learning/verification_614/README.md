# PLAN_614 固定查询投影收口

## 改动及字段契约

当前词库schema由database_service_schema.dart校验，WordEntry完整投影沿用既有11列（id、wordbook_id、word、meaning、entry_uid、primary_gloss、schema_version、sort_index、extension_json、entry_json、source_payload_json）。不把检索用search_*文本带入导出/合并/upsert/编辑/恢复映射；动态word_fields读取与原有消费者保持。当前schema不包含旧examples/raw_content等列，legacyDb导入保留原路径，不做迁移。

- wordbooks目录同步：id/path/name/metadata_json/word_count；导入更新：id/schema_version/metadata_json。
- progress导出：WordMemoryProgress.fromMap全部十字段；ORDER BY word_id/id保持。
- 练习租约只判断存在（SELECT 1 LIMIT 1），会话身份只读queue_json/title，每日统计只读sessions/reviewed/remembered，outbox读session_id/question_index/entry_json；事务与提交条件不变。
- 剩余星号查询：legacyDb旧格式导入两处、非本模块todos/notes/timer/ambient四处。不能表述为全仓零SELECT *，原组合要求继续保留范围限制。

## 证据

- 数据库导入/导出/备份/恢复、练习writer/恢复/身份/所有权七文件117项通过。既有导出恢复用例覆盖动态字段、媒体、样式、来源payload、进度与settings；writer覆盖outbox确认失败回滚、重试、重复提交及跨进程所有权。
- [真实50k只读核对](real50k.json)50000行11列逐值一致，源SHA前后f37618fd…保持。比较的是SQL投影字段值，不等价于全部Dart业务链路内容验收，也不表示提速。
- 六个修改文件静态分析无问题，格式零改动；全量Flutter1776通过、21条件跳过（5:39），退出0。构建结果见最终regression.json。
- 未新增UI文案/i18n调用，新增退休0，保留612审计与维护报告；不清历史债务。

## 后续核对

源码发现mergeWordbooks直接WordEntry.fromMap而getWords/hydrate会读取word_fields；现有117专项没有直接合并完整字段断言。必须补合并/upsert的完整内容测试，确认meaning/examples/etymology等表字段、样式与媒体保留；不能凭本轮SQL等价推断此既有链路已正确。该项优先于重复已有性能样本。

物理设备、缓存首屏/持续下一题阈值、完整恢复成本仍未闭环；canonical迁移/旧owner兼容按用户要求暂停。当前进度仍以PLAN_453为准。
