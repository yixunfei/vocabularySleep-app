# 计划577：今日计划后台准备契约

- 日期：2026-11-06
- 状态：已完成（后台契约切片；UI接线待下一步）
- 目标：为PLAN576证实的同步布局阻塞建立真实isolate计算入口、不可变输入快照及过期结果拒绝契约，随后接入UI。

## 范围与不变量

1. 捕获orderedIds、progress、pending counts、goal、时间、revision与词书路径/ID；复制可变列表/映射，模型值原有不可变。
2. native isolate打开只读连接/事务，读今日持久计数、词面与需要的lite词条，复用原调度算法和500ID词面/60行窗口；不复制整书完整词条，不写源库。
3. 调用方必须提供有效性检查；过期成功/失败返回null，有效请求错误透传；不得用主线程Future包装替代isolate。
4. 验证冻结输入、重复顺序、DB+pending计数、目标/统计、错误后可继续、过期成功/失败；真实50k回归与事件循环采样，源SHA不变。

本切片不改卡片UI，不能称已解决布局卡顿；下一步接入UI的scope/revision/日期/可见性及启动重新校验。原生文件数据库入口不提供同步fallback；Web/内存适配在调用边界按平台能力处理，不能静默吞错。

## 实施记录

- 新增不可变请求、原生只读事务isolate任务和调用方有效性校验入口；结果只携带选中词条，不传回IndexedWordEntries的数据库闭包。过期任务仍可完成计算，但成功/失败均不发布；本入口不声称已取消底层任务。
- 5项专项通过：输入集合冻结、持久+待写计数/日期与事件类型过滤、重复范围与配额顺序、错误后重试及只读打开缺失路径不创建文件、过期成功/失败与当前错误透传。
- 真实50k+合成50000到期进度，10个待写答案，返回90词（每日100复习配额减去10个已完成）；完整队列/统计与冻结参考一致，选中词条8项lite元数据一致，源数据库SHA不变。联合6项通过（5秒，exit0）。
- 宿主单次快照5.881ms，后台255.623ms，主isolate计时器46次、最大间隔26.779ms；仅事件循环存活证据，不作为页面/AOT/设备帧率或p95通过。见[真实回归](../docs/learning/performance_577/real50k.json)。
- 首次分析发现测试误用WordEntry.toMap及多余非空断言，修正为显式lite元数据比较后，5文件分析无问题；格式通过。
- 下一步调用方须校验词书加载代次/范围、practice revision、日期、disposed/忙碌/提交屏障和请求身份；尤其要检查待写事件队列是否变化，避免后台读取遇到flush后对同一事件重复计数。还需合并重复刷新，验证隐藏/返回/重试/启动校验和内存/Web能力边界。
- 无UI/catalog/AppI18n改动，新增/退休key为0；不重跑i18n审计。PROJECT_DOMAIN已检查，产品范围、1.0.2+3及schema不变；真机/IME/TTS/真实AI门禁和旧迁移暂缓保持。

## 收口

- `flutter test --no-pub`：1672通过、16条件跳过，4:01，exit0；完成后串行运行`CARGO_BUILD_JOBS=2 flutter build windows --release --no-pub --target lib/main.dart`，14.4秒/exit0。正式入口未引用新worker，构建不当作后台任务AOT页面验收。
- `flutter test --no-pub test/learning_today_plan_preparation_test.dart`：5项通过；设置`REAL_50K_DATABASE`与`TODAY_BACKGROUND_REPORT`后联合该测试及`test/learning_today_plan_background_real50k_test.dart`：6项通过，5秒。
- 五个新增Dart文件`flutter analyze --no-pub`无问题，`dart format --output=none --set-exit-if-changed`零变化，`git diff --cached --check`通过。日志与验证汇总见[regression](../docs/learning/performance_577/regression.json)。
- Changelog先于PLAN_453更新；主计划继续，下一步为上述AppState/UI接线及真实原生页面复测。
