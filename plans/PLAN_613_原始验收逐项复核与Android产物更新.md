# 计划613：原始验收逐项复核与Android产物更新

- 日期：2026-11-06
- 状态：已完成（逐项复核与正式包更新；主计划未完成）
- 目标：按453原条目/验收口径建立当前证据映射，修正过期“当前”表，补当前源码Android构建缺口，不以勾选比例判完成。

## 步骤
1. 逐条提取阶段0–6原始要求，核对实际源码/测试、设计文档、原始报告及612最新回归/Release哈希；对支持范围和未覆盖范围分别记录。
2. 只读设备盘点：当前仅emulator-5554 x86_64，无真机。不操作既有模拟器，不把虚拟设备当物理设备。
3. 保留既有Android APK并记录SHA，使用正式lib/main.dart入口构建ARM64目标Debug包；核对包内容/ABI/版本/入口及当前代码，不表述为真机通过。
4. 补当前Node脚本测试，验证证据链接/报告可解析。无业务代码改动时不重复612全量Windows测试与构建，核对产物/日志SHA。
5. 更新现有权威验收记录与453，保留暂缓迁移、无设备/真实服务及本机性能缺口；先changelog后计划，提交。

## 边界
- 不擅自恢复canonical完整迁移/旧owner兼容；不读取凭据、开启在线AI或上传词库。
- 不删除旧数据或缓存，不改schema/版本。无文案/catalog变动，i18n新增/退休0，保留612实际检查。
- 审计结论必须区分实现、测试/模拟器证据、设备验收与证据不足，不用构建或单项通过代表全计划完成。

## 结果
- [46条原始要求及七项指标矩阵](../docs/learning/verification_613/README.md)逐条映射；当前验收表改为612业务基线，收回“所有运行时查询显式列”的过宽勾选。学习Tab首屏495已有实际入口/窄屏Widget，更新462过期注记；AI原验收允许fake，不新增在线授权要求。
- Node24通过，0跳过；全仓analyze51.3秒，退出1，0 error/4 warning/134 info，warning均用户未跟踪工具文件。612全部12原始日志与Windows Release app.so SHA一致；本轮不重跑全量Flutter/Windows构建。
- 正式Android首次Flutter构建失败（代理127.0.0.1:7890拒绝），离线Gradle失败（runner动态版本索引未缓存）；仅本次Gradle命令清空http/https proxy后42秒通过。APK/旧包SHA、正式main.dart与新符号、ARM64 ELF、1.0.2+3/SDK24–36通过，Debug仍含三ABI。未改变全局配置/依赖，不启动或操作模拟器。
- [结构结果](../docs/learning/verification_613/regression.json)、[APK检查](../docs/learning/verification_613/android.json)、[日志清单](../docs/learning/verification_613/artifacts.json)保留成功和失败证据。
- i18n新增/退休0，无文案修改，保留612实际审计16479/1075一致、维护3520未引用/417旧source/15待退休/fatal0及helper/插值零匹配。不清历史债务，不改产品范围/schema/版本。
- 下一项按固定业务投影与备份/导入字段契约分类处理剩余SELECT *，不恢复暂停迁移；再补原阈值下尚缺的缓存命中/持续下一题证据。真机与安全内存门禁未验，完整恢复8.366秒和首次无锚点OFFSET仍保留。
