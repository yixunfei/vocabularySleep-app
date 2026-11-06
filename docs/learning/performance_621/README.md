# PLAN621：恢复元数据合并更新

## 原因与变更

620混合切题p95 110.022ms未达标，worker事务p95 64.969ms。真实50k恢复定义约8.6MB，与小视图/状态字段同存一行；每题先updateRecoveryView、再UPDATE状态，重复更新大行。

隔离SQLite备份、WAL/synchronous=2、交替顺序各30次完整样本：两次UPDATE p95 33.946ms，合并一次16.552ms。[实验数据](sql_comparison.json)只计UPDATE后回滚，不含COMMIT，不当原生UI证明。

生产改动仅两文件：提取只读视图校验，先校验原游标、状态和偏好，再在原答题事务中一次写入view/status/updated_at。独立updateRecoveryView保留原验证/写入；无view参数保留现有偏好；重复回执不回写旧视图。身份、租约、备份、幂等、完整恢复定义、统计与记忆投影、事务提交/回滚不变，无schema或兼容迁移。

## 原生复测

同真实50k/Windows Profile/英文/混合/无额外反馈弹窗，1264×681比例1，新隔离目录连续100题，首题和全部慢值保留：

| 切换 | 数量 | 620 p95 | 621 p95 | 621 max |
|---|---:|---:|---:|---:|
| 闪卡→释义 | 34 | 107.993ms | 77.663ms | 77.822ms |
| 释义→拼写 | 33 | 110.022ms | 70.236ms | 72.268ms |
| 拼写→闪卡 | 33 | 132.764ms | 69.315ms | 71.764ms |
| 全部 | 100 | 110.022ms | 71.764ms | 77.822ms |

当前桌面三类切题均满足p95<100ms。worker事务p95 64.969→34.173ms，包含于往返65.219→34.626ms；publish→ready32.785→32.826ms。两次运行不是受控设备总体分布，SQL隔离实验和旧代码失败回归独立支持重复更新确实被移除；不将全部时间差归为纯CPU收益。

独立核对50000队列/定义ID、100实际题型/正确性回执及恢复mixed设置、事件、游标、暂停、零租约、完整性和源SHA通过；[620/621完整恢复定义queue归一化SHA](recovery_definition.json)一致。该SHA是持久恢复队列字段，不冒充全WordEntry内容重读。133反馈帧0慢build/raster；386切题帧0慢build、1慢raster16.697ms，保留，不宣称零慢帧。

[汇总](summary.json)、[100样本](samples.json)、[400配对事件](trace.json)、[前后对照](comparison.json)。实际输入/轮询/滚动计时规则沿用620，未缩短就绪条件或丢弃慢值。

## 回归与产物

- 新增3条实际SQLite回归：单次行更新/原答案重放/结束状态、失败后view/status/回执/投影一起回滚及重试、无view答案保留偏好。旧代码1通过/2失败（预期1更新，实际2）；修复后79项联合通过。
- 最终全量1788通过/22条件跳过，4:55；3文件分析无问题/格式零改动。首轮null-aware提示已修正。原生93.0秒构建/0:58两项通过；driver插件提示保留，实际JSON/SQL通过。
- 正式lib/main.dart Windows Release87.5秒，app.so SHA c74b8bf226c2b4b4d919f9aebe3e3b4ce2ce4accf6268fb9cd4edb00c196fb20；Android Debug48秒，APK SHA 051d55ffc67cc59a761b545b3498b6215ed34ca218dc05692e11a774e724f57c。版本1.0.2+3/SDK24–36、正式入口在kernel、测试入口缺席、ARM64 ELF和catalog七语言列/源字节一致，旧615 APK备份SHA保持：[包检查](android.json)。Debug仍三ABI，未安装/运行任何设备。
- i18n新增退休0，本轮不涉及UI文案，沿用612实际审计及历史维护债务；范围/schema/版本不变。验证命令与文件哈希见[regression](regression.json)、[artifacts](artifacts.json)。

```text
flutter test --no-pub test/practice_session_recovery_test.dart test/practice_session_writer_test.dart test/practice_atomic_persistence_test.dart test/app_state_durable_practice_test.dart
flutter test --no-pub --concurrency=4
flutter analyze --no-pub lib/src/repositories/native_practice_session_ledger.dart lib/src/repositories/practice_session_recovery_store.dart test/practice_session_recovery_test.dart
```

原生命令沿用[620](../performance_620/README.md)，PROFILE_QUESTION_TYPE=mixed，新根记录在artifacts；verify_answers与summarize_answers严格通过。SQL实验副本不触碰真实用户库。

下一项缓存学习/练习首屏300ms验收；真机/IME/可用内存峰值及暂停canonical迁移仍待。616完整恢复11.794秒保留为旧基线，本轮未重跑完整恢复，不将切题改善外推为恢复改善。
