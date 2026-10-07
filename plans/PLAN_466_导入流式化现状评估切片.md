# 计划 466：导入流式化现状评估切片

## 基本信息

- **创建日期**：2026-10-07
- **状态**：已完成
- **负责人**：Little Code Sauce
- **上游计划**：[`PLAN_453`](./PLAN_453_学习与练习深入优化执行计划.md)
- **阶段**：阶段 2 - 查询、导入和内存性能（评估项：导入分块/有界队列/批量事务）

## 目标

评估当前导入路径是否满足「分块/有界队列/批量事务，避免同时保留完整字节、完整字符串和完整对象树」，产出结论性评估。**只评估，不改代码**（除非发现确凿的低风险优化点）。

## 现状事实（代码证据）

### 后台 worker 路径（生产主路径，`replaceExisting=true`）

`importWordbookJsonByteStreamAsync`（`database_service_wordbook_import.dart` 144+）：
1. 主 isolate：`BytesBuilder(copy: false)` 累积字节 → `takeBytes()` 得完整字节。
2. 字节经 `TransferableTypedData.fromList` **零拷贝转移**给 worker isolate（`_tryRunWordbookJsonImportWorker`），主 isolate 不再持有该字节的可用副本。
3. worker isolate 内（`_runWordbookJsonImportWorker`）：`_resolveWordbookJsonImportContent` 把字节 `utf8.decode` 成 string（gzip 时先 `gzip.decode`），`prepareJsonImport` → `jsonDecode` → `prepared.payloads` 对象树。
4. worker 内 `_runInTransaction` **批量事务** + 预编译 `statements` 批量插入，按百分比节流 `progressPort.send`。

**主 isolate 不保留完整 string/对象树**——worker 成功时这些都在 worker isolate 内。worker 失败才 fallback 到主 isolate 转 string 解析（兼容性路径，FFI/isolate 不可用时）。

### 当前 isolate 兼容路径（`importWordbookAsync`/`_importWordbookJsonTextOnCurrentIsolate`）

- `processPreparedJsonImportAsync` 逐 payload 回调 + `yieldEvery`（默认 180）`Future.delayed(Duration.zero)` **有界让出**，避免长时间阻塞主 isolate。
- `_runInTransactionAsync` 批量事务；`processJsonText` 对 JSONL/concatenated-object 逐行解析（无完整对象树），对单文档 JSON 数组/对象 `jsonDecode` 整体解析。

### 峰值内存症结（根本限制）

Dart `jsonDecode` 必须先把整个 JSON 文本解析成完整 `List`/`Map` 才能遍历——单文档大 JSON 数组/对象**无法在不引入增量 JSON 解析器的情况下流式化**。字节（gzip 时含压缩+解压两份）+ string + 对象树三者并存放于 worker isolate 内，不阻塞主 isolate/UI，但 worker isolate 内存峰值仍随词库体积线性增长。

## 评估结论

1. **已达标项**：分块（gzip/字节流分块读取）、有界队列（`yieldEvery` 让出 + 进度节流）、批量事务（`_runInTransaction(Async)` + 预编译 statements）——PLAN_453 的三点字面要求当前架构均已满足。
2. **字节+字符串并存**：主 isolate 路径经 `TransferableTypedData` 零拷贝转移，主 isolate 不并存；worker isolate 内并存但独立于 UI。
3. **完整对象树**：JSON 单文档格式的根本限制，worker isolate 内无法避免；JSONL 格式已逐行流式。
4. **进一步流式化的成本**：引入增量 JSON 解析器（如 json_stream 类）需新依赖 + 重写 `_recordToPayload` 解析层 + 全量导入回归——大改，风险远超收益，且仅降低 worker isolate 峰值内存（不影响 UI 响应）。

## 决策建议

- **当前不实施进一步流式化**：架构已满足 PLAN_453 字面要求；worker isolate 隔离了峰值内存对 UI 的影响。
- **未来可选项（需独立评估 + 真机内存数据）**：若真机导入大词库出现 OOM 或 worker isolate 内存告警，再评估增量 JSON 解析器或「分片 gzip + 分片事务」（把大 JSON 拆成多个小文档分批导入，需服务端/资源侧配合改格式）。
- **前置条件**：先补 50k 词库导入的真机峰值内存 profile（阶段 0 待办），让「是否需要进一步流式化」有数据支撑，而非凭格式原理推断。

## 不处理项

- 不引入增量 JSON 解析器、不改解析层、不加新依赖。
- 不改 worker/事务/yield 逻辑（已达标）。
- 不做真机内存测量（无设备/50k 基线）。

## 执行记录

### 2026-10-07

- 创建本计划并完成评估。
- 逐行审查后台 worker 路径（`database_service_wordbook_import.dart` / `_worker.dart`）与兼容路径（`wordbook_import_service.dart`）：确认主 isolate 经 `TransferableTypedData` 零拷贝转移字节、worker isolate 内批量事务 + 预编译 statements + 百分比节流，兼容路径 `yieldEvery` 有界让出。
- 确认峰值内存症结：Dart `jsonDecode` 对单文档大 JSON 数组/对象必须整体解析，是格式根本限制；worker isolate 内 bytes(压缩+解压)/string/对象树并存，但独立于 UI isolate。
- 佐证：导入路径已有充分回归（原子性 `background JSON import keeps replaceExisting atomic`、字节流 schema、worker 动态导入），含于 1009 项全绿套件。
- 结论：分块/有界队列/批量事务三点字面要求当前架构均已满足；进一步流式化（增量 JSON 解析器/分片导入）为大改且仅降 worker isolate 峰值内存，需真机 OOM/内存告警证据再评估。
- 未改任何代码、测试、i18n。
