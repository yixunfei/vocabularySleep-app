# 计划597：集合设置后台序列化与字节写入

- 日期：2026-11-06
- 状态：已完成（本切片；PLAN_453及剩余性能门禁继续）
- 负责人：Codex

## 目标与步骤
1. 验证596的设置write跨度是否包含显著的主线程UTF-8绑定成本：在隔离SQLite中比较String绑定与预编码字节CAST AS TEXT，确认原始JSON字节和SQLite TEXT类型一致。
2. 若可行，将大集合的整理排序、JSON/UTF-8编码放到现有只读worker，返回不可变准备结果；小集合保留原有有界路径。
3. 595主线程完整有效性检查之后同步写入准备字节，保留设置修复、任务屏障和写入顺序，不新增后台写者、不跳过必要修复、不改存储类型/schema。
4. 覆盖Unicode/转义/空白去重、TEXT及原JSON一致、worker只读/过期拒绝与现有竞争测试；真实50k原生复测、全量与Release，先更新changelog后回写453。

## 风险与边界
- CAST绑定不是把settings改为BLOB，必须用typeof及读取原文校验；仅可信序列化结果可进入新写入口。
- worker结果中的Set和字节必须不可变、成对生成，不能异步写入陈旧设置。主线程SQLite实际写入仍可能阻塞，测量后如实保留。
- 不降低SQLite持久化/完整性设置，不删除数据、不重排任务事务、不改身份key或UI文案；i18n新增/退休0。整体453与外部门禁继续。

## 实现与语义验证
- 新增final PreparedStringSet，仅能由共享规范化序列化生成，不接受任意字节；UTF-8及其buffer视图不可写。worker结果成员/准备数据成对生成，原只读事务及finally关闭保持。
- 595检查之后才同步写入原连接；native CAST字节为TEXT，custom/Web保持String值，不新增写者或事务屏障。小集合原路径复用同一规范化规则，避免双份逻辑。
- 冻结Unicode/转义/NUL/空白去重顺序、不可变视图、SQLite typeof(TEXT)、原JSON字节一致、失败传播、custom存储3项通过；9项受控竞争覆盖准备成功后新设置不得被旧字节覆盖。14项联合与后续12项专项通过，原23项集合/设置联合通过。
- 13文件分析无问题，格式/diff通过；Python启动分析器增加UTF-8写入模式，不伪造已移出主线程的编码耗时，6项校验通过。

## 测量与保留的反证
- 宿主隔离WAL/NORMAL探针逐次校验TEXT/原JSON/字节一致，初次8样本中位String40.194ms、bytes31.347ms；宿主与应用磁盘/运行模式不同，不作为原生结论。
- 第一轮原生写入95.797ms、最大间隔101.483ms，未达到预期，完整记录见initial_result/startup。进一步检查只读视图：宿主String44.318/bytes33.632/readonly33.887/copy33.737ms；原生AOT独立探针String34.680/bytes25.066/readonly24.425/copy27.111ms，没有支持“只读视图明显更慢”的证据，不据此改变不可变契约。
- 三个全新隔离根的实际启动保存写入依次95.797/25.556/26.666ms，最大间隔101.483/41.322/34.154ms；首轮波动未归因，不能只报后两轮或宣称p95/完全无阻塞。596参考保存99.542ms中排序21.403/编码21.836已移至worker；最后worker准备67.432ms，主线程复制5.700ms。
- 三轮原生分别79.5/76.7/47.2秒构建，流程1:07/1:08/1:10，各两项通过；50000源词/收藏副本/字段/完整Review内容SHA/SQL/源SHA全部独立通过。三轮settings均为TEXT、5,158,699字节，与596逐字节相同（SHA 457a06cc…3a0c8），见[comparison](../docs/learning/performance_597/comparison.json)。
- 最后整体启动5.482秒，启动最大build32.160ms/raster81.011ms；七页面阶段579帧零慢build、一个慢raster，Review就绪3.191秒。该切片改善后台准备和多数写入样本，不解决完整恢复/所有冷启动/真机门禁。
- 下一步：SQLite实际同步写入仍可超过16.667ms且首轮有95.8ms，需继续评估保持595线性发布约束的写入方案或可证明安全的冗余写入消除；不能重复已完成的排序/UTF-8准备。其他453门禁继续。

## 最终验收
- `flutter test --no-pub --concurrency=4`：1754通过、19条件跳过，4:51，exit0。`flutter build windows --release --no-pub --target lib/main.dart`：74.8秒，exit0；app.so SHA与所有本轮日志SHA见[regression.json](../docs/learning/performance_597/regression.json)。
- 已审阅本轮差异，保留全部无关未提交文件；格式、diff及证据JSON检查通过。先更新CHANGELOG再回写453；PROJECT_DOMAIN范围/schema/版本不变。新增key0、退休key0，无UI文案或AppI18n调用变化，本轮不重跑i18n审计或清历史债务。
