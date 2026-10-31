# 计划492：练习继续入口与实际页面恢复

## 基本信息
- 日期：2026-10-31
- 状态：已完成（484-C2完成，C3后续）
- 上游：PLAN_453、PLAN_484的484-C2，PLAN_491恢复契约

## 步骤
1. 练习页顶部提供单一已保存练习入口，不依赖当前词书加载状态；列表未完成优先/最近更新优先，按50条分页，可继续、查看结果或结束本轮。
2. 恢复前读取权威回执，原ID/原顺序/原偏好及轮换定义接入实际引擎；重建本轮反馈，不再次shuffle或start计次，完成直接看结果。
3. 取消加载/返回不改答案；结束确认后标为abandoned，保留答案/事件/任务。旧版本/删除或替换内容提示不可续，允许结束完整格式的无效会话；模块禁用阻止导航及答题。
4. 375dp/键盘/字体放大与七语言验证，真实SQLite页面退出/重建/末题/重复与临时词/切书/取消和放弃回归；全量、构建、审计、进度及本地提交。

## 范围与风险
- 恢复以C1实际读取为权威；多个会话不自动替换，选择哪轮只恢复哪轮。返回或开始新轮均不删除其他记录。
- 已确认答案沿用原payload，不回放旧写入口；末题结果不得重复历史。未确认输入/弹窗/揭示按契约重置。
- 当前词书或筛选变化不影响恢复原词单；词书/词条删除或身份变化安全失败，同身份内容采用当前值。恢复轮次结果的主操作仅重练原词单，新范围回首页选择，不把当前词书的下一批接到旧会话。
- 旧缺上下文记录保留并提示不可续；不伪造恢复，不清理原始记录。原生存储受限平台显示可理解错误，不提供假成功。
- 不启用AI、不改产品版本；C3实际应用进程恢复及Android设备验收独立保留。

## 实现结果
- `PracticePage`顶部按钮进入`PracticeRecoveryPage`，不依赖当前是否选中词书；列表50条分页，未完成在完成/旧记录之前，再按最近更新时间排序。不会自动替换其他未完成会话，返回/新开轮次不删除其他记录。
- 继续前调用C1读取API核实权威游标/回执，之后`PracticeSessionPage.recovered`恢复原引擎并重建记住/弱词/错因反馈，沿用原ID/定义和已洗牌顺序，恢复五项偏好，不覆盖全局偏好。末题完成直接进入结果，无旧start/finish计数或任务副作用重放。
- 恢复时当前词书/筛选不参与队列。结果主操作仅重练原词单（新UUID），不从已切换的词书拉下一批；明确提示新范围回练习页开始。未确认的输入/弹窗/揭示重置；仍使用现有题型内容降级规则，F1内容审计保持后续。
- 结束确认写abandoned，保留答案/事件/任务，取消无变化；结束失败后的重试刷新列表核对持久状态，不沿用上一次恢复动作。取消加载或模块禁用后，即使读取晚到也不导航；初始禁用后重新启用会触发尚未请求的列表加载，避免永久停在加载态。
- 缺上下文/过新格式显示不可续；内容删除/词书删除或身份变化显示恢复失败并允许结束完整格式的无效会话。事务入口额外核对当前词面/UID，避免恢复后内容被替换仍将旧答案写到新词。
- `practice_recovery_widgets.dart`只承担卡片/错误展示；沿用现有Flutter Material基线，已读取本机DESIGN（其建议仅适用于Web，不套用到Flutter）。未调整toolbox或产品版本。

## 验证命令和结果（2026-10-31）
- 新增`test/practice_page_recovery_test.dart`18项真实SQLite/Widget回归、独立测试harness；强化C1存储恢复的删除/替换后提交拒绝断言。
- `flutter test --no-pub test/practice_page_recovery_test.dart test/practice_session_recovery_test.dart test/app_state_durable_practice_test.dart test/practice_session_writer_test.dart test/practice_writer_ownership_test.dart --reporter expanded`：82项通过，退出0，`build/learning-492-target.log`。
- `flutter test --no-pub --reporter expanded`：1209项通过、1项opt-in采样跳过，264秒、退出0，`build/learning-492-full.log`。后续结束失败重试语义、模块初始禁用/重新启用与测试字体预览收口，经最终`flutter test --no-pub test/practice_page_recovery_test.dart --reporter expanded`18项通过复验（退出0，`learning-492-final-ui.log`），没有重复全量推算新数字。
- `dart analyze <build/learning-492-dart-files.txt列出的10文件>`最终无问题、退出0（`build/learning-492-analyze-final.log`）；相同文件`dart format --output=none --set-exit-if-changed`10文件0 changed。初期fixture缺少数据库extension import、字体缩放未传到Navigator、滚动后未pump导致点击未命中均已修正；失败命令不作成功证据，不通过关闭tap warning掩盖问题。
- `$env:CARGO_BUILD_JOBS='2'; flutter build windows --release --no-pub`首次120.5秒通过、退出0；增量复验103.1秒通过，包含模块首次启用边界的最终构建72.2秒通过、退出0，`build/learning-492-windows-final.log`。原生构建不等同于设备操作验收。
- 已实际查看375dp/1.5字体Widget截图`build/learning-492-recovery-375.png`：标题/进度/状态可读，主操作与结束操作可触达且无横向溢出；七语言结构和48dp热区、键盘下拼写输入可达由测试验证。截图使用本机Segoe UI/Material Icons测试字体，未改产品字体；初始Ahem占位字形截图不作文本可读性证据。非Android触控或性能验收。
- i18n新增20 key（`practice.recovery.*`），退休0；CSV与registry内zh/en/ja/de/fr/es/ru同步，不创建未使用平行locale文件。`node scripts/audit_i18n_placeholders.js`：16359 key、missing/mismatch/missingParams均0。`node scripts/maintain_i18n_catalog.js --limit 20`：fatal均0，3505潜在未引用/417旧source与基线相同。旧helper和catalog Dart插值扫描无匹配（rg退出1），不清理历史债务。
- 使用临时真实结构SQLite库，不访问原用户库；已核对PROJECT_DOMAIN，范围及1.0.2+3版本不变。5份相关文档85个本地链接有效，差异检查通过。

## 下一步与明确未验
- C2完成；下一项484-C3：真实应用入口的提交故障点、实际进程终止/重启、完成历史/任务、锁等待和备份恢复闭环；不能用本轮Widget退出或AppState重建代替。
- Android真机/低端设备/50k真实性能仍待，按设备资源独立补证据；D1今日计划、E1四档质量、F1报告及G/H继续按PLAN_484推进。
- 旧无上下文记录和legacy owner继续保留拒绝，不自动清理；不启用AI，不推送或发布。
