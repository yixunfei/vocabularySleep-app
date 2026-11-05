# 本机开发环境（2026-11-01核对，重装恢复记录保留）

本文件为本机说明，不替代项目技术契约或发布门禁。跨机器优先通过 PATH、环境变量和项目脚本定位工具，历史日志里的盘符不是当前默认值。

- 当前工作区：`K:\workspace\vocabularySleep-app`。原项目盘 L: 已改为 K:，原 Docker/备份盘 M: 已改为 L:。
- Docker 服务资源根：L:/docker_space；当前引擎数据：L:/docker_space/desktop-20261030。本机 context 为 desktop-linux，不批量启动旧业务服务。
- GRADLE_USER_HOME=E:/gradle-cache；Maven 本地仓库 D:/mvn_rep。工具与镜像配置是本机设置，不写死到业务源代码。
- Flutter 3.44.1 / Dart 3.12.1：`D:/env/Flutter/flutter`；JAVA_HOME=`D:/env/JDK21`（21.0.13）。Android 编译/目标 SDK 36，最低 API 24，NDK 28.2.13676358；SDK=`C:/Users/yixun/AppData/Local/Android/Sdk`，已安装 Build Tools 35.0.0/36.0.0。本项目 Gradle JVM 字节码目标为 17，不等于主机 JAVA_HOME 必须为 17。
- Visual Studio Community 2022 17.14.44，Windows SDK 10.0.26100.0；`CMAKE_BIN`/PATH 解析到 `D:/env/CMake/bin/cmake.exe`。构建脚本可引导 NuGet 到 `C:/Users/yixun/.local/bin/nuget.exe`；该文件已由本轮脚本下载。
- Rust/Cargo 已在 PATH；本项目 FJS Windows 构建使用 stable。本机已安装aarch64-linux-android及x86_64-linux-android targets，后者由PLAN_510补装。`LIBCLANG_PATH=D:/env/libclang/clang/native`，目录存在。无需复制旧 C 盘缓存或临时 wrapper。
- 2026-10-30的`flutter doctor -v`：Android、Windows、VS、网络检查通过；恢复的 Flutter SDK remote 显示 `unknown source`，不通过伪造 FLUTTER_GIT_URL 隐藏。2026-11-01 `flutter --version`再次确认Flutter3.44.1/Dart3.12.1与unknown source；将来升级 SDK 前先核对来源。
- 2026-10-30恢复的ARM64 Debug APK已保存在`build/recovery-510-android-cmake/app-debug-before.apk`，SHA-256仍为`22ad359b0dc10f4d90fe4f8921a015907394706a3fc0df3d859a21007961c300`。PLAN_510/511当时的`build/app/outputs/flutter-apk/app-debug.apk`已由PLAN_510重建为正式lib/main.dart入口、ARM64目标Debug产物，SHA-256为`e3025ba47fb0e7f45abd59381e8ae78684c62193d0d76fd3e612275ee03f843a`；实际Debug多ABI列表及检查见证据JSON，真机运行另验。
- PLAN_512已将上述510/511正式APK保留至`build/recovery-512-before/app-debug-before.apk`，旧哈希e3025ba47fb0e7f45abd59381e8ae78684c62193d0d76fd3e612275ee03f843a不变。当前`build/app/outputs/flutter-apk/app-debug.apk`已用正式lib/main.dart入口、ARM64目标Debug重新构建（63.0秒），新SHA-256为`5311638749cf1fa82245cdebf348e20fc934b0b0891f46978e1de1afbc680449`；ZIP/ARM64 ELF/kernel/七语言资产及版本1.0.2+3、SDK24/36检查通过。Debug仍含三种ABI，不当作单ABI发行包；本轮未启动模拟器或追加进程/真机验收。Windows Release同步100.7秒通过，完整边界见PLAN_512。

## 当前入口

- [PLAN_453](../plans/PLAN_453_学习与练习深入优化执行计划.md)：唯一当前进度入口，先读顶部日期摘要。
- [PLAN_479](../plans/PLAN_479_重装后复核与练习生命周期收尾.md)：本轮环境、回归、Windows 构建结果与剩余限制。
- [PLAN_510](../plans/PLAN_510_Android隔离构建与练习进程恢复验收.md)：Android模拟器三进程基础续练、测试导出协议及正式入口ARM64 Debug构建/哈希。
- [PLAN_511](../plans/PLAN_511_Android保存锁失败与原答案重试验收.md)：实际Android写锁code5、原答案重试与后续三进程/报告再练，当时正式包已核对。
- [PLAN_512](../plans/PLAN_512_学习目标范围一致性与取消入口.md)：目标范围一致性与取消入口，当时产物与验证边界。
- [PLAN_513](../plans/PLAN_513_目标建议计划设置与七日预览.md)：目标建议/完整设置/七日预览，当时Windows Release/Android正式Debug产物及功能验收边界。
- [PLAN_514](../plans/PLAN_514_未完成练习学习日与今日统计接入.md)：未完成/跨日练习学习习惯统计，当前Windows Release/Android正式Debug产物及功能验收边界。
- [README](../README.md)：开发和构建命令；[开发指南](../docs/learning/LEARNING_PRACTICE_DEVELOPMENT_GUIDE.md)：学习/练习技术边界。
- 当前没有连接Android真机。PLAN_510使用Medium_Phone_API_37.0的独立只读emulator-5584（API37/x86_64、375×812dp、飞行模式），完成后已关闭；emulator-5582属于其他项目，未修改或关闭。模拟器功能证据与低端真机性能采样分开。

## 2026-10-30恢复措施

- Windows `CMakeCache.txt` 仍引用旧 `L:/workspace/vocabularySleep-app`。本轮将整个 `build/windows` 原样移至 `build/recovery-20261030/windows-before-rebuild`，再于 K: 下重建；旧原生缓存保留可回退。
- 本轮新代码 **Windows Release 构建通过**，产物在 `build/windows/x64/runner/Release/`。初次构建失败后，定向保留并重建了 Brotli/Zstd 不完整缓存；最终命令为进程设置 `CARGO_BUILD_JOBS=2` 后执行 `flutter build windows --release --no-pub -v`。未修改全局 Rust 配置，旧 `dist/windows` 不代表本轮产物。
- 最终 Flutter 1055 tests、Node 24 tests 通过；analyze 仍有原有 4 warning/132 info，具体边界见 PLAN_479。
- 原有 tracked 差异与状态保存在 `build/recovery-20261030/pre-existing.patch` 和 `pre-existing-status.txt`；无关词库、翻译脚本、报告和 `.zcode` 保留原样。
- 验证日志位于 `build/recovery-20261030/`（不入 Git），长期结论同步到 PLAN_479 和 changelog；不把 `-DryRun` 输出当作真实构建通过。

## 2026-11-01 Android验证

- 旧Android CMake的release/3l2l3fr2仍指向原L:。已将build/.cxx及app/intermediates/cxx下对应的两处目录定向保存在`build/recovery-510-android-cmake`，未清空其他原生缓存。
- 原生构建使用scripts/tooling-env.ps1和android-native-env.ps1，将NDK标准头加入进程级C_INCLUDE_PATH，CARGO_BUILD_JOBS=2；不改全局Rust配置。最终正式入口ARM64 Debug构建60.9秒通过，SDK24/36、1.0.2+3，Flutter/FJS的ELF架构与kernel入口检查通过。
- Android三PID完整证据及原始APK/数据库/tar在`build/android_practice_process_runs/efc5049f411b46078cbd5da42bcfe055`；长期JSON与截图在`docs/learning/android_510/`。Flutter全量1423项通过（2项opt-in跳过）、Python26项通过；本轮未重建Windows发布包，Windows既有验收保持原切片事实。
- 随后的PLAN_511写锁验收在`build/android_practice_process_runs/dc31eff80e3b49578022615da774b4db`通过，长期证据在`docs/learning/android_511/`；当前正式入口ARM64 Debug再次构建21.8秒通过，哈希仍为e3025ba47fb0e7f45abd59381e8ae78684c62193d0d76fd3e612275ee03f843a。最新Flutter全量1423项通过（2 opt-in跳过）、Python28项通过。测试实例5584已关闭，其他项目5582未动；精确事务故障与真机/性能仍待。

## 2026-11-01 PLAN_513功能与产物

本轮PLAN_513最终Flutter全量1486项通过（2项opt-in跳过），37项功能专项及15文件分析/格式/i18n审计通过。Windows Release81.1秒、正式lib/main.dart入口ARM64目标Android Debug41.1秒构建通过；ZIP/ELF/kernel/七语言CSV与aapt核对版本1.0.2+3、SDK24/36，新APK SHA-256为`544f3c5eaadf640fd48a2700e20bf7770a6be6c6566397999cdeaccfe06f245d`。Debug包仍含三个ABI，不宣称单ABI发行包。原512 APK已保留在`build/recovery-513-before/app-debug-before.apk`，旧哈希5311638749cf1fa82245cdebf348e20fc934b0b0891f46978e1de1afbc680449不变；本轮未新增模拟器/真机进程验收，旧缓存、原数据及他项目保持。

## 2026-11-01 PLAN_514统计与产物

PLAN_514学习习惯读取既有每日提交台账，未完成/结束会话计学习日，跨日和历史交叠不重复归账。新增11项真实SQLite/页面回归，联合87项及全量1497项通过（2 opt-in跳过），8文件分析0 error/warning、5条既有info，i18n新增/退休0且审计通过。Windows Release101.1秒、正式lib/main.dart入口ARM64目标Android Debug91.0秒构建通过；ZIP/ELF/kernel/文案资产与aapt核对版本1.0.2+3、SDK24/36，新APK SHA-256为`49c76d740ad560244fdd8edc284d72afbeaf33b1acadb6c16b3c18e26ccafecc`。Debug仍含三个ABI，不宣称单ABI发行包。

原513 APK已保存于`build/recovery-514-before/app-debug-before.apk`，哈希544f3c5eaadf640fd48a2700e20bf7770a6be6c6566397999cdeaccfe06f245d保持；未启动模拟器/真机或修改其他项目，不追加进程/设备性能结论。原资料与旧缓存保留，当前进度仍只从PLAN_453进入。

## 清理与恢复

保留源素材、未提交改动、计划/评审证据、签名材料及业务数据。无引用的临时日志由本轮清理清单记录并可回退；不要清空整个 .r 或 .tmp-evidence，这些目录可能仍含有效原生依赖和测试证据。

跨项目恢复与验收记录：C:/Users/yixun/Documents/Codex/2026-10-30/da/outputs/恢复状态.md。

## 2026-11-02 PLAN_516 Android故障验收

专用Learning_Plan516只读模拟器5584完成before/transaction/ack/consumed四项精确断点终止及生产恢复，已关闭；原5554保留。证据见PLAN_516和docs/learning/android_516。正式入口ARM64目标Debug重建23.0秒通过，SHA256=f8a7286bd18f47bc6b26bac85e8e6118425bc4a33d9da35c0b240d4c4d4596e0，版本1.0.2+3、SDK24/36，Debug仍含三个ABI。原514包保留build/recovery-516-before/app-debug-before.apk；未改生产代码，不新增真机或性能结论。

## 2026-11-02 PLAN_517末题恢复

专用5584完成三进程末题确认丢失恢复并关闭；2回执/2事件/历史1/outbox0、导出完整性ok。正式入口ARM64目标Debug20.1秒通过，新APK哈希与516完全相同（f8a7286bd18f47bc6b26bac85e8e6118425bc4a33d9da35c0b240d4c4d4596e0），版本/SDK/ABI边界不变。原516包保留build/recovery-517-before/app-debug-before.apk。证据见PLAN_517。

## 2026-11-02 PLAN_518/519产物

后台安全备份与UTC预览分桶修复最终全量1515通过/2 opt-in跳过、10文件分析无问题；Windows Release141.8秒与正式入口ARM64目标Android Debug40.4秒通过。APK SHA256=baafdc76ffac7058dca0f706314a675a4d3e78edede5694491f5a11bb68aef17，版本1.0.2+3、SDK24/36；含新后台组件且无测试入口，Debug仍含3ABI。原517包保留build/recovery-518-before/app-debug-before.apk，旧哈希f8a7286bd18f47bc6b26bac85e8e6118425bc4a33d9da35c0b240d4c4d4596e0保持。

15k/30冷轮原生Profile通过，原始证据在build/practice_process_runs/backup518-64f1b13179d2433ca668bb963c69f9d0，长期摘要在docs/learning/performance_518。同库AOT主线程间隔下降但总等待增加，详见性能报告；不是Android真机结论。未启动新的模拟器，不干预其他项目；旧资料及缓存保留。

## 2026-11-02 PLAN_520 Android备份恢复

专用只读AVD5584完成375×667dp的后台快照/生产回滚/三进程恢复并关闭，原5554保持。三PID6566→6856→7118，快照1条/最终2条提交、历史1、目标7及完整性ok；证据见docs/learning/android_520。正式入口ARM64目标Debug22.7秒通过，新APK SHA256=1be827d8e65e757d70fbb0a8bfad61ebabc327d2cfc5ab0937cd0ae96e152a55，1.0.2+3/SDK24/36/Debug3ABI边界保持。原518包保留build/recovery-520-before/app-debug-before.apk。仅测试和文档，无生产修改；Python45项与Dart分析/格式通过，不新增Windows构建/Flutter单元全量/真机性能结论。

## 2026-11-02 PLAN_522 Android所有权

专用只读5584完成真实双进程竞争及主应用5101→5682→5988恢复，竞争PID5301锁拒绝且前后不变；最终2回执/2事件/历史1/outbox0及完整性ok。临时原生/kernel资源已恢复，5584关闭，原5554/5582保持。正式入口ARM64目标Debug36.9秒，SHA256=ac4a76960725f247c837954556d4a3e4a80b84f5ac7373979ae442651052b186，版本/SDK/Debug3ABI保持且无测试入口；原520包位于build/recovery-522-before/app-debug-before.apk。证据见PLAN_522与docs/learning/android_522。

异常Gradle转换缓存3d00c7a08fafc5b69a6e59b207cffabe缺Flutter加载类，备份在build/recovery-522-gradle-transform；移开元数据后重建通过，被占用原JAR保留并复制留证，未停其他构建或全局清理。新增18项保护测试，Python63项通过，本轮不新增真机/Windows/Flutter单元全量结论。

## 2026-11-02 PLAN_524真实50k素材

当前S3无现成50k；已取得固定ECDICT版本并保留原CSV/许可证，样本位于K:/wordbook_samples/learning_524/en_zh_ecdict_real_50000.json。50,000条真实唯一词均逐条对应上游，SHA256=33232279d8ba053f8e4668da909702cedccf6038441e96f8db737474b77cdc5d。生产异步导入隔离库49.262302秒、50k/唯一词/无空词/integrity通过，库354263040 bytes；原始失败与成功库保留。详见PLAN_524及docs/learning/LEARNING_REAL_50K_BASELINE_20261102.md。设备性能另验，旧迁移兼容暂缓，不改内置15k或生产路径。

## 2026-11-02 PLAN_526搜索扫描优化

Windows Release84.6秒与正式入口ARM64目标Android Debug70.6秒通过。当前APK SHA256=1e77dd5aac0f248e7e23fe0f7a933ac12dfec03defe4312df780fe4af0aef74a，版本1.0.2+3/SDK24/36/Debug三ABI保持，ARM64 ELF/新查询函数/无测试入口核对通过；旧APK保留build/recovery-526-before/app-debug-before.apk。原生50k Profile30轮与独立库核对通过，全量1530通过3跳过、六文件分析无问题。未启动模拟器，不改变其他项目进程；真机与完整搜索呈现另验。当前进度仍以PLAN_453顶部为准。

## 2026-11-02 PLAN_527加载共享与归因

Windows Release92.4秒及正式入口ARM64目标Android Debug75.4秒通过；当前APK SHA256=108cb1c59eebb43ddd3bad016cfd459d138f1317b2154ea835b2bc4265cd5fb4，版本1.0.2+3/SDK24/36/Debug三ABI保持，新共享加载代码和无测试入口核对通过。旧526包保留build/recovery-527-before/app-debug-before.apk。四组原生50k证据与trace哈希见docs/learning/performance_527；默认全量1537通过3跳过、Python70，未启新模拟器或影响其他项目进程。下一步以PLAN_453顶部为准。

## 2026-11-02 PLAN_528今日计划计算

Windows Release124.0秒、正式入口ARM64目标Android Debug28.8秒通过，APK SHA256=9a6e3092c3b20ec0059171716e6ac3ca7d6edd58595c250c8a8dfc884ed478de，版本1.0.2+3/SDK24/36/Debug三ABI保持，ARM64 ELF及新预测选项/无测试入口核对通过。旧包保留build/recovery-528-before/app-debug-before.apk；构建后仅修正if括号lint，最终代码经分析及追踪测试。真实50k三组30轮与库核对、默认/追踪34项、全量1540通过3跳过。证据performance_528，主进度PLAN_453；无新模拟器或其他项目进程改动。

## 2026-11-02 PLAN_529查询与存储容量

首次K盘空间耗尽导致50k原生导入/trace失败，保留build/learning-529-trace.log及failed-root指针。本轮三份诊断数据库SHA核对后移L:/workspace/vocabularySleep-app-diagnostics/learning529-query（映射performance_529/archive-moves.json），未删历史/用户数据；新原生前后对照根目录L:/workspace/vocabularySleep-app-diagnostics/practice_process_runs，两组30轮及库核对通过。后续大样本优先该独立诊断目录，使用前检查容量。

Windows Release99.2秒、正式入口ARM64目标Android Debug26.9秒通过；APK SHA256=cebf2a92668477dd58215dadb0164ebb9f2bb75186fc3d57923520c6d5ae690c，版本1.0.2+3/SDK24/36/Debug三ABI与ELF/新索引/无测试入口核对通过。旧包在L:/workspace/vocabularySleep-app-diagnostics/recovery-529-before/app-debug-before.apk。全量1546通过3跳过，无模拟器或其他项目进程改动。主进度PLAN_453；导入回滚异常保真待下一切片。

## 2026-11-05 PLAN_530 Android补验

当前libclang来自D:/env/libclang/clang/native，缺配套资源头；cargokit目标专用BINDGEN参数会覆盖通用参数。正式ARM64构建本进程设置C_INCLUDE_PATH=C:/Users/yixun/AppData/Local/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/windows-x86_64/lib/clang/19/include、CLANG_PATH=同prebuilt目录/bin/clang.exe，CARGO_BUILD_JOBS=2后302.5秒通过，原生新库哈希链核对通过。不能只看Gradle退出0，须排除SEVERE/fatal error及旧缓存。APK SHA256=394577e31ce28295cc129627ec14977110034349818d6b84442a366ccf74798e；证据verification_530。未改全局环境/依赖缓存，未操作5554模拟器。

## 2026-11-05 PLAN_535 Android产物

正式入口ARM64目标Debug83.3秒通过，沿用本进程NDK C_INCLUDE_PATH/CLANG_PATH，无SEVERE/fatal；APK SHA256=946d8526a09d1ff573f26cb5c5d8610a7d82655c69292c90273ef4ab253d64a0，含PLAN_534/535发音代次字段、无测试入口、ARM64库与stripped哈希一致，1.0.2+3/SDK24-36/Debug三ABI。旧包L:/workspace/vocabularySleep-app-diagnostics/recovery-535-before/app-debug-before.apk保留，旧SHA394577e31ce28295cc129627ec14977110034349818d6b84442a366ccf74798e。全量1582通过3跳过，目标分析无问题；未操作模拟器，不宣称真机发声或其他ABI运行，证据verification_535。
