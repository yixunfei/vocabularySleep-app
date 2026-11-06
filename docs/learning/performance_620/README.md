# PLAN620：真实50k混合题型连续切换

2026-11-06，业务基线PLAN615。**功能/数据校验通过，混合切题性能门禁未通过**。Windows Profile/英文/关闭额外反馈弹窗，1264×681物理像素、比例1；固定真实50k新隔离目录，前100题连续切换，不剔除首题或慢值。

| 来源→下一题 | 次数 | 切题p50 | 切题p95 | max | p95<100ms |
|---|---:|---:|---:|---:|---|
| 闪卡→释义 | 34 | 83.752ms | 107.993ms | 130.505ms | 未通过 |
| 释义→拼写 | 33 | 80.539ms | 110.022ms | 119.840ms | 未通过 |
| 拼写→闪卡 | 33 | 87.099ms | 132.764ms | 133.991ms | 未通过 |
| 全部 | 100 | 82.916ms | 110.022ms | 133.991ms | 未通过 |

66次客观反馈整体p95 36.900ms，释义33次p95 37.235ms、拼写33次p95 36.225ms，均通过100ms阈值。本固定前101词有完整拼写/释义且足够干扰项，支持三种题型；不将固定循环外推缺内容降级场景。

提交前滚动/拼写输入不计时，逐题确认输入目标词。实际Remembered或Continue点击后计时，下一题身份/控件启用及计时内ensureVisible后hitTestable；拼写需空输入框。16ms轮询为观察上界，不等于精确渲染/COMMIT时刻。每题操作前游标/回执保持，操作后恰增1；独立全部50000队列/定义、100实际题型及objectiveCorrect/null、恢复默认mixed、事件、暂停、零租约、完整性与源SHA通过。

按buildStart归属：131反馈帧0慢build/raster；607切题帧0慢build/**1慢raster**，max build7.238ms/raster18.654ms。不能写成零慢帧。

## 分段证据与下一步

400个指定事件严格配对，100组全部包含writer.acquire、submit.roundtrip、worker.commit_transaction和publish.practice，边界/嵌套校验通过：[分段与全部慢样本](trace.json)。各分布p95：acquire2.865ms、acquire→submit间隙4.759ms、往返65.219ms、worker事务64.969ms、publish→ready32.785ms。

事务嵌套于往返，**不能相加**；间隙包含调度与未打点工作，并非CPU或磁盘归因。首题和租约获取慢值全部保留，不反复重跑挑过关样本。下一项拆分worker事务阶段，分清SQL/序列化/提交等成本后再决定修复；不降低持久化、备份、身份保护或就绪标准。缓存首屏300ms随后验收，真机/IME/内存峰值及暂停迁移仍保留；616完整恢复11.794秒独立记录。

## 验证与复现

首轮81.1秒构建后0:00在入口允许列表漏mixed处失败，尚未创建DB，[失败记录](initial_failure.json)保留。补齐后新隔离根80.3秒构建/1:01两项通过，退出0。24项答案解析器+4项分段解析器正反例、617/618/619原始证据复核、4文件分析与格式通过。插件提示保留，但实际driver/JSON/SQL已核验。615业务/正式Windows/Android SHA保持，不重跑业务全量或正式构建；i18n新增退休0/沿用612审计及历史债务。

设置RUN_ANSWER_REPEAT_PROFILE=1、PROFILE_QUESTION_TYPE=mixed、PROFILE_DATASET=real50k、REAL_50K_SOURCE及新标记隔离根：

```text
flutter drive --profile --no-pub -d windows --dart-define=LEARNING_PERFORMANCE_TRACE=true --driver integration_test/support/learning_trace_driver.dart --target integration_test/learning_answer_repeat_profile_test.dart
python -B docs/learning/performance_617/verify_answers.py <root> <source>
python -B docs/learning/performance_620/summarize_answers.py <root>
python -B -m unittest discover -s docs/learning/performance_617 -p test_verify_answers.py -v
python -B -m unittest discover -s docs/learning/performance_620 -p test_summarize_answers.py -v
```

[汇总](summary.json)、[100样本](samples.json)、[验证](regression.json)、[原始文件路径/哈希](artifacts.json)。功能测试退出0不代表性能门禁通过，以summary中的false和上表为准。
