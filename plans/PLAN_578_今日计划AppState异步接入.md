# 计划578：今日计划AppState异步接入

- 日期：2026-11-06
- 状态：已完成（AppState入口切片；卡片接线与页面复测待下一步）
- 目标：在PLAN577后台契约之上接入真实AppState快照及有效性检查，为卡片异步化提供可靠入口。

1. 新增异步入口，保持当前完整词书/配额/顺序/统计与同步参考一致；native文件库走只读isolate，显式内存存储使用纯快照compute，不在文件读取失败时同步fallback。
2. 捕获加载代次、wordsVersion/范围身份、practice revision、独立memory revision、目标、日期、待写事件身份队列；成功/错误发布前检查disposed、busy、import、提交屏障及上述快照。
3. 验证真实AppState当前/过期、换书/目标变更/销毁、待写事件flush、native错误与内存快照；避免只测试独立helper。
4. 分离纯派生与页面生命周期：本切片先固定AppState边界，随后卡片接线合并刷新、隐藏/返回/启动重检，再运行原生密集页面帧验证；不能把新增API当作UI卡顿已解决。

风险：flush与后台数据库快照时间交叉导致重复计数；in-place进度修改；异步任务不能引用AppState或活动数据库连接。内存/Web compute能力与native文件库明确区分，Web本身不具备isolate，不承诺浏览器后台线程性能。无schema/文案/产品范围变更。

## 实施记录

- `AppState.learningTodayPlanAsync`委托独立part捕获快照，进入和发布均检查当前状态；文件库复用PLAN577只读事务worker，内存存储显式纯快照compute。同步API暂留非widget参考，卡片仍未改接线。
- 新增真实AppState测试覆盖原计划/待写计数一致、目标revision变化、flush不改变revision但仍拒绝旧结果、换书、同书重载、销毁、有效SQL错误/过期错误/恢复重试。内存worker覆盖临时无ID词/重复ID/计数合并及调用后输入集合修改隔离。
- flush测试实证revision保持不变，旧后台结果返回null；重新计算只计1个已完成词，数据库仅1条事件，避免SQL快照与待写快照交叉造成双计。
- 初次专项缺少DB extension导入导致编译失败，补齐后发现测试误以为`selectWordbook(null)`会清空选择；源码明确null为无操作，改为实际同书重载验证代次，未改生产选择语义。首次联合34项通过（4秒）；随后增加换书断言，由最终全量覆盖。
- 首次全量因完整`_FakeAppState implements AppState`遗漏新方法而导致`ui_smoke_test.dart`编译失败；补齐测试替身异步接口后重跑。初始失败日志保留在`build/learning-578-full.log`。
- 六文件分析使用`--no-fatal-infos`，0 error/0 warning、35条已有info；逐条核对对应源码行存在于未改的HEAD，均非本轮新增。初始四文件分析的5条info同为已有构造函数风格提示。格式检查另记最终结果。
- 接口适配后全量1679通过/16跳过（3:59），随后审阅PracticeStore发现memory revision独立于dashboard revision，补上该校验并新增注入真实PracticeStore的替换/原地修改测试。追加断言初次把默认零正确次数的词误当作未来无需复习；既有调度规定零正确次数仍应复习，修正测试夹具为2次正确/连续正确，保留调度语义。最终7项AppState专项通过；追加回归的失败记录保留，最终全量另记。
- 新增part114行，原有大型AppState只增导入/part与一个委托入口；没有机械拆分无关功能。新增/退休i18n key为0，无catalog/UI文案/AppI18n调用变化，不重跑审计；PROJECT_DOMAIN范围/1.0.2+3/schema保持。
- memory guard最终全量1680通过/16跳过（4:01）。接线前内容审阅追加RED测试，证实小词书完整例句/自定义fields在lite后台结果中缺失；原有UI尚未改用该API，因此未发布此行为。已在AppState后台返回后再检查有效性，并按原已加载范围恢复选中完整词条（重复ID仍取最后代表）；不向worker传整书富文本，Indexed范围保留原lite行为。完整`toJsonMap`内容一致测试修复后通过，最终联合37项通过（4秒）。内容失败日志为`build/learning-578-content-before.log`。

## 最终验收

- 最终`flutter test --no-pub`：1681通过、16条件跳过，4:03，exit0。随后串行`CARGO_BUILD_JOBS=2 flutter build windows --release --no-pub --target lib/main.dart`：76.2秒/exit0；无原生构建与全量测试重叠。
- 联合命令：`flutter test --no-pub test/app_state_today_plan_async_test.dart test/learning_today_plan_memory_worker_test.dart test/learning_today_plan_preparation_test.dart test/app_state_durable_practice_test.dart`，37通过；8项新AppState用例和1项内存用例均由最终全量覆盖。
- 六触达Dart文件`flutter analyze --no-pub --no-fatal-infos`：0 error/0 warning，35条已核对的原有info；`dart format --output=none --set-exit-if-changed`零变化，diff检查通过。
- [验证与日志SHA](../docs/learning/performance_578/regression.json)保留失败与中间通过的范围差异，不用中间通过替代最终内容修复验收。Changelog先于主计划更新；卡片异步接线、可见刷新合并、过期null重试、启动重检及原生帧证据继续，不宣称布局问题已解决。
