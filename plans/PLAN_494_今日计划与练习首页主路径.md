# 计划 494：今日计划与练习首页主路径

- 创建日期：2026-10-31
- 状态：已完成（D1练习首页子项；D1整体仍部分完成）
- 负责人：Codex
- 上级：[PLAN_484](PLAN_484_学习练习体系化实用性与性能迭代规划.md) D1；进度入口仍为 PLAN_453。

## 目标与步骤
1. 建立不可变今日计划：当前完整词书、不受搜索/收藏/任务筛选影响；到期优先，按唯一已提交词扣减新词/复习配额。
2. 无目标默认新词10/复习100；有目标遵循每日配额（目标掌握词数与期限作为目标进度信息，不把每日配额动态反复缩减）。目标指定其他词书时提示切换，不借当前范围代算。
3. 首页同一计划显示数量并启动原顺序队列；恢复入口保持最前。跨日/前后台刷新，启动前核对范围/修订/日期与最新队列，变化先刷新，禁止暗换显示词单。
4. 服务、真实SQLite、页面与窄屏回归；文案七语言审计、分析/格式、全量回归与Windows构建。
5. 更新changelog、进度与本地提交。

## 风险与边界
- 不改SM-2、答案事务、恢复契约、canonical迁移或AI。重复题位仍各自计答题次数，只有每日额度按唯一词扣减。
- 新词定义为已跟踪次数全发生在当天的词；使用真实进度次数与当天事件数交叉判断，旧记录缺事件时，使用当天lastPlayed保守归复习，不臆造新词额度。失败提交无事件，不扣额。
- 首个切片聚焦练习首页；学习Tab入口协同和高级区收拢若未交付必须明确保留D1未完成。
- 不触碰原有未跟踪资料，不宣称Android/50k或设备性能通过。

## 验证记录
- 新增13项回归：7项计划模型、3项Widget（原样启动/陈旧日期拒绝、七语言375dp/1.5字体/48dp、加载失败重试）、3项真实SQLite/AppState/首页集成。新测试与既有持久化联合29项通过；首轮计划模型及既有UI smoke联合179项通过。
- 数据库重开测试证明当天重复题位只扣一个新词额度，次日恢复额度；事务故障不扣额；首页直接启动展示词单，并在首题前写入恢复快照。此处是Widget/AppState与真实库证据，不冒充应用进程或Android验收。
- 首轮集成测试遇到销毁后暂停写入进入fake async导致等待；将页面销毁与writer排空一起放在tester.runAsync后可完成，随后补齐正式主题消除测试fixture断言。中间中止/失败不作为通过证据。
- 变更11个Dart文件分析0 error/warning、35条既有info；格式0 changed；git diff --check通过。AppState/练习页/smoke原本超出文件建议，本轮局部接线；新职责独立文件，练习页净减少150余行，不混入全文件重构。
- i18n：新增9 key、退休8 key，CSV/registry七语言及占位符审计missing/mismatch/missingParams均0；维护报告fatal均0，activeRetirements=8、ready=8。3513潜在未引用（原有3505+本轮退休8）/417旧source均保留；旧helper与catalog Dart插值扫描无匹配（rg退出1）。不执行--apply-retirements，不创建平行locale文件，运行时沿用CSV。
- 原始日志位于build/plan494-*.log，不入Git；最终全量与Windows复验结果如下。

## 未处理与下一步

- D1仍需学习Tab入口协同、首页辅助设置/详情收拢，以及目标修改/导入锁定/切书/恢复优先级的更完整实际页面矩阵；现有恢复入口保持最前，但未新增自动选择恢复会话策略。
- 无50k真实样本或Android设备；未采页面/帧/内存前后性能，不宣称提速。Windows构建与Widget窄屏不是设备触控验收。
- 不改SM-2或新增质量四档；E1/F1按PLAN_484后续队列推进。产品范围/版本仍1.0.2+3，已检查PROJECT_DOMAIN并同步当前实现说明。
- 今日查询按当前词书与事件(word_id, created_at)索引聚合，不新增跨构建缓存；大规模实际调用/扫描量仍由A/G补测。无ID条目不进入按持久身份去重的今日队列，自由练习保留原有临时词能力。

## 最终验收

- `flutter test --no-pub --reporter expanded`：最终1224项通过、1项opt-in跳过，退出0；日志`build/plan494-full-verified.log`。最终源码重跑，未按旧测试数推算通过。
- `flutter test --no-pub test/learning_today_plan_test.dart test/app_state_durable_practice_test.dart --reporter expanded`：29项通过，退出0；日志`build/plan494-target-final2.log`。
- 11个变更Dart文件`dart analyze`：0 error/warning、35条既有info；最终计划模型/测试补验无问题。11文件格式0 changed，最终模型/测试复验同样0 changed。
- 进程级`CARGO_BUILD_JOBS=2`运行`flutter build windows --release --no-pub`：最终103.3秒构建通过、退出0；日志`build/plan494-windows-verified.log`，产物`build/windows/x64/runner/Release/xianyushengxi.exe`及同目录依赖。
- i18n audit/maintain、旧helper/catalog插值扫描通过，结果见上文；相关6份文档97个本地链接存在；`git diff --cached --check`通过。
- 仅提交本切片20文件，保留原有未跟踪资料；不推送、不发布。下一步继续D1剩余，再E1/F1，不将本切片标为PLAN_453整体完成。
