# 客观题原生页面性能与生命周期（2026-11-02）

执行：[PLAN_523](../../plans/PLAN_523_客观题原生性能与生命周期验收.md)。本轮补Windows真实15k选择/拼写的判断、持久提交与页面进出，不宣称Android、混合题型、语音硬件、物理键盘或50k页面已验收；真实50k素材与导入单独见PLAN_524。

## 数据和测量

沿用PLAN_499/500的内置真实15k及1500条确定性初始进度，SHA256=38fb7fdc1aea419a9f18bdba3cab97748f308240f0dff86e04bd255f9390843cc。Windows生产main/bootstrap/AppState/PracticeSessionPage、实际SQLite worker，独立标记目录，隔离凭据/禁止外网，仅回环VM可用。没有生产逻辑修改。

每轮从词书1600+round×4起选择3个真实词，要求释义不同且客观题内容策略支持，禁止静默降级闪卡。30轮、前5预热/后25采样，每轮完成3词后退出。每份结果90条回执全部为指定题型、objectiveCorrect=true，历史30，lease/outbox空且integrity ok；除原生断言外，再只读独立检查四份SQLite，见[核验记录](performance_523/verification.json)。原始JSON保留所有帧。

判断计时：选择题点击正确释义，拼写题先经测试输入协议填入真实拼写再点击Submit，到Continue反馈出现。确认计时：点击Continue到下一词内容/可用控件并再pump一帧，包含实际持久提交；输入和滚动定位不计入耗时。16ms测试轮询及主动pump仍影响结果。选择题按钮位置随机，内容身份与正确回执严格检查。

拼写Profile必须注册测试输入通道以获取真实当前client ID；integration_test默认不注册，-1输入捷径只在Debug生效。实际页面接受输入并判题，但不测操作系统软键盘/物理按键延迟。路由由Navigator推动，不是完整首页入口点击。退出数据包含显式400ms稳定等待，不解释为用户真实退出耗时。

## Profile结果（毫秒）

| 题型 | 区间 | N | min | p50 | p95 | max |
| --- | --- | --- | --- | --- | --- | --- |
| 选择 | 进入可操作 | 25 | 75.562 | 90.943 | 104.753 | 105.130 |
| 选择 | 提交至判断反馈 | 25 | 21.932 | 31.129 | 42.212 | 48.514 |
| 选择 | 确认至下一题 | 25 | 46.435 | 63.768 | 77.723 | 81.220 |
| 选择 | 构建帧 | 1087 | 0.076 | 0.531 | 7.906 | 21.760 |
| 选择 | 栅格帧 | 1087 | 0.140 | 0.423 | 0.987 | 16.505 |
| 拼写 | 进入可操作 | 25 | 82.539 | 97.559 | 111.682 | 112.091 |
| 拼写 | 提交至判断反馈 | 25 | 21.965 | 33.801 | 47.447 | 48.367 |
| 拼写 | 确认至下一题 | 25 | 54.438 | 67.176 | 91.520 | 94.694 |
| 拼写 | 构建帧 | 1145 | 0.087 | 0.640 | 7.234 | 13.848 |
| 拼写 | 栅格帧 | 1145 | 0.160 | 0.440 | 0.940 | 16.997 |

这是当前高配置Windows的独立基线，非优化前后对比；选择/拼写同为3词，但与旧2词闪卡也不是同条件比较。确认下一题p95分别77.723/91.520ms，不能据25样本宣称低端设备稳定达标。构建帧为整个循环（含预热/导航/判断/退出）聚合；选择题最大21.760ms，不能宣称无慢帧。本机还运行其他项目任务，未做独占CPU/GPU控制；真实50k导入与最终拼写采样顺序执行，避免主动重负载并行。

## 堆与内存边界

选择Debug初始/5/15/25/30轮/关闭后页面State均0，worker关闭后0。拼写在每个采样点保留1个页面State、不随30轮增加；引用链证实Flutter TextInput._lastConnection保留最后一个已关闭输入客户端。报告同时保存closedBeforeInputHandoff原始1个引用与独立无Widget/context客户端接替后的0个引用，未改生产代码或私有框架字段。不能把后者描述为自然退出零保留，也不能等同全堆无泄漏。

测试工具自身focusedEditable引用只在输入控件已销毁（或引用已空）时释放，避免测试污染。框架输入客户端接替在计时循环后执行，保留当前viewId。Profile不做GC对象检查，只观察RSS：选择约330.7→343.4MB，拼写约328.3→341.6MB，包含90个答案/30条历史和缓存；不是峰值或长期稳定平台证明。

## 失败与修正

1. 首轮拼写Debug完成业务断言但GC为1失败；引用链经测试binding.focusedEditable。清除已unmounted测试引用后仍为1，第二条链定位到框架TextInput._lastConnection，均保存原证据：[测试引用](performance_523/spelling-failed-retention.json)、[框架引用](performance_523/spelling-framework-retention.json)。
2. 输入客户端接替探针首次缺Windows viewId，虽GC变0但发生PlatformException，未计成功；补当前viewId后完整Debug通过。
3. 首轮拼写Profile等待判断反馈超时：SDK源码确认testTextInput默认发送client=-1，而Profile不接受Debug捷径；改为注册真实测试客户端，并增加输入框实际值断言。注册后binding可能自动清空引用，旧“必须false”断言遇null失败；修正为已空或明确unmounted，不允许mounted客户端被清除。最终Debug/Profile全部通过。
4. Windows drive仍提示integration_test native plugin未检测到；保留告警，Dart driver最终收到All tests passed、控制器退出0，且原始JSON及SQLite独立验证通过，不仅依赖构建成功。

## 证据和复现

- [选择Debug](performance_523/choice-debug.json)、[选择Profile](performance_523/choice-profile.json)、[拼写最终Debug](performance_523/spelling-debug-client.json)、[拼写最终Profile](performance_523/spelling-profile-client.json)。四份运行目录见verification.json，原始库与日志保留build下。
- 使用PLAN_499重现命令，每次建立新的标记PRACTICE_PROCESS_TEST_ROOT；额外设置PROFILE_QUESTION_TYPE=meaning_choice或spelling。RUN_NATIVE_PAGE_PROFILE=1、CARGO_BUILD_JOBS=2。默认不设置题型时仍走原两词闪卡，mixed明确拒绝而非静默变形。
- Debug：`flutter test --no-pub -d windows integration_test/learning_page_profile_test.dart --reporter expanded`。
- Profile：`flutter drive --no-pub -d windows --profile --target integration_test/learning_page_profile_test.dart --driver integration_test/support/learning_profile_driver.dart`。
- 最终3个触达Dart文件目标分析无问题、格式0 changed（含同期524测试）；git差异和文档链接核对通过。只改测试与文档，i18n新增/退休0，无需运行文案审计、Windows Release重建或全量Flutter，历史结果不算本轮。

## 下一步

继续真实50k查询/页面与学习首页/搜索呈现/TTS等完整性能路径；低端Android真机、读屏/触控与真实AI服务仍单独保留。旧迁移兼容按用户要求暂缓；本轮不因取得50k或桌面客观题基线把PLAN_453整体标完成。
