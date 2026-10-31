# Windows原生练习页面基线（2026-10-31）

执行切片：[PLAN_499](../../plans/PLAN_499_原生练习页面性能与生命周期验收.md)。补足G1的Windows真实页面循环、Profile帧和Debug定向堆观察；不代表G1/H1整体完成。

## 环境与数据
- Windows 11 Pro 22631；Ryzen 9 7950X（32逻辑核）；系统列出RTX 4090及AMD集显，未单独确认Flutter实际使用哪块GPU。此配置不能代表低端Android。
- Flutter 3.44.1 / Dart 3.12.1。生产`main_native`、bootstrap、AppShell、AppState及真实PracticeSessionPage；Debug用`flutter test -d windows`，Profile用`flutter drive --profile`，分进程、独立新库。
- 词库`assets/en_zh_15000_wordbook.json`，15000条，SHA-256 `38fb7fdc1aea419a9f18bdba3cab97748f308240f0f0b96fb2823c01670870ca`。真实importer导入；选书加载后前1500词各答一次（1000记住/500未记住）并flush，setup不计入页面样本。
- 根目录必须是`build/practice_process_runs`下带`.practice-process-test`标记的子目录；拒绝覆盖已有库。path provider和安全存储均隔离，外网禁用，仅允许回环VM服务；不访问用户凭据、数据或启用AI。

## 方法与完整性
每次进入两词闪卡页，关闭详细反馈、自动播放不启用，点击真实Remembered按钮；第一题测确认至下一题，第二题完成后返回首页。共30轮：前5轮预热、后25轮热采样。路由由测试Navigator推动，不宣称测了完整首页入口点击或全部题型。原生实际窗口运行，非flutter-tester无头Widget结果。

- `pageEnterReady`：push至首词/可用按钮出现、初始恢复提交屏障清空且再pump一帧；不表示路由动画全部结束或所有首页功能已可用。
- `answerToNextInteractive`：按钮点击至第二词出现、按钮可用并再pump一帧；包含实际提交、发布、页面更新及16ms轮询精度，滚动定位不在计时区间。不等于四档弹窗确认、TTS播放或网络响应。
- `pageExitIncluding400msSettle`：pop至页面消失，另含明确的400ms稳定等待；不能直接解释为产品退出延迟。
- FrameTiming为回调采到的全部循环帧（含预热、动画、答题、稳定等待），不是每个动作的独立帧分位。测试主动pump会影响帧调度；分位按排序round((N-1)*q)计算。
- 两个通过运行均60回执、30历史，lease/outbox为空，integrity_check=ok。错误/取消0仅指成功样本，不包括诊断失败过程；没有故障/取消性能采样。

## Profile结果（毫秒）

| 区间 | N | min | p50 | p95 | max |
| --- | --- | --- | --- | --- | --- |
| pageEnterReady | 25 | 72.683 | 90.609 | 107.312 | 109.806 |
| answerToNextInteractive | 25 | 53.152 | 70.569 | 99.482 | 148.804 |
| pageExitIncluding400msSettle | 25 | 626.091 | 649.687 | 676.916 | 738.350 |
| allFrameBuild | 572 | 0.145 | 0.375 | 16.372 | 75.769 |
| allFrameRaster | 572 | 0.178 | 0.372 | 1.079 | 16.068 |

启动到AppState initialized为256.315ms（N=1，导入setup已完成，不含构建、进程启动、选书和15k加载，不能当冷启动首屏指标）。Debug对应1294.144ms；Debug下一题p95 204.098ms、帧构建p95 55.259ms，仅作调试对照，**不是代码优化前后对比**。

Profile下一题p95接近100ms参考线，仍有148.804ms最大值；构建帧max75.769ms、raster max16.068ms。单次高配置Windows的25样本不足以宣称稳定达标或移动端不卡顿。本轮没有依据这些数值修改业务路径。

## 生命周期与堆证据
最终Debug在初始/5/15/25/30轮/关闭worker后，`_PracticeSessionPageState` GC后计数均0。worker初始0、循环期间1、关闭后0，符合复用策略。Debug主isolate GC堆从250425856至262659488 bytes（有意累计60答案/30历史及缓存）；Profile RSS从328384512至339120128，轮间约336–340MB。没有全堆dominator或长期稳定平台测试，不能据此证明所有对象无泄漏。

最初断言看到1个State，retaining path证实来自测试`FinderResult → CachingIterable → _TextWidgetFinder → _AncestorWidgetFinder`缓存及采样调用栈，非应用订阅。中途getInstances还会保留诊断对象，使计数随采样次数增加；改为中途只读GC统计、最终才抓引用链，并把单轮操作放入独立函数，Finder作用域结束后再采样，保留零残留断言而非放宽它。应用运行时代码未修改。

## 证据与失败过程
- [Debug最终数据](performance_499/debug.json)、[Profile最终数据](performance_499/profile.json)、[Finder引用链摘要](performance_499/finder-retention.json)。隔离DB与日志保留在build下，不入Git。
- Debug最终构建60.7秒，原生用例通过（54秒），日志`build/learning-499-native-final.log`。初轮错误处理器冲突导致失败进程未退出；恢复框架onError并核实PID/命令后仅清理该测试进程。
- Profile首次构建及verbose重试均在INSTALL复制onnxruntime.dll报Permission denied，未进入测试。无占用Profile应用、磁盘空间充足；原生Copy-Item成功，源/目标SHA-256均`7f66f939a881baf4f46a2216496798edf4a1429878b646d12674aa62f27d8a25`。未改权限/安全软件/依赖或删除缓存；CMake复制失败的更深原因未确定。
- 原命令重试Profile构建17.4秒，通过实际用例与driver（约39秒）；`build/learning-499-profile-retry.log`。Windows driver提示integration_test native plugin未检测到，保留此告警；Dart driver成功收到测试结果，输出文件及SQLite断言同时通过，未仅靠构建成功判验收。
- 三文件`dart analyze`无问题、格式0 changed；不重跑与本轮无运行时改动关联的全量单元测试、不沿用1290作为本轮测试数。i18n新增/退休0，未触达UI文案。

## 重现
在项目根目录执行下列PowerShell。每次运行都创建新的标记子目录；Debug与Profile应分别执行初始化段，避免复用已有库。

```powershell
$env:PRACTICE_PROCESS_TEST_BASE = Join-Path (Get-Location) 'build/practice_process_runs'
$env:PRACTICE_PROCESS_TEST_ROOT = Join-Path $env:PRACTICE_PROCESS_TEST_BASE ([guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $env:PRACTICE_PROCESS_TEST_ROOT | Out-Null
New-Item -ItemType File -Path (Join-Path $env:PRACTICE_PROCESS_TEST_ROOT '.practice-process-test') | Out-Null
$env:RUN_NATIVE_PAGE_PROFILE = '1'
$env:CARGO_BUILD_JOBS = '2'
# 二选一；另一模式重新执行上述初始化段。
flutter test --no-pub -d windows integration_test/learning_page_profile_test.dart --reporter expanded
flutter drive --no-pub -d windows --profile --target integration_test/learning_page_profile_test.dart --driver integration_test/support/learning_profile_driver.dart
```

各自`page-profile.json`位于本次PRACTICE_PROCESS_TEST_ROOT。仅Debug做VM GC对象检查；Profile只观测RSS，不能混称为Profile堆验收。

## 下一步与边界
G1仍需冷启动备份/worker/事务/发布分段，以及Profile慢帧归因；学习/练习首页入口、搜索呈现、TTS、其他题型及完整堆稳定性继续待验。H1窄屏/键盘/跨端最终门槛未收口；Android、50k真实样本、应用DELETE和语音硬件独立保留。测试目标产物不作为正式发布包。
