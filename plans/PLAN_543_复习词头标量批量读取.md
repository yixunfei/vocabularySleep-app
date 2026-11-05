# 计划543：复习词头标量批量读取

- 日期：2026-11-06
- 状态：已完成（标量读取切片）
- 主线：PLAN_453；解决542同日期50k约1.12秒的词条解码成本。

## 步骤
1. 索引词表提供词头标量读取，数据库每批最多500个ID，仅SELECT id,word，按请求ID恢复顺序与重复项，缺项明确失败。使用与lite解码相同的sanitizeDisplayText。
2. 整书、搜索及今日计划派生索引传递标量读取能力；调度的同日期词头预取使用该接口，内存列表仍使用已有词头。
3. 验证重复/乱序/跨书/缺失ID、规范化、随机调度同义、今日计划实际传递，以及真实50k前后成本。分析/构建/回归后记录与提交。

## 边界
词头与ID仍O(n)标量；不改变排序、配额、schema、SM-2、文案，不声明异步/设备帧率已达标。空闲索引不预存整书词头。非空集合与真机仍待。

## 实施与验证过程

- 新增IndexedWordEntries.headwordsAt及可选标量loader，不常驻缓存整书词头；原生Repository每500个ID只查id/word、按请求次序恢复重复项，缺失/跨书ID明确StateError。内存索引按已有WordEntry词头读，搜索和今日计划的过滤/去重映射继续传递loader。
- 同日期调度改用标量词头，排序规则与lowercase仍在Dart，未使用SQLite lower改变Unicode语义。当前词条窗口不受标量查询影响。
- 定向55通过：批次跨界/倒序/重复/规范化/跨书/缺项、200轮调度随机对照及今日计划冻结参照、实际state搜索/重载。今日计划2000同日期只读取60个输出候选词条，标量读取2000词头。
- 同源真实50k专项通过：独立日期仍新增20条/1页，单次34063微秒；全部同日期标量读50000词头，新增WordEntry页/条为0、保留60，单次295514微秒。542对应单次1119463微秒；不同运行单次观测不能当统计p95或帧率门禁。全部结果与独立排序参照一致，源库SHA保持。
- 初次分析仅两个新花括号info，已修；最终全量1625通过/6条件跳过（4:10），9文件分析0问题，Windows Release101.4秒通过。i18n新增/退休0且文案/catalog/AppI18n调用未变。

## 收尾

- `flutter test --no-pub`最终退出0；真实专项另设REAL_50K_DATABASE/SCHEDULER_PROFILE_REPORT运行，未以条件跳过当验收。`flutter analyze --no-pub`本轮9文件0问题；`dart format --output=none --set-exit-if-changed`9文件0变化、`git diff --check`通过；`CARGO_BUILD_JOBS=2 flutter build windows --release --no-pub --target lib/main.dart`退出0。
- 长期证据：[真实50k](../docs/learning/performance_543/real50k.json)、[回归与日志SHA](../docs/learning/performance_543/regression.json)。保留源库和无关改动。没有schema/产品领域/1.0.2+3版本变化；catalog/UI文案/AppI18n调用未改，i18n新增/退休0，540审计保持历史事实，未重新标为本轮执行。
- 下一步：非空集合匹配、同步计划生成/全量会话/持续帧成本；真机/IME/TTS/真实AI仍未验，迁移/旧owner兼容继续按用户指示暂缓。主计划未完成。
