# 计划595：特殊集合恢复异步接入

- 日期：2026-11-06
- 状态：已完成（异步恢复接线；启动剩余停顿及整体门禁另续）
- 负责人：Codex

## 目标与步骤
1. 接入594完整只读扫描；实际成员合计不超过100时保留有界同步读取，超过后转后台，不能以可能陈旧的word_count判断。
2. 合并重叠刷新，等待提交屏障；捕获请求代次、词书列表、集合身份/内容及数据库读版本，拒绝过期成功/错误，最新请求完成后一起返回。
3. 保留可变公开Set与完整成员；当前错误传播，不发布部分结果；销毁后不触库/通知。内存或自定义仓库保留完整有界分页并在批间让出。
4. 覆盖清空重叠、集合就地修改、数据库外部写入、失败重试、销毁、真实大集合恢复，再执行联合/全量/分析及相称原生验证。

## 边界
- 不持有全局提交屏障等待长扫描；不改变练习提交事务、schema或内容身份。
- native读版本结合连接身份、data_version与total_changes，防止同连接和外部连接变更漏检；保守失效可能增加重读，不能吞当前错误。
- 忙碌/导入本身可调用恢复，不能用!busy门禁让它静默跳过。缺失词本沿用既有空集合语义。
- i18n新增/退休0，未触用户文案；真机与完整453外部门禁继续。

## 实施与专项
- 恢复逻辑拆入独立part，原大AppState减去同步扫描。小集合先查询实际ID（每书最多101），合计≤100才inline解码；native大集合使用594，memory/custom逐批让出。
- 合并刷新期间不再并发开多个worker；失效成功/错误重读，新请求共享最新完成。持久化前准备两个可变Set，保留公开Set可变行为；没有将两次settings写入伪称一个事务。
- 新增销毁后启动、清空任务与数据库恢复的后续退出，防止旧await返回后继续触库。8项受控回归含同连接/外部连接写入、就地Set修改、重叠清空、失败重试、销毁、重置以及真实SQLite写锁下提交先于清空；全部通过。
- 启动/完整203恢复19项、并发/提交/词书61项联合通过；新增重置后完整8项专项通过。初稿误用message getter、随后缺少database扩展import两次编译失败均保存，不作为测试通过证据。
- 8文件分析0 error/0 warning，8条既有风格info（AppState构造5、startup函数变量3），命令exit1；格式和diff通过。PROJECT_DOMAIN范围、版本1.0.2+3及schema不变。

## 真实50k原生证据
- Profile构建81.4秒，实际流程1:10、两项通过。复用593独立校验脚本：源词50000、收藏副本50000、全字段/内容SHA、SQL integrity和源SHA通过，报告见[summary](../docs/learning/performance_595/summary.json)。
- 整体启动就绪6.017871秒，10ms主计时器583次、最大间隔162.371ms；没有相同计时的改前启动基线，不宣称墙钟提速或完全无阻塞。计时覆盖全部启动工作，162ms仍需分段归因。
- 七页面阶段629帧、最大build11.222ms，均无build>16.667ms；首个progress raster31.055ms仍一慢帧。progress/freePractice/Review就绪611.339/655.115/3750.176ms，完整Review等待仍在；四排序就绪37.917–73.526ms，不代替p95/真机/峰值验收。
- 下一项按证据诊断启动发布/设置写入及剩余162ms间隔，不能重复已通过排序或只看帧结论忽略等待；其他453门禁继续。

## 全量验收
- 正式`flutter build windows --release --no-pub --target lib/main.dart`，进程`CARGO_BUILD_JOBS=2`：77.3秒、exit0，app.so SHA写入regression；未与全量/原生运行重叠。
- `flutter test --no-pub --concurrency=4`：1750通过、18条件跳过、5:12、exit0。
- `dart format --output=none --set-exit-if-changed`目标8文件及`git diff --check`通过。无UI文案/key/params更改，i18n新增/退休均0，不混入历史清理、不重跑无关文案审计。
- 日志及SHA保存在[regression](../docs/learning/performance_595/regression.json)。
