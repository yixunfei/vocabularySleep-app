# 计划575：词面读取主键与语句复用

- 日期：2026-11-06
- 状态：已完成
- 目标：接入PLAN574已对照的主键IN与调用内prepare复用，降低密集今日计划词面成本。

## 实施与验证

- 保持每批500ID、wordbook谓词、输入顺序/重复及清洗/缺失拒绝语义；NOT INDEXED仍通过INTEGER PRIMARY KEY寻址，不改schema。
- 单次方法内按批大小保留最多2条prepared statement，finally释放；不增加跨调用缓存，不引入区间分支。
- 覆盖500边界、重复/乱序、错书/删除、调用后修改可见性及失败后可继续读取；真实50k计划与冻结参考一致，记录前后耗时，不视为页面或设备性能通过。
- 运行相称专项、全量、分析/格式和Windows Release。避免全量与原生构建并发，保留失败日志。

风险：statement生命周期与异常释放、强制主键路径对稀疏/小请求的影响；先跑边界和实际计划再决定保留。无UI/i18n修改，范围/版本保持。

## 实施与阶段结果

- 生产词面读取已接入NOT INDEXED主键IN，每次调用最多两种批大小语句，finally释放；保留500ID分批、wordbook谓词、顺序/重复、清洗与缺失报错。
- 新增2项内存真实SQLite回归：0/1/499/500/501/1000/1001批边界、反序/重复、词面编辑可见、尾批删除失败后重读、错书、删除次级索引后仍读取。45项联合DB/调度/冻结对照通过（1秒，exit0）。异常后可继续操作不单独当作堆泄漏证明，释放由明确finally约束。
- 真实50k三场景93次冻结队列/统计全部一致，源SHA不变，专项1项12秒/exit0。无进度/稀疏/密集重复p50分别4.300/4.802/205.846ms，p95为6.688/8.082/213.398ms；密集词面方法p50从190.458→164.031ms、完整计划230.825→205.846ms。宿主热连接，不作AOT/页面/设备p95宣称。
- 两文件分析无问题；全量与Release按顺序执行，结果见下方收口。

## 收口

- `flutter test --no-pub`：1667通过/15条件跳过，4:06，exit0。随后`CARGO_BUILD_JOBS=2 flutter build windows --release --no-pub --target lib/main.dart`：73.6秒，exit0；无本任务测试/构建重叠。
- 专项命令：`flutter test --no-pub test/word_headword_query_test.dart test/learning_today_plan_parity_test.dart test/learning_scheduler_indexed_test.dart test/database_service_test.dart`；真实源变量下`flutter test --no-pub test/learning_today_plan_real50k_test.dart`；两触达文件`flutter analyze --no-pub`与`dart format --output=none --set-exit-if-changed`，diff检查通过。
- 本轮真实SQLite方法/调度实测，不含新增原生页面操作；下一步真实词库+合成密集进度的原生首页首次布局/可见性恢复/AOT耗时及帧证据，不能以宿主205.846ms当作AOT实值。
- 既有query扩展1312行，局部方法职责明确；未机械拆分无关查询。i18n新增/退休0，无catalog/UI/AppI18n变化，不重跑审计；PROJECT_DOMAIN范围与1.0.2+3版本/schema保持。Changelog先更新，主计划仍进行中，真机/IME/TTS/真实AI与旧迁移暂缓保持。

证据：[前](../docs/learning/performance_575/before.json)、[后](../docs/learning/performance_575/after.json)、[对比摘要](../docs/learning/performance_575/summary.json)、[验证](../docs/learning/performance_575/regression.json)。
