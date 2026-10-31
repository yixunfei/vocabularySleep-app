# 计划 490：练习写入所有权与孤儿租约恢复

## 基本信息
- 创建日期：2026-10-31
- 状态：已完成（C1所有权子切片，C1整体部分完成）
- 负责人：Codex
- 上游：PLAN_453 / PLAN_484 的484-C1（所有权子切片，C1保持部分完成）

## 目标和步骤
1. 为原生writer引入独立SQLite旁路库的EXCLUSIVE事务锁，父isolate持有直至确切worker退出；跨连接/跨进程互斥，进程终止由OS释放，不依赖PID或超时。
2. 仅新协议owner携带版本前缀；获得互斥锁后，启动在schema/旧投影写入前事务核实并回收新协议孤儿lease。旧UUID owner缺证据拒绝自动恢复；过新/损坏schema同样拒绝，不清空表。
3. writer启动失败/退出/关闭均释放资源；回收前后注入故障与活跃竞争验证；真实临时库DELETE/WAL独立进程退出与重开验证。
4. 全量回归、目标分析、原生构建；先changelog再回写当前进度并本地提交，不推送。

## 风险与边界
- 互斥旁路库与业务库同目录，路径解析实际文件，禁止持有者运行期间删除/替换旁路库。不把它放在临时目录，不按文件存在性判断所有权。
- 新协议标记只由持有互斥锁的writer写入；恢复器获得相同锁才可回收。锁在release lease后仍持有，防止空闲worker与恢复器争用。
- 此协议保护练习writer/恢复，不宣称全应用多实例的所有词库编辑均已串行化。
- 本轮不迁移账本v1或猜造缺失快照，不提供继续入口。完整元数据、迁移/读取API、记录保留生命周期继续作为C1剩余任务；C2/C3与真机验收未完成。
- 不修改用户真实库，不启用AI，不做全局清理；i18n新增/退休均0，沿用现有错误提示。

## 实现结果
- `PracticeWriterOwnership`持有与实际业务库路径相邻的`.practice-owner.sqlite`旁路库，以DELETE模式的EXCLUSIVE事务互斥；解析实际路径避免普通路径别名产生第二把锁。文件存在与否不代表占用状态。
- 父isolate拥有锁，worker持有业务库连接；只有父端已经获得锁才会构造`sqlite-mutex-v1:<UUID>` owner。业务库孤儿核实在worker执行，避免把业务锁等待搬回UI线程；父端直到exit通知并完成同owner清理后才释放锁。
- 原生`_openDatabase`在设置journal mode、schema迁移/初始化及旧投影写入之前执行恢复。仅接受账本v1、单行id=1、合法writing与已知owner格式；DELETE与确认同事务，失败整事务回滚。未知/旧协议保留且明确失败，不按PID、旧时间或过期时间抢占。
- worker启动失败不再提前关闭exit port；启动/退出均释放锁。原生打开失败关闭连接；锁冲突解除后同一个AppDatabaseService对象可以重新init，不再重复赋值late final路径。
- 未迁移账本schema/user_version，不改答案/回执/任务表、产品范围或版本。旧v1会话仍只有标题/ID队列/游标/回执，不能据此臆造完整恢复上下文。

## 验证命令与结果（2026-10-31）
- `flutter test --no-pub test/practice_writer_ownership_test.dart test/practice_session_writer_test.dart test/app_state_durable_practice_test.dart test/practice_atomic_persistence_test.dart --reporter expanded`：58项通过，退出0，`build/learning-490-final-target.log`。
- 最终将四项跨进程回归改为同一初始化失败对象在进程退出后重试；`flutter test --no-pub test/practice_writer_ownership_test.dart --reporter expanded`：9项通过，退出0，`build/learning-490-retry.log`。测试启动纯Dart协议子进程，实际调用新的互斥实现；临时真实结构库覆盖DELETE/WAL、活跃持锁拒绝、强制进程退出、未提交事务回滚、原记录保留与原生启动恢复。
- 其他覆盖：同进程双连接与idle lease、legacy/损坏/未来owner拒绝、未来schema拒绝、删除故障回滚重试、坏备份启动失败后锁释放且不删另owner。最初一次编译发现抽取后的静态方法缺少类限定，修正后重跑；失败命令不作通过证据。
- `flutter test --no-pub --reporter expanded`：1176项通过、1项opt-in采样跳过，268秒、退出0；`build/learning-490-full.log`。
- 7个本轮Dart文件`dart analyze`无问题、退出0；`dart format --output=none --set-exit-if-changed <同7文件>`：0 changed。
- `$env:CARGO_BUILD_JOBS='2'; flutter build windows --release --no-pub`：Windows Release通过，105.5秒、退出0，`build/learning-490-windows.log`。
- i18n新增key 0、退休key 0。`node scripts/audit_i18n_placeholders.js`：16339 key，missing/mismatch/missingParams均0；`node scripts/maintain_i18n_catalog.js --limit 20`：fatal均0；旧helper/catalog插值扫描无匹配（rg退出1）。3505潜在未引用与417旧source保留，不清理历史债务。
- 已核对PROJECT_DOMAIN，原学习练习范围及1.0.2+3版本不变。所有测试使用临时库，不改真实用户库；5份相关文档81个本地链接有效，差异检查通过。

## 剩余C1与交付边界
- C1仍为部分完成。下一子切片先定义版本化完整恢复上下文（来源/范围/稳定身份/题型模式轮换/质量与收录选择），再实现首题前快照保存、事务迁移、实际读取API和记录/回执/outbox保留策略；模块schema升级时同步调整本协议的已知版本验证，不放宽为任意版本。
- legacy owner没有互斥持有证据，继续保留并要求显式恢复；不自动将旧标记改写成新owner。完整恢复迁移应纳入这一兼容边界并先验证安全备份。
- 尚未验收真实应用入口进程退出/续练、worker运行中强制销毁、Android设备、50k真实性能；本轮独立协议进程不加载Flutter应用，不代表C3。需要继续验证清理被业务锁拒绝后的同应用内恢复，以及全应用其他多实例写入边界。
- 互斥使用[SQLite官方锁语义](https://www.sqlite.org/lockingv3.html)，依赖SQLite跨连接/线程/进程锁。旁路文件不保存学习数据，不与业务库一起重命名/恢复；应用运行时不得删除/替换它。
