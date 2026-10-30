# 计划 485：真实答题草案与链路基线

## 基本信息
- 创建日期：2026-10-30
- 状态：已完成（首个草案/采样子切片；484-A/B 整体未完成）
- 负责人：Codex
- 上游：[PLAN_484](PLAN_484_学习练习体系化实用性与性能迭代规划.md)，484-A/B 首个切片

## 目标与步骤
1. 列清真实答题写入归属，提取无副作用答案草案，实际 AppState 消费同一计算结果。
2. 保持旧 remembered/weak、40 条上限、错因、轻量 tracked entry、SM-2 语义，提供旧新对照回归。
3. 采样真实 15k 内容上的 AppState 派生和答案计算，至少 25 次；明确不代表 Widget 帧、设备或完整持久化耗时。
4. 明确生产事务及发布约束；真实结构复制库、迁移与异步执行器作为下一实施切片，不扩大 trial 表。
5. 按改动验证，先更新 changelog，再回写进度，本地提交。

## 风险与边界
- 当前延迟保存链路不能声称已具备提交后发布；本切片先固定草案语义，不启用恢复入口。
- 不修改用户库、不新增依赖、不做 canonical/FTS 迁移、不清未跟踪资料。
- 任务、会话开始/完成属于独立副作用，必须随后纳入事务/待办账本，不能靠 UI 重放补写。
- 不触达产品文案；新增/退休 i18n key 均为 0。

## 状态变化与存储归属
| 变化 | 当前归属 | 提交契约要求 |
| --- | --- | --- |
| 今日/累计答题及记住次数、日期 | practiceDashboard setting | 同事务，答题日期固定，不能按重试时间重新计日 |
| remembered/weak 最近列表、错因、轻量 tracked entries | dashboard setting，列表各最多40项 | 草案先计算，提交后发布 |
| 全局 remembered 集合 | rememberedWords setting | 与 dashboard 同事务；失败不先写此 setting |
| SM-2 进度与 revision/index 缓存 | progress 表及内存缓存 | 事务读旧值/校验 revision，成功后发布缓存 |
| 词级事件 | word_memory_events 表；当前独立延迟队列 | 与答案账本同事务，以会话+题位防重；无有效 ID 不写 |
| 会话队列/题位/记住数、局部弱词/错因 | 页面内存引擎 | 成功或相同重放后发布；失败保留原草案 |
| 开始次数/标题、末题完成历史 | dashboard setting | 首题/末题同事务且仅一次 |
| 自动加入任务 | taskWords setting + 任务词书内容 | 事务内待办；采用确保已加入语义，禁止 toggle 重放 |

已核对 settings_service、database_service_schema/wordbook_query 和页面入口；此表不替代事务验证。

## 实施结果
- 实际 `AppState.recordPracticeAnswer` 已使用无副作用 `PracticeAnswerDraft.prepare`，统一计算日期/计数、两个40条最近列表、全局 remembered、错因、轻量 tracked entries 和词级 SM-2 进度；没有停在独立 trial 表。
- 草案捕获同一答题时间；SM-2 可注入该时间。延迟事件现保留入队时刻，重试/flush 不重新生成事件时间。新回归验证进度 lastPlayed 与事件时间一致。
- 保留旧即时内存发布与延迟存储语义，尚未切换成提交后发布。会话启动、完成历史、自动加入任务仍在原调用点；草案不伪装成完整原子事务。
- 6项草案回归含250题位独立旧列表算法对照：40条截断/排序、重复词多次计数、错因、tracked key 集合、计数、全局 remembered、SM-2、跨日、无ID与输入隔离。另加1项真实 AppState 延迟事件时间回归。
- 为避免继续扩张 AppState，计算放在独立服务（<200行）；prepare 约110行，原因是单次纯状态转换保留相邻字段的完整对应，不为行数拆成持有隐含状态的多段 helper。AppState practice 文件净减少代码。
- [真实15k最小基线](../docs/learning/LEARNING_RUNTIME_BASELINE_20261030.md)已采样原实现/首版/收敛版；重复 tracked 转换曾放大成本，已减少，最终答案 p50/p95 428/932µs，相比原实现187/715µs仍有草案成本，不宣称性能改善。完整页面/设备区间待验。

## 下一生产仓库与发布契约（尚未实现）
1. 在真实 AppDatabaseService 结构创建的隔离复制库验证；使用既有安全备份机制并验证备份可读/失败恢复。增量迁移只新增会话/队列、答案回执、checkpoint和任务待办，不改 canonical/FTS 或现有 progress 字段。
2. 由单一 worker 拥有写连接和有界命令队列；`BEGIN IMMEDIATE`内读取当前 dashboard/global remembered/progress，再计算本草案。按session+题位校验队列和回执，避免旧进度覆盖；不能用内存草案无条件覆盖数据库最新状态。
3. 同事务写真实 settings/progress/events、答案回执、checkpoint、首题会话计数和末题历史；历史错因按原页面每词最后弱因口径，不能改成每次错答累加。队列允许重复词位，无ID跳过进度/事件但仍计答题。
4. 任务若未并入同事务，插入有唯一答案身份的outbox；消费者执行“确保已加入”，不能 toggle。确认丢失后重放必须先读回执，不受后续词级进度更新影响；等待取消不撤销已提交事务。
5. 原 dashboard/preferences/remembered 延迟写入与新worker必须有所有权交接和写入屏障；只切页面 record 调用会被后续旧快照覆盖。迁移验证前不启用运行时，不启动独立UI快照保存。
6. 等待存储成功/相同重放后，才发布 AppState/progress index/revision 与页面引擎；失败保留身份、时间、错因和收录选择，并允许原草案重试。词书切换/模块禁用/页面销毁不能将已提交答案当成已撤销。
7. 恢复包含标题/词书范围/队列顺序、轮换和题型、错题收录选择，临时词必要内容有界。应用进程重启与文件重开分别验收；当前均未完成。

## 验证记录
- 草案与实际 AppState 目标测试19项通过；15k opt-in采样及草案联合7项通过。
- Flutter全量1115项通过，1项opt-in性能采样默认跳过（已另行显式运行通过），退出0，日志 `build/learning-485/full-test.log`。
- 目标分析退出0：0 error/warning，5条AppState既有info。7个Dart文件格式0 changed，git diff --check通过；5份相关文档51个本地链接有效。未运行原生构建或真机测试。
- i18n新增/退休key均0；未修改文案/catalog/AppI18n调用，不清理历史key/source。
- PROJECT_DOMAIN检查：范围/版本不变；只同步已实现草案与未实现事务/恢复的边界。
