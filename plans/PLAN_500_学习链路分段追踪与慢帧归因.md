# 计划500：学习链路分段追踪与慢帧归因

- 日期：2026-10-31
- 收口日期：2026-11-01
- 状态：已完成（本切片；G1/H1整体继续）
- 主线：[PLAN_453](PLAN_453_学习与练习深入优化执行计划.md)、484-G1

## 步骤
1. 为备份、worker启动、提交排队/事务/任务/发布增加默认关闭的Timeline诊断，不记录词条、答案、密钥或用户数据。
2. 复用499真实15k原生Profile流程，采集Dart/Flutter时间线和原始FrameTiming，分别测热worker与反复重开冷worker；确认trace未截断。
3. 用时间线归因慢帧，依据证据进行定向修复；没有稳定收益不保留候选优化。保留事务/备份/所有权语义。
4. 运行目标回归、原生Profile与必要全量验证，更新报告/changelog/进度并提交。

## 边界
不改SM-2/恢复契约，不删备份，不触碰用户库。诊断由编译参数显式启用且Release关闭；数据来自标记隔离目录。Windows数据不替代Android/50k/TTS证据。文案新增/退休预计0。

## 结果与验证
- [报告](../docs/learning/LEARNING_TRACE_ANALYSIS_20261031.md)及三组原始数据摘要已建立；完整trace保留build标记目录，摘要保存SHA-256/大小/路径。
- Timeline默认关闭、Release关闭；保留错误传播/事务/备份安全。未新增UI文案，i18n新增/退休0，无历史清理。
- 发现并修复任务投影未变化时的全局通知。原实现新增回归失败；修复后67项开启追踪目标通过，默认关闭初始65项通过；新增Python分析回归2项通过，防止嵌套ID覆盖与截断冒充完整证据。
- 三次完整Profile各60回执/30历史、空lease/outbox、integrity_check=ok；热路径备份1次/冷路径30次全部匹配。native plugin未检测告警保留，不用构建通过代替测试；driver及输出联合验证。初次环形截断样本作废。
- AppShell构建次数123→63；本机热下一题p95 107.186→75.242ms。冷路径25样本备份p95 238.357ms、worker打开p95 86.154ms（包含校验78.338ms），不直接加总嵌套区间。
- 分析0 error/warning、5条既有AppState info。已检查PROJECT_DOMAIN，产品范围/版本不变；SDK dev依赖flutter_driver只从transitive改direct dev，无升级。
- 触达AppState为导入一行、原有超大文件不做无关拆分；提交扩展300行按既有职责保留。测试源文件仍小于1000行。解析结果JSON为证据数据，不受源码行数约束。

- 最终 `flutter test --no-pub --reporter expanded`：1296项通过、2项opt-in跳过，退出码0；日志 `build/learning-500-full-tests.log`。
- 命令：`python -m unittest discover -s scripts/tests -p test_summarize_learning_trace.py -v`；Dart分析/格式、原生Profile复现命令与边界见报告。

- 最终格式9文件0 changed、`git diff --check`通过；相关文档链接与三组原始trace SHA-256一致。

## 下一步
本切片收口后继续H1可独立验收的窄屏/键盘/可访问性及跨端流程；G1异步安全备份作为独立后续切片，先保护WAL/事务/锁/密钥剥离和失败恢复，不能直接省掉备份。其他题型、首页/搜索呈现、TTS/完整堆稳定性与Android/50k/应用DELETE/语音硬件门槛独立保留。
