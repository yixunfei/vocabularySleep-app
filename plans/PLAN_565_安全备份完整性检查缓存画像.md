# 计划565：安全备份完整性检查缓存画像

- 日期：2026-11-06
- 状态：已完成
- 目标：先在已验证的真实50k独立安全备份上，比较不同连接页缓存下的完整integrity_check成本，判断3秒备份是否值得调整缓存；不按假设改产品。
- 范围：只读opt-in测试；连接级cache_size仅实验，关闭后消失；每轮完整integrity_check，不替换quick_check，不跳过索引校验。
- 验证：每次新连接，默认/8MiB/32MiB交错和逆序，所有结果ok、数据库50000词及SHA保持；默认跳过、分析/格式。
- 风险：OS缓存与页缓存不同，不称冷盘/p95/应用内存；更大页缓存增加内存需求，只有明确证据再评估生产设置。源文件/备份不写入不删除。
- 边界：无schema/文案/catalog/迁移改变，真机/IME/TTS/真实AI门禁与旧兼容暂缓保持。
- 参考：SQLite官方PRAGMA cache_size与integrity_check（https://www.sqlite.org/pragma.html#pragma_cache_size，https://www.sqlite.org/pragma.html#pragma_integrity_check），采用完整检查语义与连接级缓存，不放宽校验。

## 结果与决策

- 使用564第二次安全备份（351514624 bytes），SHA `214cc2d80453ae62e786f3e2fc8f03e74aec9806ba7593209b1d3f71d62af7e0`前后不变。所有六连接journal=delete、词条50000、租约0、完整integrity_check=ok，下一连接默认cache_size仍为-2000。
- 交错/逆序完整检查：默认1803527/1868405µs；8MiB1544546/1719961µs；32MiB1337725/1346439µs。新SQLite连接≠冷OS缓存，两样本不称p95；读取的是现有已验证备份，不包含VACUUM/凭据清理/发布。
- **保持生产缓存不变**。32MiB在本机约节省0.5秒，但增加临时页缓存预算，且未测移动端/应用峰值，不优先采用；8MiB收益更小且波动。完整检查、凭据清理和备份保障全部保留。下一步回到约10.7秒的完整词条恢复，检查字段归一化/合并的重复工作，不降低一致性要求。

## 验证

- 设置`REAL_50K_SAFETY_BACKUP`与`SAFETY_CACHE_PROFILE_REPORT`，`flutter test --no-pub test/safety_snapshot_cache_profile_test.dart`：1项15秒通过/exit0；不设置变量同命令：1项默认条件跳过/exit0。
- `flutter analyze --no-pub test/safety_snapshot_cache_profile_test.dart`：No issues found/exit0；`dart format --output=none --set-exit-if-changed test/safety_snapshot_cache_profile_test.dart`：1文件不变。git diff --check通过。
- 未修改生产代码，未重跑全量/Release。i18n新增/退休0，无catalog/AppI18n/文案改动，审计未重跑；PROJECT_DOMAIN产品范围与1.0.2+3版本保持。

证据：[只读检查样本](../docs/learning/performance_565/cache.json)、[验证记录](../docs/learning/performance_565/regression.json)。主计划仍进行中，真机/IME/TTS/真实AI及旧迁移兼容暂缓不变。
