# 计划496：四档回答质量与错因建议接入

- 日期：2026-10-31
- 状态：已完成（E1自动化与Windows WAL四档进程恢复；Android设备验收独立待验）
- 负责人：Codex
- 上级：[PLAN_484](PLAN_484_学习练习体系化实用性与性能迭代规划.md) E1；权威进度PLAN_453。

## 口径与实施
1. 提交payload增加显式answerVersion=2、质量1/3/4/5、objectiveCorrect(nullable)及建议决策；无版本旧记录按remembered→Good/Again解释。回执原payload逐字重放比较保留，不重写历史payload，不需要数据库改表。
2. remembered沿用回忆成功布尔（Hard/Good/Easy为true）；客观正确率另按objectiveCorrect统计，闪卡不计客观正确率。客观题答错本次固定Again，答对可按真实回忆选择四档；错误后再练为下一题位/新轮，不更改既有错误。
3. 闪卡/客观题的详细反馈（Windows inline/移动端dialog）增加质量选择。关闭详细反馈保留即时默认Good/Again；不擅改既有快速提交语义。
4. 错因本地建议复用真实最近有界历史及LocalWeakReasonAdvisor，无历史时提示本题类型依据；可采纳、修改、忽略，建议不自动加标签。建议决策和实际标签一起冻结进入幂等回执。
5. 贯通草案SM-2、事件、引擎快照、恢复、完成历史与结果/报告的独立质量/客观统计；补旧记录、冲突重放、SQLite重开、实际页面与七语言375dp回归。
6. 全量/构建/i18n审计后更新changelog、主进度并本地提交。

## 风险边界
- 不替换SM-2，不合并canonical迁移，不启用AI/网络，不改版本。仅有明确旧记录承诺处解释旧payload，不引入多套文案helper。
- worker收到v2必须校验质量/remembered/客观约束和版本，不信任UI；失败不推进，重试保留同payload/时间/建议选择。
- 现有大页面按反馈/提交职责拆分，避免继续堆积；不做无关重构。新字段采用receipt/history JSON版本化扩展，旧数据不反推不存在的客观对错。
- 真机/应用进程验收按证据层级分开；设备不足不伪造结果，不删除用户资料。

## 验证记录
- 新增30项：9项纯契约/草案/旧记录/统计，21项SQLite/实际页面/恢复/窄屏回归。包含四档事件与SM-2、旧字节重放、新旧冲突、worker原生入口拒绝畸形v2且不写入、正确但困难/猜对Again、客观错误不能提升质量、建议采纳/修改/忽略、原选择重试、Windows inline/Android dialog四档逐一落库/重开/结果。
- `flutter test --no-pub test/practice_answer_quality_contract_test.dart test/practice_quality_persistence_test.dart test/practice_session_writer_test.dart test/practice_session_recovery_test.dart test/practice_session_engine_test.dart test/practice_answer_draft_test.dart --reporter expanded`：83项通过，`build/plan496-target-verified.log`。
- 相关页面/持久化联合248项通过，`build/plan496-ui-verified.log`；旧记录规范化补验43项通过，`build/plan496-recovery-final.log`。其中一次重试测试准确复现dialog销毁后旧质量回调setState，修复后通过；测试fixture参数、平台变量复位/懒构建定位等中间失败不计作产品通过证据。
- 26个变更Dart文件分析0 error/warning、37条既有info；格式检查先发现web适配stub换行，已实际格式化后复验，不将初次非零格式检查算通过。最终26文件格式0 changed。
- `node scripts/audit_i18n_placeholders.js`：16391 keys，missing/mismatch/missingParams均0。维护报告fatal全0、3516潜在未引用（原3513+本轮退休3）、417旧source、11 activeRetirements且ready11/blocked0。旧helper与catalog Dart插值扫描无匹配（rg退出1）。
- 新增20 key、退休3 key，CSV/registry七语言同步，运行时CSV不新增平行locale文件。通用旧Accuracy key有工具箱调用，已保留，不跨模块退休或清理。

## Windows真实应用进程证据

- 命令：`python scripts/run_practice_process_recovery.py --quality`，退出0，`build/plan496-process.log`；沿用正式main_native→bootstrap→DI→AppShell→真实页面路径，目录/凭据与HTTP隔离（离线），非trial仓库。
- 测试目录：`build/practice_process_runs/b00447e00e7f4afaa4dcde3b680690fd/`。first PID39460提交Again/Hard后cursor2，第二进程PID46824恢复准确下一题并提交Good/Easy后cursor4，第三进程PID37984恢复完成结果。
- 三进程共用session `43884f9f-2e72-4888-a6b0-fb0b272d9c6c`；最终4回执/4事件、quality序列1/3/4/5、任务1/outbox0、历史单份且四档各1；integrity_check通过，实际journal=wal。
- first/second的Flutter日志因有意强制退出显示did not complete；Python先核对已写marker及可执行路径/PID，再终止确切隔离应用并要求非零退出。它们不被当作普通测试通过，最后verify正常退出0及整体PASS才构成进程验收。
- 新增quality场景并适配PLAN_495自由练习子页路径；未重复执行PLAN_493全部故障矩阵。新字段不改变既有事务/所有权协议，Android或应用DELETE模式不在本证据中。

## 未处理与下一步

- 下一项F1：结果继续今日任务/弱词再练、错题筛选与题型内容降级，避免空题；A/G/H继续补真实15k页面/帧/内存及设备证据。
- Android这里只模拟dialog布局/逻辑，非真机；Windows质量进程已验不等于Android/设备性能或跨端最终门禁。
- 仍未启用AI、真实用户库迁移或历史catalog清债；纯规则的降低新词量/整体均衡建议不自动改配额，E1只采纳错因标签，后续学习策略另按用户确认实现。
- SQL无需新schema迁移；新增质量/建议/客观字段由payload v2及history answerStatsVersion=2说明，旧回执不重写，过新回执拒绝。产品仍1.0.2+3。

## 最终验收与交付
- `flutter test --no-pub --reporter expanded`：1264项通过、1项opt-in采样跳过，退出0，`build/plan496-full.log`，不以历史计数代替本轮执行。
- `flutter build windows --release --no-pub`（进程级CARGO_BUILD_JOBS=2）：97.8秒通过、退出0，`build/plan496-windows.log`；产物`build/windows/x64/runner/Release/`，同目录依赖须保留。
- 26文件分析0 error/warning、37条既有info，日志`build/plan496-analyze-verified.log`；最终格式0 changed。真实Windows四档进程与各组目标结果见上文。
- i18n新增20/退休3，audit通过、maintain fatal0/blocked0；保留3516潜在未引用/417旧source，旧helper/插值扫描无匹配；不物理清理catalog。
- 原会话页由2124行降至1788行，新增反馈编排文件502行、控件/统计/纯模型职责独立。既有页面/State/smoke仍有大文件及长编排，按复杂存量边界保留，不混入整库重构，不宣称拆分带来性能提升。
- 已核对PROJECT_DOMAIN及开发指南，产品范围仍原学习/练习、版本1.0.2+3。仅提交本轮明确文件，保留原未跟踪词库/脚本/恢复资料；主计划保持进行中，下一项F1。
