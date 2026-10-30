# 实际 AppState 学习链路最小基线（2026-10-30）

执行切片：[PLAN_485](../../plans/PLAN_485_真实答题草案与链路基线.md)。这是 484-A 的部分证据，不是完整页面或设备验收。

## 数据与重现

- 源文件：`assets/en_zh_15000_wordbook.json`，15,000 条，32,480,966 bytes。
- SHA-256：`38fb7fdc1aea419a9f18bdba3cab97748f308240f0f0b96fb2823c01670870ca`。真实词书经现有 importer 导入隔离临时 SQLite，未使用合成词代替。
- Windows x64；Flutter 3.44.1 / Dart 3.12.1，flutter-test debug JIT；每项预热 5 次后采样 25 次。
- 初始词级进度 1,500 条：前 1,500 词各答一次，索引模 3 非零记住（1,000），其余未记住（500）；均为首次回答、次日到期。不是到期分布的完整画像。
- 通过真实 AppState.selectWordbook/loadSelectedWordbook 加载全部 15k，再调用真实 getter、recordPracticeAnswer、flushPendingPersistence。没有使用纯服务代替 AppState。
- 命令：`flutter test --no-pub --dart-define=RUN_LEARNING_PROFILE=true test/profile_learning_runtime_test.dart --reporter expanded`。
- 默认全量测试跳过此性能采样；显式命令生成 `build/learning-485/runtime-baseline.json`，包含 min/max/p50/p95、错误/取消与末尾 RSS。
- 原实现为 aab7db9d；在保存当前三个改动文件后暂时读取 HEAD 原文件运行同一 harness，finally 恢复，输出 `runtime-baseline-before.json`。没有创建 worktree 或修改用户数据。

## 同条件结果（微秒）

| 操作 | 原实现 p50/p95 | 草案实现 p50/p95 |
| --- | --- | --- |
| learningProgressReport | 788 / 872 | 820 / 1056 |
| learningDailySchedule | 427 / 993 | 439 / 1017 |
| recordPracticeAnswer_memory_and_enqueue | 187 / 715 | 428 / 932 |
| flush_answer_progress_event_dashboard | 529 / 678 | 498 / 740 |

草案首版答案更新 p50/p95 为 1378/2089 微秒；重复 snapshot → entry 转换被实测发现并收敛，保留有界 tracked map 后为上表结果。相对原实现仍有草案冻结/复制成本；当前不能称为性能改善。两次独立进程存在 JIT、调度及存储噪声，报告/调度未修改，不将波动解释为改进或退化根因。

## 区间和限制

- 答案项包含同步内存计算、全局 remembered setting 写入及延迟入队，不包含题型准备、setState/build/layout、下一帧、任务同步、SQLite 延迟 flush。
- flush 项每次先准备一条待保存答案，计时只含进度/事件/dashboard 的既有同步保存；不是新原子事务耗时，也不是空 flush。答案采样本身为连续入队。
- setup 的 1,500 条批量 flush 曾出现 129–149ms 告警；属于未优化的主 isolate I/O 风险，后续异步执行器必须重新测量，不能隐去。
- 两次错误/取消数均 0；末尾 RSS 原实现 472756224、草案 472842240 bytes，仅进程末值，不是堆大小、泄漏或20次进出证据。
- 未覆盖 Widget 首屏/帧、确认至可交互、搜索/TTS 完整链路、冷启动、恢复、低端 Android、真实 50k、20 次进出；这些仍归 484-A/G/H 后续验收。
