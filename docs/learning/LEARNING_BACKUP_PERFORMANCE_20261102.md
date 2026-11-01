# 安全备份后台化验收（PLAN_518）

## 结论

安全备份的 SQLite 复制、凭据擦除与完整性检查已移到独立 isolate。Windows 同库 AOT 对照中，调用线程定时器最大间隔 p95 从 341.697ms 降至 33.098ms；备份总耗时 p95 从 341.646ms 增至 812.501ms。收益是调用线程响应性；新增完整性检查有明确等待成本，不称冷进入变快，也不代表 Android 真机性能。

## 实现与保护

- 只读源连接使用 VACUUM INTO，包含已提交 WAL；不提交调用方事务，不修改源配置。
- 唯一暂存目录内检查活动 writer、剥离 API key、secure_delete 擦除更新字节、integrity_check 通过后才发布备份。坏配置失败关闭，不发布未经安全处理的文件。
- 不重复执行 VACUUM：首次 VACUUM INTO 排除源空闲页，secure_delete 擦除副本更新后的旧内容。真实字节检查已覆盖密钥不残留。
- 服务在首次 await 前互斥备份/恢复，拒绝未提交事务和活动 writer；销毁延后至维护完成，准备阶段收到销毁请求则拒绝开始备份。现有 AppState 屏障仍先等待备份再启动练习 writer。
- 只删除本次创建的暂存目录；旧备份与原数据库保持。恢复既有逻辑保持，增加维护互斥及事务保护。

## 同库 AOT 对照

`dart compile exe scripts/profile_safety_backup.dart -o build/profile_safety_backup_518.exe` 后执行该程序，参数为 PLAN_500 已标记的隔离数据根。程序只读打开原始 15k 库并复制到新目录；在同一副本交替执行旧同步实现和新后台实现各 12 次，剔除前 2 对，各保留 10 次。每个备份检查词数和完整性。

| 指标（ms） | 旧同步 p50 / p95 | 后台 p50 / p95 |
| --- | --- | --- |
| 备份总耗时 | 244.128 / 341.646 | 741.366 / 812.501 |
| 调用线程定时器最大间隔 | 244.190 / 341.697 | 16.602 / 33.098 |

独立归因探针 copy 229.858ms、strip 0.377ms、第二次 VACUUM 718.201ms、integrity 468.765ms。探针故意测量已从生产路径移除的第二次 VACUUM；不应把该项加到生产路径。新旧实现的安全检查并不相同，因此本对照比较交付行为，不是单独 isolate 调度开销。历史 JIT 探索仅留在 build，不作为最终指标。

证据：[AOT 样本与统计](performance_518/aot-microbenchmark.json)。样本量有限，宿主还有其他应用；没有声称严格独占主机或统计显著性。

## Windows 实际页面 Profile

复用既有 learning_page_profile_test、Timeline driver 和 summarize_learning_trace.py，开启 LEARNING_PERFORMANCE_TRACE、RUN_NATIVE_PAGE_PROFILE、PROFILE_COLD_CYCLES；全新标记目录 `build/practice_process_runs/backup518-64f1b13179d2433ca668bb963c69f9d0`。真实 15k 词库、1500 初始进度，30 轮冷 worker 进入/答两题/退出，用例及 driver 退出 0。

- 剔除前 5 轮后，备份 p95 810.635ms；页面进入可答 p95 1003.409ms，下一题可交互 p95 71.593ms。
- 全循环帧构建 p95/max 7.211/18.524ms；raster p95/max 0.803/15.945ms。含加载、导航及强制 pump，不是单次备份专属帧统计。
- 最终 60 回执、outbox 与 writer lease 为空、integrity_check=ok；报告记录 30 轮历史。
- Timeline 30 个备份区间、60 个提交区间完整；末尾仍有 3 unmatchedEnds、1 unfinishedSync、3 unfinishedAsync，不能宣称全时间线闭合。
- 原生 integration_test plugin 提示保留；不以提示文本代替实际 driver 输出、数据库断言和退出码。

证据：[原生统计、追踪摘要及原始文件哈希](performance_518/native-cold.json)。原始大体积追踪保留 build 目录。PLAN_500 与当前源码、主机负载不完全相同，不将两次整应用数据差异全部归因于本次改动。

## 仍待验收

Android 真机冷进入、内存/帧响应和 50k 真实样本仍待；总等待时间也仍有完整性检查成本。保持备份门禁，不以省略检查或跳过备份压低数字。本报告不新增 AI 在线服务、TTS 硬件、跨端完整体验结论。
