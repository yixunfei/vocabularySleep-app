# 计划518：安全备份后台快照与性能治理

- 日期：2026-11-02
- 状态：已完成（桌面响应性治理；设备性能独立待验）
- 上游：[PLAN_453](PLAN_453_学习与练习深入优化执行计划.md)、[PLAN_500](PLAN_500_学习链路分段追踪与慢帧归因.md)

## 目标与步骤
1. 将SQLite完整快照、凭据剥离和校验移出UI isolate，保留备份门禁。
2. 覆盖WAL/DELETE、未提交事务、writer、锁超时、并发、失败清理及销毁边界。
3. 接入既有服务和AppState屏障，测量响应性与总耗时，完成回归及正式构建。

## 实现与风险
后台只读源VACUUM INTO、唯一暂存目录、活动writer拒绝、secure_delete凭据擦除及完整性检查，成功才发布。服务首次await前互斥备份/恢复、拒绝未提交事务、延后销毁；保留reason解析。坏playConfig失败关闭。只清理本次暂存，不碰原库或旧备份；不改schema、SM-2、答案事务或旧迁移兼容。

第二次VACUUM经归因后移除：首次VACUUM INTO去除源空闲页，secure_delete擦除更新后旧字节；完整性检查保持。收益是调用线程响应性，总等待因新增检查而增加，不能宣称冷进入提速。Android真机与50k样本保留外部门槛。

## 已验证
- 后台组件9项真实SQLite：WAL/DELETE、密钥字节无残留及源配置保持、坏配置、活动lease、未提交事务、并发3快照、缺失源、独占锁主线程释放和5秒超时清理/重试。
- 服务7项：reason/恢复、重叠备份/恢复互斥、准备阶段销毁、坏配置重试、原始未提交事务保持、恢复首次await门禁、16MiB运行中销毁后快照完成再关闭连接。
- 既有联合73项；移除重复VACUUM后专项44项；新增服务生命周期专项7项通过，日志build/learning-518-no-second-vacuum.log、learning-518-lifecycle.log。
- 10文件dart analyze无问题，dart format 0 changed；i18n新增/退休0，未触达catalog/用户文案/AppI18n调用，不做历史文案清理。
- Windows原生Profile 15k/30冷轮及driver退出0，最终60回执/outbox0/lease0/integrity ok。AOT同库交替12对去前2对：旧同步/新后台调用线程间隔p95为341.697/33.098ms，总耗时341.646/812.501ms。报告与原始证据哈希见[性能报告](../docs/learning/LEARNING_BACKUP_PERFORMANCE_20261102.md)。不是Android或严格独占主机证据。

## 发现与独立修复
初次全量在七日预览凌晨UTC/本地日期分桶失败，单跑复现；由[PLAN_519](PLAN_519_七日预览UTC本地日期一致性.md)独立修复，未放宽断言。中间全量1514通过/2跳过仅对应当时版本；最终测试增加运行中销毁场景后重新执行，不沿用中间结果。

## 最终收口
- `flutter test --no-pub --reporter expanded`：1515通过、2 opt-in跳过，4分53秒，退出0；build/learning-518-519-final-tests.log。
- `flutter build windows --release --no-pub -t lib/main.dart`：141.8秒通过；进程级CARGO_BUILD_JOBS=2、LIBCLANG_PATH=D:/env/libclang/clang/native。
- 复用scripts/tooling-env.ps1与android-native-env.ps1：`flutter build apk --debug --no-pub --target-platform android-arm64 -t lib/main.dart`，40.4秒通过。两份日志为build/learning-518-519-windows-release.log、learning-518-519-android-debug.log。
- APK SHA256=baafdc76ffac7058dca0f706314a675a4d3e78edede5694491f5a11bb68aef17；ZIP/ELF/kernel确认新后台组件存在、无integration_test入口、catalog字节一致，aapt核对1.0.2+3/SDK24/36。ARM64目标Debug仍含3ABI，不称单ABI发行包。
- 原517正式包保留build/recovery-518-before/app-debug-before.apk，哈希f8a7286bd18f47bc6b26bac85e8e6118425bc4a33d9da35c0b240d4c4d4596e0未变。Windows当前产物为build/windows/x64/runner/Release，不更新旧dist。
- 计划/报告本地引用与git diff --check通过。核对PROJECT_DOMAIN：无范围变更，1.0.2+3保持。未清理无关用户改动、原生缓存、旧数据或其他项目；仅本地提交，不推送。

## 下一步
本切片完成后台化及桌面响应性证据；总等待仍有完整性检查成本。继续主计划Android备份/所有权/应用DELETE与真机交互性能门禁，50k真实样本和真实AI服务仍待；旧迁移兼容按用户指示暂缓，AI在线默认关闭。
