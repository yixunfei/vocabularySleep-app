# PLAN608 分散首次目标验证

仅扩展诊断入口，无业务、schema、版本或本地化改动。真实50k数据从既有S3样本导入隔离库；25个区段按固定排列各访问一次，实际前缀对话框提交后要求目标WordRow可命中、当前ID一致。只读SQL独立复核前缀、首个匹配ID、排名、50000数量、integrity和原始源SHA。

结果：25次全部成功，p50 39.736ms、p95 52.492ms、最大300.463ms（首次1500位置）。896操作帧有2慢build、2慢raster：首次最大build17.509ms/raster16.949ms；28100位置build17.448ms。默认16.667ms阈值，帧按实际buildStart归属；就绪时间不含随后400ms稳定等待，但帧包含该等待。分布不是每个位置的重复p95。

主词表全程0条、未标已加载。null retainedWords表示没有Indexed范围，不代表整个应用没有已解码词条。SQL参考预查询和导入会暖缓存；这是首次访问不同远端区域，不能冒称冷磁盘、SQLite冷缓存或设备内存安全。首次任意OFFSET的结构性回退仍存在。

验证命令：

```powershell
# 新GUID隔离根及 .practice-process-test，环境设置见 artifacts.json 对应日志/根
# RUN_PREFIX_JUMP_PROFILE=1; PROFILE_DATASET=real50k
# PREFIX_PROFILE_SCOPE=deferred; PREFIX_TARGET_SET=scattered
# LEARNING_TRACE_STREAM=1; CARGO_BUILD_JOBS=2
flutter drive --profile --no-pub -d windows --dart-define=LEARNING_PERFORMANCE_TRACE=true --driver integration_test/support/learning_trace_driver.dart --target integration_test/learning_prefix_jump_profile_test.dart
python -B docs/learning/performance_608/summarize_scattered.py $root K:/wordbook_samples/learning_524/en_zh_ecdict_real_50000.json
python -B -m unittest discover -s docs/learning/performance_606 -p test_*.py
python -B -m unittest discover -s docs/learning/performance_607 -p test_*.py
python -B -m unittest discover -s docs/learning/performance_608 -p test_*.py
flutter analyze --no-pub integration_test/learning_prefix_jump_profile_test.dart integration_test/support/prefix_profile_targets.dart
```

10项Python通过；606实际帧摘要与冻结结果一致。2文件分析/格式通过。未重复全量与Release；606全量1762通过/21跳过仍为最近业务基线，正式app.so SHA核对未变。初次分析1条括号info已修复。i18n新增/退休0，无文案触达，605审计结果保持。

下一步针对首次跳转300ms与任意OFFSET回退检查实际调用成本，避免继续重复同类端点验收；完整恢复、冷帧、设置修复写入和外部设备门禁继续保留。
