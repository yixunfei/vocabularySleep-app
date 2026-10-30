# 计划488：实际答题提交后发布与保存反馈

- 创建日期：2026-10-30
- 状态：已完成（实际答题持久提交切片）
- 负责人：Codex
- 上游：[PLAN_487](PLAN_487_真实库异步题位账本与写入隔离.md)、[PLAN_484](PLAN_484_学习练习体系化实用性与性能迭代规划.md)

## 目标
将显式worker接入真实答题页，保存成功后才发布AppState/页面题位，失败保留原命令重试。worker在答案提交期间获取lease，完成后释放；连接可复用，避免每题重新备份/检查整库/启动isolate。原有设置、任务和其他练习入口在短暂提交窗口内协调，不能写旧快照覆盖新结果。

## 实施步骤
1. worker补可重入获取/释放lease，空闲允许旧入口写入；备份/恢复/销毁前关闭worker。
2. AppState建立提交屏障：排空旧待写，保存命令、成功后重载真实投影、发布revision；设置变更延后，异步任务等待，冲突的同步旧答题接口明确拒绝。
3. 页面显示保存中/失败/重试，阻止保存期间重复确认和退出；重试复用同一身份/时间/答案，不重复开始会话或写完成历史。提交成功后即使模块关闭或页面销毁仍保留持久结果。
4. 用真实AppState/SQLite与Widget回归覆盖等待、失败、重试、设置竞争、队列、销毁和提交结果，运行全量及i18n审计，更新进度并提交。

## 风险与边界
- 不改判题/SM-2，不迁移真实用户数据、不启用AI、不推送/发布。
- 本轮为提交后发布接线，不宣称完整退出/重启续练。完整恢复元数据和孤儿lease恢复仍待后续。
- 保留任务outbox，现有自动加任务仅在提交成功后执行；完整持久消费/确认单独收口。
- i18n新增保存反馈稳定key，同步当前权威七语言CSV及registry JSON文本，退休key预计0。
- 现有AppState/页面已过大，本轮协调放独立part/服务，保存反馈独立Widget；不机械拆分未触达展示。

## 验证
- 新增9项真实AppState/SQLite回归（含1项真实页面→AppState→isolate→SQLite→重试/切题集成），另3项Widget回归。真实队列交接、并发题位串行、元数据冲突、失败原命令重放、设置竞争及销毁排空通过；`build/learning-488/native-final.log` 9项通过。
- 定向组合回归33项通过（`target.log`；包含原有答题基线/轮次及部分worker回归）。真实页面集成见`real-page.log`，窄屏反馈曾溢出30px的失败证据见`layout-detail.log`，改为纵向布局后通过375dp＋260dp键盘占位检查。
- i18n新增4 key、退休0：`practice.session.save.saving/failed/retry_hint/retry`；七语言CSV和registry文本同步。audit：16339 keys，missing/mismatch/missingParams均0；维护报告fatal均0，3505潜在未引用key、417旧source、0 activeRetirements。旧helper与catalog插值扫描均无匹配（rg退出1），历史债务不处理。
- 最终`flutter test --no-pub --reporter expanded`全量1160项通过、1项opt-in采样跳过，退出0（`build/learning-488/full-test.log`）。目标`dart analyze` 0 error/warning、35条既有info；`dart format --output=none --set-exit-if-changed`检查14个Dart文件0 changed，`git diff --check`通过；7份文档88个本地链接有效。中间一次全量为增加交接回归主动中断，未作为通过证据。

## 已实现与后续边界
- 实际页面默认使用持久提交API，首题/末题不再重复调用旧start/finish，统计和历史由账本同事务保存；存储成功或同回执重放后才推进内存题位。保存中屏蔽答题操作并阻止正常返回；失败允许离开或按原命令重试，不将等待取消解释为事务撤销。
- AppState提交屏障排空旧待写；偏好/轮次设置延后执行，任务/特殊词书同步等待，冲突的同步旧答题/批次/错题移除入口明确拒绝。worker只在提交窗口持有lease，连接复用，空闲不阻断旧API；备份/恢复和销毁先关闭或排空writer。
- 成功/错误确认后均读取已提交数据库投影，防止确认丢失时随后保存的设置覆盖已提交答案。只增量刷新当前词的进度缓存，不每题重新查询整个词书；首次writer创建包含备份/检查/isolate初始化，冷/热延迟尚待专项测量。
- 新接口只在原生原子仓库启用，无持久存储能力明确失败，不伪造保存成功。未运行真实用户库迁移、原生构建或Android真机；Widget检查不等同设备验收。
- 完整退出/重启续练、孤儿lease恢复、任务outbox幂等消费/回执、完整UI恢复元数据仍待后续。本轮现有自动加任务在保存成功后执行，持久outbox意图保留，尚不宣称跨进程任务消费完成。
