# 计划502：练习启动准备与失败重试闭环

- 日期：2026-11-01
- 状态：已完成（本切片；整体功能与设备门槛继续）
- 依据：[PLAN_453](PLAN_453_学习与练习深入优化执行计划.md)、用户要求优先补全功能性缺陷

## 范围
用户明确本轮不处理旧版本迁移和兼容；旧owner处理、canonical迁移、兼容层不作为当前待办。当前发行支持Android/Windows，Web为独立受限说明入口、没有完整练习路由；不为假设的Web路径增加兼容实现。

实际缺陷：初始会话准备/持久快照失败只日志输出，用户仍能答题，错误到提交时才暴露。统一在PracticeSessionPage进入和新一轮时，确认保存能力及初始快照后开放答题；准备中、失败可重试、不支持明确返回，保持原session/队列且无伪提交。

## 步骤
1. 复现准备挂起/失败仍可答题；补充重试并发、离开页面、重开一轮、恢复完成结果与真实SQLite回执回归。
2. 在已有preparePracticeRecovery通道上加可见准备状态，不新增OS猜测或存储兼容层，不改变已提交答案和恢复协议。
3. 七语言提示通过catalog/registry同步；失败/不支持可返回，避免重复准备或创建第二个会话。
4. 目标/全量测试、Windows构建、i18n审计及文档与本地提交。

## 风险与边界
启动等待影响首屏，采用明确加载态；不使用旧迁移或默认成功绕过失败。完成结果已持久可直接查看，不因新会话准备阻塞。异步完成必须检查mounted与session身份。保留原用户数据和未跟踪文件；不自动联网、不推送。系统读屏/Android真机与性能仍独立待验。

## 实施与当前验证
- 共用会话页面承接全部新开/再练入口，新增独立PreparationView，保持loading/failed/unsupported/ready可读；不按OS猜测能力，沿用真实preparePracticeRecovery结果。
- 首次保存确认后才准备题目/焦点/自动发音；重试保留同一session/队列，连续回调去重，新一轮清理准备状态。已完成结果跳过新准备。模块禁用再启用可恢复准备。
- 退出时等待初始保存确认再暂停，失败不重开writer；离开后不会setState。新增16项回归通过，均使用临时真实SQLite及生产会话页，包括七语言375×400/键盘160/2倍字体、liveRegion与48dp按钮。
- 旧实现准备错误/挂起不显示状态的回归已失败复现。测试夹具初次错误包括初始账本尚未建立时直接查表、用销毁Provider代替pop路由、误查status表及未在runAsync驱动native异步；已修正。中间联合测试命令含该夹具失败，不计作成功；以最终定向与全量记录为准。
- i18n新增4/退休0；audit 16407 key、1060 placeholder keys，missing/mismatch/params均0。maintain 3519潜在未引用/417旧source/14 ready、fatal0/blocked0；旧helper/catalog插值无命中、registry可解析。不清历史债务。当前CSV为运行时七语言源，registry七语言一致，仓库无七个独立locale JSON，不引入并行翻译方案。
- 主会话页属于既有超大文件，准备逻辑放既有recovery part、状态展示拆独立widget，只在主文件增加编排与提交保护；不顺手重构状态机。PROJECT_DOMAIN已检查，范围与版本1.0.2+3不变。

- 最后时序复核：准备中禁用模块，保存完成原实现仍自动发音一次，新增回归已复现；确认完成时重新核实模块状态，重新启用后再准备题目/发音。修复后定向16项通过；静态分析5文件无问题。此项修复后重新完成全量1344项及Windows构建；不沿用此前1343项结果。

## 验证命令
```powershell
flutter test --no-pub test/practice_session_preparation_test.dart --reporter expanded
flutter test --no-pub --reporter expanded
$env:CARGO_BUILD_JOBS='2'
flutter build windows --release --no-pub
node scripts/audit_i18n_placeholders.js
node scripts/maintain_i18n_catalog.js --limit 20
```
最终全量1344项通过、2项opt-in跳过（退出码0，`build/learning-502-full-final.log`）；最终定向16项通过（`build/learning-502-preparation-final.log`）。Windows Release最终100.1秒通过（退出码0，`build/learning-502-windows-release-verified.log`）；5文件分析无问题、格式0 changed，73个文档本地链接有效，`git diff --check`通过。不把Widget平台模拟当作Android真机或系统读屏证据。

## 下一步
按用户要求继续围绕今日计划→开始/继续练习→答题→报告再练排查功能缺陷；旧版本兼容/迁移不作为当前待完成项。AI为独立扩展，未授权启用真实网络。G1异步安全备份和设备/读屏/TTS/50k实测保留独立边界。
