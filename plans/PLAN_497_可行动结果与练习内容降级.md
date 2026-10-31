# 计划 497：可行动结果与练习内容降级

## 基本信息
- 创建日期：2026-10-31
- 状态：已完成（F1自动化与Windows WAL实际流程；设备验收独立待验）
- 负责人：Codex
- 依据：[PLAN_453](PLAN_453_学习与练习深入优化执行计划.md)、[PLAN_484](PLAN_484_学习练习体系化实用性与性能迭代规划.md) F1

## 目标与步骤
1. 结果区分题位次数与唯一词，按同一词最后一次回答生成再练范围；再练不继承原批次轮换定义。
2. 结果可继续当前词书今日计划；报告进入可筛选错题本，保存后返回报告/错题本自动刷新。
3. 审计闪卡、释义选择、拼写、混合题型的内容要求；缺内容解释降级，Unicode 拼写不归空，空答案不算正确。
4. 当前词条详情、重听和跟读保持原词条身份；无录音不伪造媒体，继续使用既有本地播放能力。
5. 增加真实 SQLite 页面闭环、重复词/跨词书、筛选边界、内容降级及窄屏回归；执行相称分析、全量测试与 Windows Release。
6. 完成七语言文案审计、changelog、权威进度与本地提交。

## 风险与边界
- 同词以稳定词条身份合并，跨词书不按词面合并；题位持久化仍逐次提交，不改账本或调度算法。
- 再练创建独立会话与队列，今日计划复用现有预览和过期校验，不覆盖已保存会话。
- 拼写只接受原词条词面按统一大小写/空白/标点规则比较，不臆造同义词或更改词库；不新增网络服务。
- 保留未跟踪词库和用户资料，不做历史 catalog 清理、真实用户迁移、推送或发布。
- Android 真机、50k 真实样本与完整性能采样仍独立待验；本轮自动化结果不代替这些门槛。

## 验证与完成记录
### 实施口径
- `PracticeRoundOutcome` 从不可变已提交答案取每个稳定词条的最后一次质量；回答数/回忆率/四档/客观数仍逐题位计数，Hard 可计回忆成功并同时需要加强。原回执和 SQL schema 不改写。
- 完成结果的加强按钮位于概要后，七语言窄屏可达。再练通过新路由替换完成页，新 UUID/队列且不带原 rotation；原轮次重开仍保留原语义。继续今日任务使用 `PracticeTodayPlanCard` 同一计划预览和过期校验，标明当前词书；无选定词书时不显示永远 Processing 的计划卡。
- 报告/错题本监听独立 practice revision，错因 ActionChip 可预选筛选，词书/到期/错因/查询取交集。Again 虽由原 SM-2 保存明日 nextReview，失败 streak 仍立即到期；空列表的开始/打乱按钮禁用。
- 本轮统计与再练使用含词书的 stable identity；现有 dashboard 收藏成员仍沿用 collectionReferenceKey（有意跨书共享），不擅自做成员关系迁移。修复当前书遮蔽答题时记录代表词的投影问题：snapshot 的书/词身份优先，旧 bare-word fallback 原样保留。
- 详情 `lockToInitialEntry` 保留练习词身份，复用 AppState 详情 hydrate 缓存，不移动学习/播放游标，不开放此入口编辑原快照；跟读显式启动。无录音字段不等于无 TTS 能力，沿用用户原语音设置和既有本地失败降级；不承诺本轮已验证音频硬件或真实 ASR。
- `PracticeContentPolicy` 每轮建一次释义候选：选择题需自身有效释义与至少2个不同的有效干扰释义，重复意义忽略大小写/空白/标点；拼写需释义及非空可判定词面；mixed 仅轮换可用类型，缺内容显示原因。闪卡可自评，但明确缺释义且不生成答案。
- 拼写接受完整原词面的 Unicode 字母/数字/组合符比较，忽略大小写/空白/标点，变音符号有意义。不把 variations/同义词/斜线分隔词面自动拆成别名；未引入 Unicode NFC/NFKC 转换（组合编码差异仍按原码点），不改词库来掩盖判题边界。
- 会话页从1788降至1548行，结果编排拆为257行 part，内容策略69行、结果模型41行。结果part保留声明式布局编排（build超过100行），业务规则与内容策略均独立，避免仅为行数机械切分。存量 AppState/错题本/会话页仍超建议行数；本轮只抽离独立职责并保留现有 writer/反馈编排，不机械拆分或宣称性能提升。

### 逐项样例核对
| 输入/路径 | 已核对结果 |
| --- | --- |
| alpha 同一轮 Again→Good | 2次回答、1个唯一词、0个待加强；重开数据库和恢复后仍一致 |
| 两词分别 Again/Good 后加强 | 仅 Again 原词进入新会话，无原轮换定义，原2回执保留并新增1回执 |
| Hard | 回忆成功，仍进入待加强；质量与客观正确性沿E1分别统计 |
| 跨书同词/同UID两次Again | 2个唯一词、错因计2，不按词面合并；普通跨书不同引用可按词书筛选 |
| 同收藏引用A记录错题、当前改选B | 回归修复前实际取B的ID3而期望A的ID1；修复后筛选与启动始终取记录A |
| 词书+到期+错因+查询 | 实际页面启动精确交集词单；成功后返回空筛选禁用开始，报告增加新一轮 |
| 缺释义的选择/拼写/mixed | 明确提示并使用flashcard，持久回执题型为flashcard |
| 本轮只有2个不同释义 | 无2个有效干扰项，不生成空/伪造选择，解释后闪卡自评 |
| 俄语/阿语/日语干扰意义 | 3个有效不重复选项；中文/韩语/西里尔/阿语拼写不再归空 |
| élève / eleve；ice cream / Ice-cream! | 前者不等，后者相等；空输入与纯标点不正确；不擅加词形别名 |
| 无录音字段的原词条 | 详情/重听/跟读入口保留该词，无自动识别或新网络依赖；实际音频设备待验 |
| 七语言375dp+1.5倍字体、德语键盘300dp | 无布局异常，主操作48dp可达；英/德实际字体PNG已逐张查看，弱词再练已前移首屏 |

### 已执行检查
- 新增25项：4项纯内容/结果领域测试与21项真实SQLite/页面/布局回归。最新 `flutter test --no-pub test/practice_content_policy_test.dart test/practice_result_workflow_test.dart test/app_state_practice_test.dart` 联合38项通过，`build/plan497-target-test.log`。
- 早一轮相关联合241项通过；随后追加跨书共享引用与键盘回归，最终以本轮全量结果为准，不用早一轮数量代替当前执行。
- `node scripts/audit_i18n_placeholders.js`：16403 key、1060占位符key，missing/mismatch/missingParams全0。`node scripts/maintain_i18n_catalog.js --limit 20`：15147 registry、12884 literal refs、3519潜在未引用（原3516+本轮退休3）、417旧source、14 active/ready、blocked0，fatal全0。旧helper/catalog Dart插值扫描均无匹配（rg退出1），新增12/更新1/退休3 key；不处理历史清债。
- 截图：`build/plan497-en-result.png`、`build/plan497-en-actions.png`、`build/plan497-de-result.png`、`build/plan497-de-actions.png`，通过测试进程环境 `PRACTICE_RESULT_CAPTURE=1` 生成；仅为Widget实际字体渲染，不冒充设备截图。
- `flutter test --no-pub --reporter expanded`：1289项通过、1项opt-in跳过，退出0，`build/plan497-full.log`；`flutter build windows --release --no-pub`（进程CARGO_BUILD_JOBS=2）：77.5秒通过、退出0，`build/plan497-windows.log`，产物`build/windows/x64/runner/Release/`。
- 23个变更Dart文件执行 `flutter analyze --no-pub --no-fatal-infos <本轮23文件>`：退出0，0 error/warning、37条既有info，`build/plan497-analyze.log`；同23文件 `dart format --output=none --set-exit-if-changed` 退出0、0 changed。Python runner语法解析通过。

### 最终Windows实际应用进程
- `python scripts/run_practice_process_recovery.py --workflow` 退出0，最终整体PASS，`build/plan497-process.log`。正式main_native→bootstrap→DI→AppShell，沿用隔离目录/空凭据/离线HTTP sandbox，不改真实用户数据。
- 最终目录：`build/practice_process_runs/02e8ca7c0ba74131a2ec3869b1137cbd/`，原session `5b6067b8-0558-4fc7-9917-ef24c27307ba`。first PID53996在cursor2保存Again/Hard后终止，second PID38344恢复并保存Good/Easy至cursor4后终止，verify PID38488恢复完成结果。
- 第三进程实际点击结果报告→当前错题本→到期筛选→仅alpha新会话→Good保存→返回错题本和报告。新一轮无原rotation，报告/错题本在原路由上更新：最终2个会话、5回执/5事件、2轮历史、今日回答5、错题0/outbox0、WAL完整性ok；原四档回执不变。
- first/second有意强制终止后的Flutter日志不是普通成功；runner核对marker、可执行路径/PID后才终止对应隔离应用，最终verify正常退出0及PASS才作验收。中间一次脚本因报告同名文本的懒构建定位歧义失败，已收紧定位并在最终目录从首进程完整重跑；不以失败日志代替通过。
- 原报告/恢复回归随按钮优先级与回答次数文案更新定位，仍断言原题位身份/计次/历史；UI mock补只读详情接口，未放宽业务断言。不重复跑与本切片无关的旧故障矩阵，不冒充Android或应用DELETE证据。

## 未处理与下一步
- 下一项484-G1：真实15k完整冷/热、页面可交互、帧/内存和20次进入退出采样，先复现瓶颈再优化；随后H1最终跨端流程。
- Android/低端设备、50k真实样本、应用DELETE模式、实际声音/麦克风与跟读硬件验收仍待；不以Windows或Widget证据代替。
- 继续保留legacy未知owner拒绝；canonical迁移/共享收藏成员重定义、Unicode规范化与额外可接受别名、AI授权/联网均不混入本切片。


## 交付核对
- 已先更新changelog，再更新PLAN_453/484、模块与开发指南；PROJECT_DOMAIN核对范围/版本不变。7份本轮文档的116个本地链接均有效，差异检查通过。
- 仅精确暂存本轮源码/文案/测试/计划文档，保留原未跟踪词库、脚本和恢复材料；在当前zn分支本地提交，不推送或发布。
