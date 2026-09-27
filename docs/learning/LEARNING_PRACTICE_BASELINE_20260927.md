# 学习与练习阶段 0 基线画像

## 采集信息

- **采集日期**：2026-09-27
- **分支**：`codex/plan-453-execution`
- **样本**：`assets/en_zh_15000_wordbook.json`
- **方式**：`node scripts/profile_learning_wordbook.js`
- **性质**：离线结构画像，不代表移动端性能结论
- **环境**：Windows，Node v22.17.0；代码起点为 `c9795400`，不代表 Android profile 构建
- **SHA-256**：`38fb7fdc1aea419a9f18bdba3cab97748f308240f0f0b96fb2823c01670870ca`（由画像脚本写入机器可读报告）

## 词库结构结果

| 指标 | 结果 |
| --- | ---: |
| 文件大小 | 32,480,966 bytes |
| 条目数 | 15,000 |
| `normalized_word` 唯一值 | 15,000 |
| `normalized_word` 重复组 | 0 |
| 重复条目（首条之外） | 0 |
| 平均条目 JSON 大小 | 1,169 bytes |

`word`、`normalized_word`、`meaning`、`meanings_zh`、`parts_of_speech`、`pronunciations`、`forms`、`examples`、`affix_hints`、`synonyms`、`antonyms`、`related`、`derived`、`phrases` 和 `similar_words` 均存在于 15,000 条记录中；`frequency_rank` 仅存在于 3,470 条记录（约 23.1%）。画像按递归非空规则统计字段值，机器可读报告写到 `build/wordbook-profile-20260927-v3.json`。

数组型字段的非空条目数为：`pronunciations` 5,659、`forms` 4,317、`examples` 1,959、`synonyms` 1,266、`antonyms` 333、`related` 937、`derived` 1,347、`phrases` 938、`similar_words` 1,774；`meanings_zh` 和 `parts_of_speech` 为 15,000。该统计只描述输入内容，不决定 v2 删除策略。

## 空数组观察

脚本同时记录数组字段的存在数、空数组数和元素总数。当前样本中 `forms`、`examples`、`synonyms`、`antonyms`、`related`、`derived`、`phrases`、`similar_words` 存在大量空数组；这些字段仍需结合产品展示和导入恢复语义判断，当前不执行删除或合并。

## 未采集项

- 50k 词库：当前工作区没有可作为固定样本的 50k 文件。
- SQLite 数据库大小、迁移耗时和用户进度映射：需要复制数据库样本后采集。
- 学习首页、搜索、详情、练习首屏、下一题和答题写入 profile：需要固定构建类型、设备和操作步骤后采集。
- 判题、SM-2、播放和迁移回归：本切片未改变这些运行时行为，后续切片补齐固定测试清单。

## 后续动作

1. 为词库 v2 映射定义保留、合并、丢弃和无法映射字段的统计模型。
2. 准备可脱敏的 SQLite 复制样本和 50k 规模测试输入。
3. 在目标 Android 设备上补采性能数据后，再决定查询/导入优化的实现顺序。
