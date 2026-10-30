# 计划 479：重装后复核与练习生命周期收尾

## 基本信息
- **创建日期**：2026-10-30
- **状态**：已完成（本切片完成；PLAN_453 继续进行）
- **负责人**：Codex
- **所属主线**：[PLAN_453](PLAN_453_学习与练习深入优化执行计划.md)

## 目标
核对重装后的工具链、路径和工作区，重建可复现的验证基线；保留原有改动，复核并收尾练习自动加载及退出通知修复；纠正当前进度中的陈旧表述。

## 详细步骤
1. 读取规则、恢复记录、主计划及现有差异；保存变更前 patch 与状态到 `build/recovery-20261030/`。
2. 检查 Flutter/Android/Windows 工具链和脚本入口；运行 Flutter/Node 测试、静态分析与 i18n 审计，记录退出码。保留发现的旧 L: Windows 缓存，在 K: 重建。
3. 检查练习页面帧后加载的激活、词书切换及失败边界，补充必要回归并修复可复现问题；修复全量复验中发现的搜索测试日志清理竞争。
4. 更新 changelog、本机环境、README/领域说明和 PLAN_453 当前摘要；历史证据保留日期与原始结论。
5. 审查差异并提交本切片；不混入无关词库、脚本、报告或生成文件。

## 风险与边界
- 工作区原有练习修复、changelog 和大量未跟踪词库资料；保存快照后按差异推进，不删除或重写无关资料。
- 不升级依赖、不改变签名、不发布、不访问真实用户数据库、不启用 AI 网络请求。
- 已有 ARM64 debug APK 恢复验收不能替代业务回归；桌面/Widget 测试不能替代真机性能或触控验收。
- 不重复建立 STATUS 入口，PLAN_453 继续作为当前进度入口。
- i18n 新增/退休 key 预计均为 0；不处理全量历史 catalog 债务。
- 练习页、会话页及共用 smoke 文件原已超出行数建议；本轮仅做生命周期局部修复，避免混入无关拆分。新增 5 项边界测试放入独立 part 文件，复用既有 fake，不复制测试基础设施。

## 验证
原始日志保存于 `build/recovery-20261030/`（生成证据，不入 Git）。

| 项目 | 本轮结果 |
| --- | --- |
| `flutter doctor -v` | Android/Windows/VS/网络通过；Flutter 恢复仓库 remote 为 unknown source，有 1 类告警，不隐藏 |
| 重装后初始 `flutter test --no-pub --reporter expanded` | 1050 项通过（包含原有未提交修复），`flutter-test.log` |
| 新增回归的失败验证 | 5 项中 4 项在修复前失败：模块禁用、帧后模块禁用、帧后换词书、失败词书切回；`practice-before.log` |
| 练习定向回归 | 19 项通过，`practice-after.log` |
| 搜索清理定向回归 | 3 项通过，`search-after.log`；`dart analyze test/app_state_wordbook_search_test.dart` 无问题 |
| 最终 `flutter test --no-pub --reporter expanded` | **1055 项全部通过**，退出 0，`flutter-test-verified.log` |
| `flutter build windows --release --no-pub -v`（进程级 `CARGO_BUILD_JOBS=2`） | **构建通过，退出 0**，日志 `windows-build-repaired.log`；当前产物为 `build/windows/x64/runner/Release/`，启动文件 `xianyushengxi.exe`，保留同目录 DLL/data；旧 `dist/windows` 未被作为新产物 |
| `node --test scripts/tests/*.test.js` | 24 项通过，退出 0 |
| `flutter analyze --no-pub` | 0 error、4 warning、132 info，退出 1；warning 全在原有未跟踪 `tool/list_s3_wordbooks.dart`，不是全绿 |
| 练习源文件和测试 `dart analyze` | 0 error/warning、30 条既有 info，退出 0 |
| 5 个触达 Dart 文件 `dart format --output=none --set-exit-if-changed` | 0 changed，退出 0 |
| `node scripts/audit_i18n_placeholders.js` | 16335 keys；missing/mismatch/missingParams 均 0，退出 0 |
| `node scripts/maintain_i18n_catalog.js --limit 20` | fatal 均 0；3505 潜在未引用 key、417 旧 source、0 activeRetirements，退出 0 |
| 旧 helper / catalog Dart 插值扫描 | 均无匹配（rg 退出 1，已与执行错误区分）；新增/退休 key 均 0 |
| 6 个 PowerShell 入口/依赖脚本语法检查 | 全部通过；test/build 的 DryRun 仅作为入口解析检查 |
| 文档与差异 | 本轮 7 份相关文档 71 个本地链接存在；`git diff --check` 通过 |

## 发现与处理

- 保留原有 10-09 会话 dispose 延迟刷新修复；AppState 自身已防护 dispose 后通知，本轮不增加第二套刷新入口。
- 自动加载只在练习启用、页面激活且当前词书仍一致时执行；按词书 ID 记忆真正执行过的尝试，失败后仍可手动重试。
- 中间一次全量复验为 1054 通过、1 项失败，搜索测试删除目录时异步日志新建了 `logs`，残留文件可核实。按现有测试协议加入 flush/reset 后，最终全量 1055 通过。中间失败的 shell 返回了 0，因此验收同时核对日志结尾和计数，未将退出码单独作为成功证据。
- Windows 初次重建在 rustls 自定义构建失败；verbose 重试进一步暴露 Brotli/Zstd 28 个 unresolved symbols，缓存 output 缺少 `cargo:rustc-link-lib/search`。已保留这两组 16 项生成缓存到 `incomplete-compression-cache/`，仅重建它们（进程级 `CARGO_BUILD_JOBS=2`）；新的静态链接元数据已生成。最初失败的更深层原因未确定，未改依赖或全局 Rust 配置。
- 最终 Windows Release 构建完成，CMake 源/构建目录均指向 K:。没有把第一次失败、DryRun 或旧 APK/旧 dist 的存在当作成功依据。

## 未处理项与下一步

不清理 i18n 历史债务、未跟踪词库材料和全量风格 lint；不做真实用户库迁移、不启用 AI 请求、不发布。当前无 Android 真机，未重建本轮 Android APK、未进行真机触控/性能或人工桌面交互验收。主计划下一步先固定旧答题行为，再接会话快照到实际流程并验证重启恢复。
