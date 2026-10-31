# 计划491：完整练习快照迁移与恢复读取

## 基本信息
- 日期：2026-10-31
- 状态：已完成（484-C1基础契约完成，C2/C3后续）
- 上游：PLAN_453、PLAN_484的484-C1剩余任务，PLAN_490所有权协议

## 目标与步骤
1. 定义格式v2的完整上下文、稳定队列身份、页面偏好/题型/轮换、已确认答案与状态；严格解析和大小上限。
2. 安全备份验证后事务迁移账本v1→v2，旧会话不补造上下文，保留原记录并显式不可恢复；同步所有权已知版本。
3. 真实页面在首题前异步保存初始队列（不增加已练计数），提交前确保快照存在；题型/偏好及已确认回执可读。退出暂停与末题完成沿用原身份。
4. 实现有界列表/恢复读取/放弃API；解析损坏/过新、身份变更/删除时失败保留原始数据。恢复读取不得写历史或增加计数。
5. 回归迁移/失败/恢复/旧格式/删除/临时词/重复题位及实际页面首题前保存；全量测试、相称原生构建、i18n、文档及本地提交。

## 契约与边界
- 已有ID词只保存id/词书/UID/词面/collection引用，恢复从当前词库按相同身份解析；同身份内容修改采用当前内容，删除或身份替换明确失败，不错配。临时词保存受限必要内容，单条16KiB、整个定义1MiB、队列≤10000。
- 原队列已经执行shuffle，恢复不得再次随机排列。mixed按原游标确定题型；未确认选项、输入、揭示状态和弹窗丢弃，干扰项可按同一算法重建。
- 定义不可变；视图偏好可按预期游标更新，拒绝陈旧更新。答案以题位回执为权威，保留原payload/时间/日期/质量/错因/收录选择。旧remembered映射quality4/1。
- active/paused→completed或abandoned；完成不可回退，放弃不删学习事件或答案。首题前注册不增加会话计数。
- 生命周期：不自动物理删除任何会话、队列、回执或outbox；放弃只变状态，已完成记录保留以保障无限期幂等重放。列表有界，未来物理归档需独立备份/墓碑策略，不能删除待办或可恢复会话。
- legacy owner仍保留拒绝自动接管；完整应用继续入口与实际进程续练属于C2/C3，本轮不冒充其验收。
- 不启用AI、不访问真实用户库、不改变产品版本、不清理历史文案债务。

## 实现结果
- 新增`PracticeRecoveryContext`/`PracticeRecoveredSession`/`PracticeRecoveredAnswer`。定义格式v2不可变，支持原始定义直接恢复；稳定身份和临时内容、来源书集合/explicit queue或轮换范围、标题副标题、已洗牌队列及轮换参数均保存。视图固定五项偏好，严格校验题型和布尔值。
- `practice_session_recovery`与模块schema2由现有安全备份前置的writer事务创建/迁移；不修改应用user_version。v1会话没有该记录，列表返回`legacy_context_missing`，读取明确失败且保留原始数据，不能事后为已答旧会话补造上下文。新格式或损坏记录拒绝解析。
- 恢复读取事务核对定义/队列表/游标/记住数/所有连续回执，再按原ID、词书、UID、词面与collection身份解析内容；先确认ID存在，避免hydrate回退错配。临时词和重复题位原样恢复，当前同身份内容可采用最新值。
- 页面初始化微任务开始保存首题前快照，答题提交屏障内再次确保定义注册成功；初始失败使用已有答题失败/原命令重试路径。每次确认回执包含固定quality4/1、实际题型、当前偏好与原收录/错因/时间；新设置按预期游标写入，陈旧更新拒绝。未确认输入/揭示/选项/弹窗不恢复。
- AppState提供`preparePracticeRecovery`、`updatePracticeRecoveryView`、`setPracticeRecoveryStatus`、`listPracticeRecovery(limit≤50,offset)`、`readPracticeRecovery`；读取不增加答案/事件/历史。返回可恢复引擎快照，已放弃会话拒绝生成该快照；末题状态与答案/历史同事务完成，旧回执重放不改视图或重复历史。
- 生命周期无自动物理删除；放弃只变状态，待办继续按原已提交意图处理，删除任务仍遵循B1顺序。完成不可回退，暂停/放弃不删答案/进度。页面暂停尽力保存；即使状态仍active，权威游标与已确认回执不变。元数据/回执归档需后续独立备份和墓碑策略。
- 同应用worker关闭清理失败时，等待确切退出、重新获取互斥核实后才能清理lease和创建备份；不恢复旧UUID owner。注册仅缓存当前一份上下文，关闭/新worker时失效，不逐题重发定义或hydrate整库。
- 原AppState/页面已经超出文件规模建议，本轮只增加编排并拆出独立恢复part，不以机械搬文件扩大范围。

## 验证命令与结果（2026-10-31）
- 新增15项：`test/practice_session_recovery_test.dart`13项，`test/app_state_durable_practice_test.dart`新增2项；现有真实页面补首题前持久快照/零计数、提示默认偏好持久化和销毁期间保存断言。
- `flutter test --no-pub test/practice_session_recovery_test.dart test/app_state_durable_practice_test.dart test/practice_session_writer_test.dart test/practice_writer_ownership_test.dart test/practice_atomic_persistence_test.dart --reporter expanded`：73项通过、退出0，`build/learning-491-final-target.log`。
- `flutter test --no-pub --reporter expanded`：1191项通过、1项opt-in采样跳过，271秒、退出0，`build/learning-491-full.log`。后续上下文注册缓存/恢复工厂/偏好收口另以29项恢复与状态（`learning-491-final-read.log`）、7项practice session UI smoke（`learning-491-ui-final.log`）及1项真实提示偏好/离开页面（`learning-491-view-final.log`）复验，均退出0。最终补回执quality必须为整数的损坏数据校验，13项恢复回归再次通过（`learning-491-receipt-final.log`），相应2文件分析无问题；不改变有效答案语义。
- `dart analyze <build/learning-491-dart-files.txt列出的19文件>`：0 error/warning、37条既有info，退出0，`build/learning-491-analyze-final.log`；相同文件`dart format --output=none --set-exit-if-changed`：19文件0 changed。最初新增lint和多余cast已修正，不计入最终通过证据。
- `$env:CARGO_BUILD_JOBS='2'; flutter build windows --release --no-pub`：两次通过，最终99.4秒、退出0，`build/learning-491-windows-final.log`；产物`build/windows/x64/runner/Release/xianyushengxi.exe`。最终app.dill晚于提示默认偏好代码改动，后续仅括号格式收口未变语义。
- `node scripts/audit_i18n_placeholders.js`：16339 key，missing/mismatch/missingParams均0；`node scripts/maintain_i18n_catalog.js --limit 20`：fatal均0，3505潜在未引用/417旧source为原有债务不清理。旧helper与catalog Dart插值扫描无匹配（rg退出1）。新增key 0、退休0，七语言catalog/registry未改。
- 初次真实Widget测试因新初始化异步落在fake async区而阻塞，人工中断对应命令（退出1），改为runAsync驱动初始保存；另修复AppState销毁后仍启动暂停写入的竞态。最终真实页面与全量均通过，不将中断命令作为成功证据。
- 所有数据库为临时真实结构SQLite；迁移失败回滚DDL/版本、坏格式保留、v1降级、删除/替换词拒绝、重复/临时词、收录选择、状态终结与同应用孤儿清理均有回归。未访问真实用户库，不改产品范围或1.0.2+3版本。5份相关文档83个本地链接有效，差异检查通过。

## 下一步与明确未验
- 484-C1完成；下一项C2：单一继续入口、多个未完成会话选择、原ID/队列加载到实际页面、明确放弃/取消恢复/内容变化交互；使用本轮原始定义工厂和已确认回执，不重新shuffle或重复start计数。
- C3真实应用入口的进程退出/重启、worker强制故障、系统中断与备份恢复闭环仍待。纯引擎/SQLite重开/AppState重建不等同于整应用续练。
- Android真机/低端设备/50k真实样本仍未验；不宣称性能提速、不启用外部AI、不全局清理缓存或历史文案债务。
