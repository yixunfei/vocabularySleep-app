# 计划 546：历史记录代表优先消除重复扫描

- 创建日期：2026-11-06
- 状态：已完成（已有代表重复扫描切片）
- 目标：历史key已有记录代表时直接使用，不查询整书；未解析身份及旧词头仍按原scope/整书/记录回退。
- 步骤：先补查询次数及跨书代表回归；将原最终覆盖提前；执行状态/身份相关检查并更新权威进度。
- 风险：记录代表仅优先于相同完整身份，不得把旧纯词头也提前而改变scope优先；输出顺序/重复与最后记录覆盖不变。
- 不处理：旧数据迁移、身份规则变更、文案、同步未命中扫描/完整会话与持续帧、真机门禁。
- 验证：真实SQLite 2000词计数、跨书代表、旧词头首次查询与记录后零查询，相关状态/身份测试及分析。

## 结果

- 将原最终记录覆盖提前；仅剩余key查询scope/整书/记录回退，普通词头不提前使用记录，顺序与身份不变。
- 原生2000词及真实第二本同形词：已有代表两路径查询2→0；旧词头首次1次并选当前书，后续派生不再查。
- 初始跨书测试虚构ID触发外键，改用实际导入词条；随后修正残留期望ID。失败日志保留。对修复前源码重跑后两项均按重复查询失败；最终恢复源码25项通过，联合67项通过。
- 验证：`flutter test --no-pub test/app_state_wordbook_reload_test.dart test/app_state_practice_test.dart test/app_state_durable_practice_test.dart test/collection_reference_projection_test.dart test/practice_content_policy_test.dart`；2文件`dart analyze`无问题、format无变化、`git diff --check`通过。
- 本轮未重跑全量/构建/真实50k计时，不将PLAN545历史结果冒作当前验证。i18n新增/退休0；文案/catalog/AppI18n不变，无需重跑审计；领域/schema/1.0.2+3不变。
- [长期证据](../docs/learning/performance_546/regression.json)。下一步集合/未命中历史同步扫描与计划/完整会话成本、持续帧采样；物理设备门禁和暂缓迁移边界继续保留。
