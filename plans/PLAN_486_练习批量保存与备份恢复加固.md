# 计划486：练习批量保存与备份恢复加固

- 创建日期：2026-10-30
- 状态：已完成（现有同步保存与备份恢复加固；完整会话恢复未实现）
- 负责人：Codex
- 上游：[PLAN_453](PLAN_453_学习与练习深入优化执行计划.md)、[PLAN_484](PLAN_484_学习练习体系化实用性与性能迭代规划.md)

## 目标与步骤
1. 真实练习延迟保存改为同事务写进度、事件、dashboard和全局remembered；失败整批保留，成功后移除待写项目。
2. 防止dashboard定时器或全局remembered提前写出半成品，使用真实结构隔离库故障注入回归。
3. 加固备份恢复：先验证备份，保护源库，确保替换前失败不删除当前库，拒绝自身恢复。
4. 验证备份/重开及实际AppState保存链路，更新changelog/当前进度并本地提交。

## 风险与边界
- 这是现有保存链路加固，不等同于484-B完整题位账本、异步执行器、成功后UI发布，也不新增会话恢复入口。
- 不修改真实用户库、不升级依赖、不动canonical/FTS、不清理未跟踪资料。
- SQLite操作仍同步；既有测试适配器保留其接口语义，原生生产仓库启用原子批量能力。
- 不触达用户文案，i18n新增/退休key均0。

## 验证
- 新增9项真实库回归，联合既有数据库/AppState保存/初始化共74项通过；末次timer清理/耗时日志收敛后9项重跑通过。日志：`build/learning-486-target.log`、`build/learning-486-final-target.log`。
- 原生实际仓库支持原子flush；未初始化/不具备原生SQLite能力的适配器不启用。初始化测试的混合存储adapter明确声明不支持事务（settings为独立Map），不将其假结果当作生产验收。
- 事务内四个阶段失败（progress、events、remembered setting、dashboard setting）均回滚所有投影且待写保留。相同成功批次不会被队列再次flush；这不代替跨进程题位幂等回执。
- 数据库重开验证已保存的计数、remembered、progress、events；不是完整AppState/UI/应用进程重启恢复验收。
- 损坏/无关库/自身路径拒绝，基础表存在但结构损坏在_prepareDatabase失败后回退原库；checkpoint忙不关闭/替换原库；源库WAL中的变更被恢复。
- Flutter全量1124项通过、1项opt-in性能采样跳过，退出0（`build/learning-486-final-full.log`）。最后timer/日志小幅收敛由9项目标测试重跑覆盖。
- 目标分析0 error/warning、7条既有info（AppState 5条、初始化测试2条），退出0；10个Dart文件格式0 changed，git diff --check通过，5份文档71个本地链接有效。
- i18n新增/退休key均0；不触达文案，不处理历史key/source。

## 实现与剩余边界
- 无新表和迁移；新批量入口复用真实SQLite连接与现有事务helper。dashboard timer/显式flush共享同一事务入口，成功才移除事件/进度并取消冗余timer。
- 保存失败仍沿既有机制记录日志/重试；内存/UI仍先更新，进程在debounce期间退出的持久性、跨进程确认丢失/题位幂等、任务同步事务、异步队列及失败UI均待484-B继续实施。
- 旧聚合recordPracticeSession的直接进度写入未改造，不能把答案flush原子性扩大到全部练习API。
- 备份恢复的进程中断/断电与文件系统回退自身失败未验收；本切片只验证抛错回退、备份快照和文件库重开。
- 未运行原生构建或Android真机，未改用户数据库或清理未跟踪资料。
