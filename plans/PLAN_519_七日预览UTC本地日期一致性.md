# 计划519：七日预览UTC本地日期一致性

- 日期：2026-11-02
- 状态：已完成
- 上游：[PLAN_453](PLAN_453_学习与练习深入优化执行计划.md)

## 问题与范围
PLAN_518全量发现原七日预览测试失败且单独可复现。countDuePerDay直接取nextReview.year/month/day，持久提交的UTC值与本地now混用，凌晨可把第六日误归第五日。固定时间验证后统一转换本地自然日再执行UTC日期差，保留DST安全算术、到期瞬间比较和SM-2。

## 验证与边界
先新增固定时间回归复现，再修复；验证纯调度、目标设置真实SQLite页面和全量。仅展示分桶，不改持久记录、SM-2或答案事务；i18n新增/退休0，备份性能仍由PLAN_518独立推进。

## 当前验证
- 固定本地2026-11-02 00:30，UTC保存的第六日复习在修复前实际落第五桶，新增调度回归明确失败。页面另使用DefaultLearningProgressService自己的分桶；已同步nextReview.toLocal并补独立回归，非备份数据丢失。
- 三文件联合测试30项通过（build/learning-519-target-final.log），包含原始失败的真实SQLite页面提交/重试/重放流程。旧全量会话53829以该唯一失败结束，不能记成功。
- 调度与报告目标分析无问题；保留独立PLAN_518性能报告，不将时区问题归因于备份。

- 最终 `flutter test --no-pub --reporter expanded`：1515通过、2 opt-in跳过，4分53秒，退出0；build/learning-518-519-final-tests.log。
- 10文件dart analyze无问题、format 0 changed。Windows Release141.8秒、正式入口ARM64目标Android Debug40.4秒通过，日志build/learning-518-519-windows-release.log与learning-518-519-android-debug.log。构建命令及性能证据另见PLAN_518。
- APK版本1.0.2+3、SDK24/36、ARM64 ELF与无测试入口核对通过；Debug仍含3ABI。新增/退休key均0，未触达catalog/AppI18n，不处理历史i18n债务。不新增真机或真实服务验收结论，产品范围与版本保持。
