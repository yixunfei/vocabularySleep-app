# 计划541：文本聚焦按身份定位

- 日期：2026-11-06
- 状态：已完成（本切片）
- 主线：PLAN_453，延续540。

## 目标与步骤
1. 精确文本定位改为数据库只投影匹配ID，在当前IndexedWordEntries成员中选择最早位置，避免为末词/不存在词解码整书。
2. 保持大小写/空白/同形词、sort_index/id排序、当前搜索范围及focusWordId原有优先规则；不借前缀或规范化搜索改变精确相等语义。普通内存列表维持原路径。
3. 覆盖末词、缺词、同形词乱序ID/搜索子集与真实50k；验证定向测试、分析和必要构建，记录证据与提交。

## 边界与风险
SQLite查询仍可能扫描标量列，不声称SQL常数时间；不新增schema索引或改搜索排序、播放/持久化。ID匹配必须取当前scope中最早位置，不能只取全书第一个同形词。i18n新增/退休0；非空集合、密集到期派生及真机仍独立推进。

## 实现与验收

- Repository新增精确文本ID投影，SQLite BINARY相等；AppState索引列表取当前scope最早匹配位置，普通列表保持indexWhere。当前写入链_buildStoredWordRecord已规范化word列，定位不另行归一化用户参数，避免扩大匹配。播放跟随/返回使用已有ID索引，不改变同形词OR判断。
- 2000词实际SQLite：末词最多一页，缺词/大小写/前置空白零页；两个同形词ID与sort_index顺序不一致时选最早scope位置。搜索只含另一同形词、播放ID在外时保留查询，防止仅取全书首匹配的错误。
- `flutter test --no-pub test/app_state_wordbook_reload_test.dart test/app_state_wordbook_search_test.dart test/app_state_init_test.dart test/database_service_test.dart`78通过，退出0；最后扩展搜索子集测试后重新通过。定向插入脚本曾因缩进匹配断言失败，未修改文件；修正定位后新增测试确实执行通过，未将空修改当成功。
- `REAL_50K_DATABASE=... flutter test --no-pub test/wordbook_index_real50k_test.dart`1通过（12秒）：完整50000正反/快照继续保持，精确ID与独立SQL/原词头一致、缺词无匹配，未增加词条缓存，源库SHA未变。[真实50k证据](../docs/learning/performance_541/real50k.json)。
- 6文件`flutter analyze --no-pub`0问题；最后测试扩展单文件复查0问题。格式/差异通过。`CARGO_BUILD_JOBS=2 flutter build windows --release --no-pub --target lib/main.dart`80.0秒通过。没有重复全量，最近全量仍为540，不冒充541全量结果。[日志SHA与边界](../docs/learning/performance_541/regression.json)。
- i18n新增/退休0，本切片没有catalog/文案/AppI18n调用改动；540审计保留，未重跑维护报告或清理历史key。PROJECT_DOMAIN领域/schema/版本1.0.2+3不变。保留无关未提交文件。

## 下一步
非空任务/收藏/追踪集合仍可能全扫描；密集到期排序与完整练习输出、持续UI帧和真机门禁继续推进。本次不宣称SQL常数时间或全计划完成。
