# 计划580：异步卡片后完整会话原生回归

- 日期：2026-11-06
- 状态：已完成（诊断切片；主计划继续）
- 目标：在PLAN579接线后复测真实50k完整会话进入/两次答题/退出/恢复，更新剩余延迟与帧证据。

1. 使用新标记隔离目录和既有完整队列Profile目标，不重用密集卡片二进制、不改源库。
2. 校验50000ID队列/恢复定义、cursor2、2条回执事件、租约释放/完整性/源SHA。
3. 按原始buildStart时间戳划分阶段，记录各阶段build/raster和RSS采样；比较历史证据时说明单次环境差异，不宣称p95/设备达标。
4. 根据当前最长延迟决定下一步优化，保留原始日志与失败，不弱化完整队列、安全备份和恢复检查。

本轮优先诊断，不改生产逻辑、schema或文案；如发现需修复的问题另列具体范围。全量与Release已由PLAN579验证，纯诊断不重复跑无关套件。

## 验证结果

- Windows Profile构建78.8秒，原生完整流程1:05、2项通过、exit0；原运行session42418已结束。日志build/learning-580-native.log，SHA见[regression](../docs/learning/performance_580/regression.json)。隔离root仍保留，见[independent](../docs/learning/performance_580/independent.json)。
- 进入7.388253秒，恢复9.760384秒，两次答题73.533/93.667ms；对比571单次6.218104/10.287157秒，进入更慢、恢复略快，不把不同运行环境下的波动归因为本轮代码收益。
- 按buildStart划分进入594帧、恢复789帧，最大build8.396/8.819ms，最大raster14.807/15.232ms；全部阶段build/raster零帧超过16.667ms。36帧的回调标签与实际阶段不同。采样RSS最大611676160字节、进程高水位629833728字节，非精确峰值或Dart堆。
- readonly SQL独立检查50000ID完整队列与恢复定义、cursor2、paused、2回执/2事件、租约0、integrity_check=ok；源JSON SHA保持33232279d8ba053f8e4668da909702cedccf6038441e96f8db737474b77cdc5d。
- `python docs/learning/performance_580/test_summarize_full.py`：2项通过。覆盖阶段起点包含/终点不包含、采样前、回调错标、原始时长不一致拒绝；572原始样本回算与既有唯一采样前慢帧结论一致。
- `python docs/learning/performance_580/verify_full.py <root> <source>`和`summarize_full.py <root>`通过，原始与汇总证据已归档。仅诊断，生产逻辑/产品范围/版本/schema不变；不重复579全量/Release。i18n新增/退休0，未触达catalog/UI/AppI18n，不重跑审计。

## 后续与边界

完整会话等待仍长，下一步优先恢复的分段墙钟成本，结合570已有采样核对当前解码、校验、安全备份和写入所占成本；保持完整队列、源身份校验和备份，不以跳过校验换速度。帧流畅不等于加载快，本单次Windows运行不替代多次操作分布、Android/IME/TTS/真实AI验收。主计划继续进行。
