# 计划614：学习练习固定查询投影收口

- 日期：2026-11-06
- 状态：已完成（固定投影收口；完整合并字段另行验证）
- 目标：承接613原始验收复核，将当前学习/练习固定schema查询改为消费者需要的显式列，避免读取检索投影或无关字段。

## 实施与边界
1. 当前words导出、合并、upsert/编辑、恢复映射复用既有完整WordEntry投影，保留entry_json/extension_json/source_payload_json与动态字段读取；不改变排序、事务、匹配、ID或内容。
2. wordbooks目录同步与导入更新仅取实际消费字段；progress导出保留模型全部十字段；练习租约存在性、会话身份、每日计数和outbox固定投影。
3. 旧SQLite导入的legacyDb动态schema读取原样保留，不开启canonical迁移或旧owner兼容；todos/notes/timer/ambient不属于学习练习查询，不为全仓扫描清零扩展范围。物理安全备份不变。
4. 跑现有数据库导入/导出/合并/恢复和练习writer/outbox/身份/恢复专项，检查动态字段、媒体、样式、进度与幂等覆盖；对源码分析/格式和全量Flutter执行验证，再构建Windows Release。
5. 只读真实50k库验证当前full投影字段与SELECT *一致，检查源SHA前后不变。该验证不是性能或手机验收。
6. 先更新changelog，再更新453和验收记录，提交本切片；无文案变更，新增/退休key为0，保留612 i18n检查。

## 风险
- 错用lite投影会丢完整内容；只复用full投影，并核对当前schema与WordEntry.fromMap消费者，旧schema导入不改。
- 窄投影不能改变原异常/排序/事务语义；现有真实SQLite恢复与提交测试必须通过。

## 验证与后续
- [字段契约和证据](../docs/learning/verification_614/README.md)：117专项、全量1776通过/21跳过（5:39），六文件分析无问题/格式零变，Windows Release95.9秒通过；SHA与原始日志见regression/artifacts。
- 真实50k只读50000行11列逐值一致，源SHA f37618fd…前后不变。它不是性能或全部合并内容证明。
- 剩余两处legacyDb查询与四处非本领域查询明确保留；组合项不虚称全仓清零。i18n新增/退休0，612审计保留，不清历史债务；未改版本/schema/范围，未重建Android613包。
- 新发现：mergeWordbooks直接fromMap未像完整读取补word_fields；现有专项没有直接合并完整字段断言。下一切片优先补合并/upsert全内容测试，并按失败证据修复；不把潜在既有问题伪装为本轮投影回归。
