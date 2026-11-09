# 计划 628：学习练习复核与 v1.0.3 发布

- 日期：2026-11-09
- 状态：代码和发行产物验收通过，公开状态以 GitHub Release 为准

## 步骤

1. 复核学习计划、题目生成、会话写入/恢复和词库分页，优先检查数据一致性、异步代次及边界输入。
2. 复现可确认的缺陷并补针对性回归；保持已暂停的数据迁移边界。
3. 运行专项和全量测试、i18n 检查及正式双端发布构建，校验签名、版本和附件哈希。
4. 完成变更日志与进度记录，提交并推送 main，创建标签与 GitHub Release。

无物理设备时单列设备验收缺口。升级沿用上一版本的签名身份，产物和签名配置留在 Git 工作树之外的本地发行路径或忽略目录。

## 缺陷与回归

- 并发追加任务词出现写入屏障空转和反向移除风险。空 outbox 不再开启恢复屏障，追加模式在实际写入点检查已存在状态，单词切换入口保持原行为。
- 任务或收藏写入回滚后，批量返回值仅计入成功项。真实 SQLite 夹具覆盖并发和注入失败。
- 弹窗等非不透明路由遮挡时，两处今日计划入口都暂停加载。Widget 夹具覆盖确认中被遮挡、旧回包作废及返回后正常启动。
- 自然日差与目标期限偏移按日历计算，保留期限当天的既有零天约定。暂停新词配额始终返回零。
- 同轮复核题型生成、当日计划、恢复写入和分页缓存的状态边界。无数据库 schema 或数据迁移改动。

## 验证

- Flutter：专项 105 通过。全量 `flutter test --no-pub --reporter expanded` 1801 通过、26 条件跳过。Node 24、Python 70 通过。
- 修改文件分析 0 错误和警告，5 条既有 info。Dart 格式与 `git diff --check` 通过。
- i18n 新增/退休均为 0。`node scripts/audit_i18n_placeholders.js`、`node scripts/maintain_i18n_catalog.js --limit 20`、旧 helper 与 Dart 插值扫描通过。既有 3520 未引用、417 陈旧 source、15 退休候选保留。
- Windows 两次 CMake 安装遇 ONNX DLL 复制权限问题。按原依赖复制并核对 SHA256 后，`cmake --install build/windows/x64 --config Release` 通过，版本为 1.0.3+4。
- Android 首次使用项目 Gradle 目录时缺少 Kotlin DSL 缓存元数据。重试使用已配置的 E:/gradle-cache，沿用原签名。
- ADB 无物理设备。本轮设备触控、读屏、IME 和性能未验。旧数据迁移保持暂停。

## 发行产物

- 最终 Android `assembleRelease` 54 秒、`bundleRelease` 55 秒，正式入口 `lib/main.dart`。离线构建用本地 init 脚本将 Flutter 集成测试动态依赖解析至 1.2.0，并从 Google Maven 与配置的 Flutter 镜像补齐缺失的指定版本文件；未改仓库依赖版本。
- 初版 AAB 暴露只含插件、缺 Flutter AOT 的 x86_64 切片。修复仅作用于显式排除 Android x64 的 Release 构建。发行脚本拒绝额外 ABI，修复前归档触发拒绝，重建后三个 Android 产物均通过原生库检查。
- APK 分别为 arm64-v8a 2004 与 armeabi-v7a 1004，AAB 为 build 4，版本均为 1.0.3，SDK 24/36。三包签名有效且与 v1.0.2 证书 SHA256 一致。
- Windows FileVersion/ProductVersion 均为 1.0.3+4，89 个 ZIP 文件逐项与构建目录比较 SHA256。四个产物 CRC 通过，本机目录 `dist/release-1.0.3/`。
- 远端验收入口：[GitHub Release v1.0.3](https://github.com/yixunfei/vocabularySleep-app/releases/tag/v1.0.3)。
