# PLAN618：真实50k释义选择连续反馈与切题

2026-11-06，业务基线PLAN615，Windows Profile/英文/关闭额外反馈弹窗，1264×681物理像素、比例1。新隔离目录导入固定真实50k，完整队列连续100题；所有样本包含首题和慢值，未剔除预热。

| 阶段 | p50 | p95 | max | 当前桌面p95<100ms |
|---|---:|---:|---:|---|
| 选择正确释义→Continue可操作 | 26.668ms | 34.332ms | 37.641ms | 通过 |
| Continue→下一题正确选项可操作 | 66.343ms | 80.837ms | 119.669ms | 通过 |

- 提交前ensureVisible在计时外；提交后等待反馈或下一词身份渲染、按钮启用，ensureVisible及命中断言在计时内。下一词身份只要求渲染，最终正确选项要求hitTestable；不声称标题和选项同时在屏内。16ms轮询为观察上界，waitForPracticeSubmission返回不是精确COMMIT时刻。
- 每次判题后游标/回执仍为原值；Continue后恰增1。独立只读SQL确认50000队列/定义ID、100回执questionType=meaning_choice/objectiveCorrect=true/remembered=true、100事件、游标100、暂停、零租约、integrity_check=ok及固定源SHA。
- 按buildStart归属阶段：反馈204帧、切题495帧，均0慢build/raster；切题max build6.697ms/raster11.875ms，反馈max build3.957ms/raster14.665ms。首屏/退出不混入此统计。
- 原生构建79.9秒，运行0:55两项通过/退出0。原生日志中integration_test插件提示保留，实际driver及JSON/SQLite证据均已核验。解析器15项正反例通过、旧617重新校验通过、2文件最终分析无问题。原生运行后仅增加不支持模式拒绝断言及诊断说明修正，未重复原生运行。
- 正式Windows/Android产物SHA仍为615；未改业务代码，不重复业务全量或正式构建。此前615全量1785通过/22跳过不冒充本轮执行。i18n新增/退休0、未重复审计，沿用612结果及历史债务。

## 复现与文件

设置RUN_ANSWER_REPEAT_PROFILE=1、PROFILE_QUESTION_TYPE=meaning_choice、PROFILE_DATASET=real50k、REAL_50K_SOURCE和新带标记隔离目录后，执行：

```text
flutter drive --profile --no-pub -d windows --dart-define=LEARNING_PERFORMANCE_TRACE=true --driver integration_test/support/learning_trace_driver.dart --target integration_test/learning_answer_repeat_profile_test.dart
python -B docs/learning/performance_617/verify_answers.py <root> <source>
python -B -m unittest discover -s docs/learning/performance_617 -p test_verify_answers.py -v
```

[汇总](summary.json)、[全部样本](samples.json)、[验证记录](regression.json)、[原始文件哈希与根路径](artifacts.json)。沿用并扩展617解析器，旧617结果文件保持。

下一步：拼写和混合题型仍需同条件重复样本，缓存学习/练习首屏300ms需单独定义/验收；真机、内存峰值和暂停迁移继续未验收。本次源词缓存前后60只反映Indexed源，不能当作会话总内存；也不证明冷分页。616完整恢复11.794秒作为独立成本保留。
