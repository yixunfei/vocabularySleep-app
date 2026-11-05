# 计划573：真实词库今日计划重复计算画像

- 日期：2026-11-06
- 状态：已完成
- 目标：用真实50k词条和明确标注的合成进度，验证首页今日计划的首次调用/重复计算成本及有界解码，支撑下一步优化。

## 方法

- 新增opt-in只读测试，覆盖无进度、稀疏进度、全量到期同日期三场景；使用实际数据库仓库与IndexedWordEntries。
- 每场景首次调用单列，再5次预热、25次测量；记录页读取/解码行/标量词面读取/缓存保留数。
- 对全部测量结果核对冻结PLAN527参考实现的due/fresh/queue顺序及完成/溢出统计，检查源SHA不变。
- 测量仅函数/仓库层，不含AppState答案统计SQL、Widget布局或真实用户进度，不与原生Timeline的8.492ms直接比较；不视为设备/p95验收。
- 不修改生产算法/缓存/UI/catalog，分析/专项/默认跳过与格式后记录结论；不重跑生产全量或Release。

## 结果

| 合成进度场景 | 首次ms | 重复p50 / p95 ms | 词面方法p50 ms | 每次词面数 | 保留词条 |
| --- | --- | --- | --- | --- | --- |
| 无进度 | 14.502 | 4.584 / 8.057 | 0 | 0 | 60 |
| 100词到期、10词今日已答 | 11.973 | 4.946 / 9.650 | 0.252 | 90 | 180 |
| 50000词同日到期、10词今日已答 | 243.087 | 230.825 / 238.669 | 190.458 | 49990 | 180 |

- 31次/场景，首调用单列、5预热、25测量；每次queue/due/fresh、完成与溢出、时间/revision/范围标志均与冻结参考相等，共93次。所有重复测量的词条解码行数与页读取为0；密集与稀疏首次额外读120行/2页。源库SHA仍f37618fd790c43451d880590836ceab3f8510719a2a2669b17de3db2ecaacdc5。
- 密集场景主要成本在词面方法（SQL读取+转换），不能将所有剩余时间都称为排序，也不由中位数比值推算每次占比。优先检查500ID分批SQL的访问路径和重复prepare，不改调度排序或增加长寿命词面缓存。
- `REAL_50K_DATABASE=<既有只读源库> TODAY_PLAN_PROFILE_REPORT=build/learning-573-today.json flutter test --no-pub test/learning_today_plan_real50k_test.dart`：1通过、13秒、exit0。
- 无数据环境变量下`flutter test --no-pub test/learning_today_plan_real50k_test.dart test/learning_today_plan_parity_test.dart test/learning_scheduler_indexed_test.dart`：8通过/1条件跳过、exit0；单文件analyze No issues found，format不变，diff通过。
- 首次测量未拆词面计时，仅用作线索；最终增加方法计时后重测，报告使用最终数据。真实词条不代表真实用户进度；作用域预先建立，冻结参考在测量前执行，不称冷进程、AppState统计SQL、AOT、Widget或设备p95证据。
- i18n新增/退休0，无UI/catalog/AppI18n修改，未重跑审计；范围/版本不变，测试诊断不跑全量/Release。Changelog先更新，主计划保持进行中，真机/IME/TTS/真实AI与旧迁移暂缓不变。

证据：[完整样本](../docs/learning/performance_573/today.json)、[摘要](../docs/learning/performance_573/summary.json)、[验证](../docs/learning/performance_573/regression.json)。
