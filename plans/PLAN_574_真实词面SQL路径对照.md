# 计划574：真实词面SQL路径对照

- 日期：2026-11-06
- 状态：已完成
- 目标：针对PLAN573密集调度每次约190ms的词面方法成本，用实际Dart SQLite对照访问路径和语句准备，选择有证据的后续改动。

## 范围

1. 只读真实50k源库，维持每批500ID、wordbook过滤、输入顺序、词面清洗及缺失拒绝。
2. 比较默认SQL/NOT INDEXED（主键寻址）以及每调用复用最多两种批大小prepared statement；以交替顺序重复，记录实际SQLite版本和EXPLAIN计划。
3. 每次核验完整词面序列与独立SQL参考，源SHA不变。合成调度不在此测试内，不把词面方法改善直接当作页面流畅度。
4. 本切片先完成独立对照测试和证据；生产改动须按选定方案另做DB/调度及真实计划回归，不以微基准替代。

不改schema/索引、排序、缓存寿命或词库内容；新增/退休i18n key0，无文案改动。

## 追加对照与结果

四方案初测约185→160ms，随后增加两种有界区间方案：正ID且max-min+1不大于本批ID数时才用BETWEEN，否则回退IN；所以最多读取500个词面行，仍按请求ID重建输出。语句仅活于一次调用，最多两种IN大小加一种区间形状，finally释放。

最终六方案各8次，正反交替，实际Dart SQLite为3.43.2：

| 方案 | 中位ms | min / max ms |
| --- | --- | --- |
| 原索引/每批prepare | 173.904 | 168.761 / 189.960 |
| 主键IN/每批prepare | 164.111 | 159.679 / 168.832 |
| 原索引/复用prepare | 161.776 | 155.894 / 167.812 |
| 主键IN/复用prepare | 149.215 | 145.432 / 154.597 |
| 原索引有界区间/复用 | 144.820 | 141.398 / 148.810 |
| 主键有界区间/复用 | 143.745 | 140.909 / 146.885 |

- EXPLAIN原路径使用idx_words_wordbook(wordbook_id,rowid)，主键路径INTEGER PRIMARY KEY(rowid)，区间为对应范围寻址。保留wordbook谓词，未改索引/schema。
- 48次全词面序列一致；跨500边界重复ID、区间与IN混合回退、错词书拒绝通过，源库SHA不变。首次四方案只作追加试验依据，最终表来自同轮六方案，不混用不同轮值。
- 选择下一轮优先验证主键IN+调用内复用；区间增益仅约5.47ms，不先引入该分支。生产尚未修改，不能把微基准收益宣称为已交付页面提升。热连接、固定数据/批大小、宿主JIT，不是冷进程/AOT/设备p95。
- `REAL_50K_DATABASE=<既有只读源库> HEADWORD_PROFILE_REPORT=build/learning-574-headwords.json flutter test --no-pub test/word_headword_query_real50k_test.dart`：1通过13秒/exit0；无变量默认1条件跳过/exit0；同文件analyze No issues found与format不变，diff通过。
- 无生产/UI/catalog/AppI18n修改，新增/退休key0，不重跑全量/Release/i18n；范围与版本保持。Changelog先更新，PLAN453继续，真机/IME/TTS/真实AI与旧迁移暂缓保持。

证据：[原始SQL对照](../docs/learning/performance_574/queries.json)、[摘要](../docs/learning/performance_574/summary.json)、[验证](../docs/learning/performance_574/regression.json)。

最终将跨批/错误边界检查抽为独立测试helper，避免测试主流程过长；相同真实专项再次1通过12秒/exit0，单文件分析再次无问题。原同轮六方案测量数据保留，未混用复核运行计时。
