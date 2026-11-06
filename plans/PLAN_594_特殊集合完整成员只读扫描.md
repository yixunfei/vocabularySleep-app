# 计划594：特殊集合完整成员只读扫描

- 日期：2026-11-06
- 状态：已完成（独立读取契约，AppState接入另续）
- 负责人：Codex

## 目标与步骤
1. 为592同步恢复提供独立原生只读服务：同一事务读取两个集合，按主键游标分批读取UID；缺少UID时才有界读取完整词条，保留原身份语义。
2. 验证分页边界、稀疏ID、空集合、缺失词本、UID清洗、原始内容/字段回退、失败后重试和文件不变。
3. 使用既有真实50k数据库对照完整词条身份，记录宿主耗时/事件循环让出及SHA；不把宿主计时当页面帧率。
4. 运行专项、分析与相称回归，先更新CHANGELOG再回写453并提交。

## 边界与风险
- 本切片先完成读取契约，不接AppState。随后必须补刷新合并、提交屏障、集合/数据库变化及销毁守卫，才能替换同步恢复；当前页面阻塞不宣称修复。
- 不修改数据库/词条/设置/schema，不创建缺失源文件，不缩减集合，不返回部分成功，不改变公开Set可变性。
- 新增/退休i18n key均0，无文案调用修改；不处理历史文案债务。Android真机与其他453门禁保留。

## 实施发现与中间结果
- getWords始终以非空子表字段覆盖inline，getFullWordsByIds则优先inline；新增有界getCollectionKeysByIds保留前者，避免复用导致恢复身份改变。测试包含原文派生身份、inline-only UID及故意冲突的子表/inline字段。
- 首次原文身份断言误以为raw前缀，实际summaryMeaningText会派生gloss，已按原实现修正。后加inline UID测试最初误把仅原文entry_json当完整结构，首次全量因此失败；已补word字段使夹具确实进入结构化解码，单独两项通过。
- 首次50k专项30秒超时的归因未分段，不当旧扫描耗时。放宽专项上限后4:36通过，实际旧扫描7.120秒、两书读取11.428–12.648秒，其余主要为无序深比较开销。后改等价长度+双向差集检查，避免测试本身O(n²)，不降低完整成员校验；中间报告保留。部分中间测量与全量回归重叠，不作独立性能样本。
- 源SQL实查50000条中43195条顶层UID缺失，不能按“全部UID快速路径”评估。后台完整回退是必要语义；不宣称墙钟数量级提速。

## 验证命令与证据
- 最终`flutter test --no-pub --concurrency=4`：1742通过、18条件跳过、4:52、exit0，新增一个真实50k opt-in跳过；初次失败日志保留。此结果包含最后的结构化UID/字段冲突夹具。
- `flutter test --no-pub test/special_collection_worker_test.dart test/special_collection_restore_test.dart test/practice_collection_worker_test.dart test/app_state_collections_async_test.dart`：16项联合；结构化夹具修正后另跑恢复文件2项。
- 设置`REAL_50K_DATABASE`为既有search537原始只读源、`SPECIAL_COLLECTION_REPORT`为`docs/learning/performance_594/native_host.json`后，`flutter test --no-pub test/special_collection_real50k_test.dart`：最终48秒、1项通过。长度及双向差集校验完整50000成员、SQL integrity与源SHA不变。
- 最终宿主旧同步一书7.025406秒，后台连续两书三次11.315947/11.378372/11.349849秒，主5ms计时器2262/2275/2269次；两次读同一真实源书，不伪称两个独立真实特殊书或页面帧率。
- `flutter analyze --no-pub`目标5文件无问题；`dart format --output=none --set-exit-if-changed`目标5文件及`git diff --check`通过。
- 本轮未接入应用，不重复原生Profile/正式Release；最近应用Release仍属593，不当本切片重新构建。PROJECT_DOMAIN范围、1.0.2+3与schema未变。运行日志及SHA见[regression](../docs/learning/performance_594/regression.json)。
