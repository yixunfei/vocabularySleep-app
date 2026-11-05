# 计划538：延迟词库双向游标分页

- 日期：2026-11-06
- 状态：已完成（本切片；主计划仍进行中）
- 主线：PLAN_453阶段2，延续PLAN_537。

## 目标与步骤
1. 读取真实50k隔离库，测量无搜索深页OFFSET与复合排序游标的查询计划、执行步数及25次耗时，不修改原始库。
2. 为延迟大词库添加基于(sort_index,id)的前/后页查询；复用相邻已读页边界，限制游标缓存并随查询/词书/数据版本失效。保持重复sort_index的稳定顺序、完整可达与首尾语义。
3. 验证正反分页、稀疏/重复排序、词书隔离、空页、缓存失效及随机跳转回退；执行适当全量测试、分析和真实库核对。
4. 更新changelog、主计划与证据，完成切片后提交。

## 边界与风险
不改搜索谓词/schema/播放/持久化协议。首次随机offset定位仍可能需要一次排序索引扫描，不能把相邻页游标收益宣称为任意随机访问O(1)；已加载整书仍独立保留。游标必须有稳定id和sortIndex，否则使用现有读取；无效/旧代次边界不得跨词书复用。真机、长时峰值、真实AI及用户暂缓的迁移/兼容不纳入本切片完成声明。

## 实现与当前验证

- 原生查询使用wordbook_id约束和(sort_index,id)严格前/后边界；反向SQL DESC取数再恢复ASC。限0～100，空页/末页正常返回，复用idx_words_sort_index，无schema变更。
- AppState仅在无搜索、未完整加载的大词库且limit<=100时查找相邻游标；最多64个标量边界，随既有页缓存失效。首次随机offset回退，非相邻/缺失稳定身份不伪造游标。搜索、完整已加载词表、宽批量读取保持原路径。
- 34项数据库/缓存/启动定向通过；AppState5项通过，明确首次0/960走offset、60/1020/900走前/前/后游标，criteria改变后1080重新走offset。
- `REAL_50K_DATABASE=<537隔离库>/support/vocabulary.db CURSOR_PROFILE_REPORT=build/learning-538-native-profile.json flutter test --no-pub test/wordbook_cursor_real50k_test.dart`9秒通过；生产原生服务只读正反遍历全部50k，各834页，顺序/完整性/文件前后SHA相同。测试通过既有连接适配器避免初始化/migration，不触碰源库。
- 原生服务25样本p95（offset/游标，µs）：60处1131/1113，24000处1798/1189，48000处2334/1016，含解码。独立Python SQLite SQL-only第48000页VM步数192863→1074；引擎版本与样本分开记录，不能混作同一计时。
- 分析0 error/warning，5条既有AppState info；初次新增测试括号lint已修，复查无提示。全量exec74037运行中；正式Windows Release94.2秒已输出通过，exec20774待收取终态。证据位于[performance_538](../docs/learning/performance_538/native-profile.json)。

## 最终验收

全量exec74037退出0：1593通过/4 opt-in跳过，4:02；真实50k opt-in已另行9秒通过，默认跳过不代表未跑。正式Windows Release exec20774退出0、94.2秒。10文件分析0 error/warning、5条既有info，初次新增测试括号提示已修并单文件复查无提示；格式10文件无变化，diff检查通过。

i18n新增/退休0；audit16478/1075所有缺失/不匹配0；maintain --limit20报告3520未引用/417旧source/15 ready fatal0，旧helper/catalog插值扫描0匹配（rg退出1）。不清历史债务。PROJECT_DOMAIN范围/版本核对不变，无需修改。验证命令和日志SHA见[regression.json](../docs/learning/performance_538/regression.json)，当前无运行句柄。

阶段2整体仍未完成：本切片覆盖无搜索延迟相邻页，首次随机定位仍OFFSET，完整整书与内部100000宽默认值、持续UI帧/峰值及真机另验；不把服务全库遍历当完整UI全库滚动。下一步检查整书加载/宽默认值的真实消费者与作用域，再补长期页面观测。旧迁移兼容继续暂缓。
