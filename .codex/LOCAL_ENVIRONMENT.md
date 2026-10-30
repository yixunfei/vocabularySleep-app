# 本机开发环境（2026-10-30）

本文件为本机说明，不替代项目技术契约或发布门禁。跨机器优先通过 PATH、环境变量和项目脚本定位工具，历史日志里的盘符不是当前默认值。

- 当前工作区：`K:\workspace\vocabularySleep-app`。原项目盘 L: 已改为 K:，原 Docker/备份盘 M: 已改为 L:。
- Docker 服务资源根：L:/docker_space；当前引擎数据：L:/docker_space/desktop-20261030。本机 context 为 desktop-linux，不批量启动旧业务服务。
- GRADLE_USER_HOME=E:/gradle-cache；Maven 本地仓库 D:/mvn_rep。工具与镜像配置是本机设置，不写死到业务源代码。
- Flutter 3.44.1 / Dart 3.12.1：`D:/env/Flutter/flutter`；JAVA_HOME=`D:/env/JDK21`（21.0.13）。Android 编译/目标 SDK 36，最低 API 24，NDK 28.2.13676358；SDK=`C:/Users/yixun/AppData/Local/Android/Sdk`，已安装 Build Tools 35.0.0/36.0.0。本项目 Gradle JVM 字节码目标为 17，不等于主机 JAVA_HOME 必须为 17。
- Visual Studio Community 2022 17.14.44，Windows SDK 10.0.26100.0；`CMAKE_BIN`/PATH 解析到 `D:/env/CMake/bin/cmake.exe`。构建脚本可引导 NuGet 到 `C:/Users/yixun/.local/bin/nuget.exe`；该文件已由本轮脚本下载。
- Rust/Cargo 已在 PATH；本项目 FJS Windows 构建使用 stable。`LIBCLANG_PATH=D:/env/libclang/clang/native`，目录存在。无需复制旧 C 盘缓存或临时 wrapper。
- `flutter doctor -v`：Android、Windows、VS、网络检查通过；唯一告警为恢复的 Flutter SDK remote 显示 `unknown source`，不通过伪造 FLUTTER_GIT_URL 隐藏。不影响本轮测试；将来升级 SDK 前先核对其来源。
- 2026-10-30 跨项目恢复已验收 ARM64 debug APK；本轮核对现存 `build/app/outputs/flutter-apk/app-debug.apk` SHA-256 为 `22ad359b0dc10f4d90fe4f8921a015907394706a3fc0df3d859a21007961c300`，与恢复清单一致。该包早于本轮代码改动，不代表新代码已通过 Android 构建或真机业务验收。

## 当前入口

- [PLAN_453](../plans/PLAN_453_学习与练习深入优化执行计划.md)：唯一当前进度入口，先读顶部日期摘要。
- [PLAN_479](../plans/PLAN_479_重装后复核与练习生命周期收尾.md)：本轮环境、回归、Windows 构建结果与剩余限制。
- [README](../README.md)：开发和构建命令；[开发指南](../docs/learning/LEARNING_PRACTICE_DEVELOPMENT_GUIDE.md)：学习/练习技术边界。
- 当前没有连接 Android 真机；`flutter devices` 仅列 Windows、Chrome、Edge。既有模拟器启动验收不能代替低端真机性能采样。

## 本轮恢复措施

- Windows `CMakeCache.txt` 仍引用旧 `L:/workspace/vocabularySleep-app`。本轮将整个 `build/windows` 原样移至 `build/recovery-20261030/windows-before-rebuild`，再于 K: 下重建；旧原生缓存保留可回退。
- 本轮新代码 **Windows Release 构建通过**，产物在 `build/windows/x64/runner/Release/`。初次构建失败后，定向保留并重建了 Brotli/Zstd 不完整缓存；最终命令为进程设置 `CARGO_BUILD_JOBS=2` 后执行 `flutter build windows --release --no-pub -v`。未修改全局 Rust 配置，旧 `dist/windows` 不代表本轮产物。
- 最终 Flutter 1055 tests、Node 24 tests 通过；analyze 仍有原有 4 warning/132 info，具体边界见 PLAN_479。
- 原有 tracked 差异与状态保存在 `build/recovery-20261030/pre-existing.patch` 和 `pre-existing-status.txt`；无关词库、翻译脚本、报告和 `.zcode` 保留原样。
- 验证日志位于 `build/recovery-20261030/`（不入 Git），长期结论同步到 PLAN_479 和 changelog；不把 `-DryRun` 输出当作真实构建通过。

## 清理与恢复

保留源素材、未提交改动、计划/评审证据、签名材料及业务数据。无引用的临时日志由本轮清理清单记录并可回退；不要清空整个 .r 或 .tmp-evidence，这些目录可能仍含有效原生依赖和测试证据。

跨项目恢复与验收记录：C:/Users/yixun/Documents/Codex/2026-10-30/da/outputs/恢复状态.md。
