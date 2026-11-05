# 计划558：已验证恢复对象直接传输

- 日期：2026-11-06
- 状态：已完成（本切片；PLAN_453整体仍进行中）
- 目标：worker已有完整PracticeRecoveredSession校验结果，直接跨内部isolate传输，不再拆Map并在主线程重建相同对象/回执；页面恢复元数据由worker预热一次。
- 校验边界：数据库是外部输入，原生worker继续验证格式、定义、队列身份、完整内容、回执、游标、计数、视图；私有SendPort仅连接同一应用worker，传回最终对象不是跳过数据库校验。不存在跨版本worker兼容承诺。
- 缓存：sessionId取构造时已验证值；recoveryContext惰性缓存少量不可变元数据与原definition，worker返回前预热。公开context仍每次返回新解析Map，不缓存可变完整queue树。
- 验证：富字段/回执跨isolate、不可变性、元数据重复访问、恶意数据库拒绝及现有恢复/准备回归；实际50k页面/独立SQL、全量/分析/Release。
- 风险与边界：不能保留/传递DB连接或可执行闭包；只传纯模型；完整词条发送仍可能复制，内存收益须测量。不改schema/i18n/canonical/旧owner。

## 实施与证据

- NativePracticeSessionLedger.readRecovery返回已构造验证的PracticeRecoveredSession；私有writer只做类型接收，删除Map拆装/主线程重复回执与完整队列重建。DB格式/定义/视图/身份/回执/计数检查仍在worker执行。
- sessionId缓存构造时已验证值；recoveryContext为惰性少量元数据，worker返回前访问一次。没有缓存可变完整queue Map；外部修改context新返回Map不会影响sessionId、engineSnapshot、recoveryContext。
- 79项联合测试通过，覆盖完整字段/重复与临时词条、跨isolate回执深层不可变、元数据同实例/外部context修改隔离、损坏数据拒绝及页面恢复/准备。
- 557同场景真实50k实际页面Profile构建80.2秒、运行1:23/exit0；续练22001653→21368765µs，进入7489342→5686432µs；续练阶段最大构建255640→6799µs。2392观测帧最大构建14736µs、0帧>16667µs，光栅最大16284µs；单次/测试泵送，非显示节奏或p95承诺。
- RSS采样最大778264576→678555648 bytes，647点/最大间隔59472µs，进程高水位710610944 bytes；后者含全生命周期，采样可漏瞬时峰值，不能等同精确堆峰值/泄漏证明。测试局部page保留限制沿用555。
- 独立SQL所有50000题位/ID/定义ID与两回执/事件一致，cursor2/paused，integrity/租约及源SHA通过。原始样本与复算见performance_558。
- 4文件分析无问题/格式通过；全量1657通过/10条件跳过（4:04，exit0），Windows Release101.8秒通过。Profile启动两条frame-time clamping提示保留，不作精确时间轴结论。
- i18n新增0/退休0，无catalog/AppI18n/文案改动，审计未重跑；PROJECT_DOMAIN范围/1.0.2+3不变；无磁盘格式或schema变更。
- 下一步仍是完整恢复约21.4秒与词条驻留/重复字段表示的内存成本；保持完整字段等价和真实页面前后采样，真机/IME/TTS/真实AI及暂缓事项不变。
