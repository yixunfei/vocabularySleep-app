# 计划 456：远程词库下载与低模型清理交接

## 基本信息

- **创建日期**：2026-09-27
- **状态**：已完成（下载与交接；语义清理交由后续会话）
- **负责人**：Codex
- **上游计划**：[`PLAN_453`](./PLAN_453_学习与练习深入优化执行计划.md)
- **目标目录**：`L:\wordbook2.0`

## 目标

下载远程 S3 兼容存储 `wordbooks/` 前缀下的全部词库，保留对象相对路径，并提供可直接交给能力较低模型的高质量逐条清理交接规范。原始下载副本必须保留，清理输出必须与原始文件分离。

## 范围与边界

- 远程范围：全部 `wordbooks/` 对象，分页列举。
- 本地映射：`wordbooks/foo/bar.json` -> `L:\wordbook2.0\foo\bar.json`。
- 默认已有同尺寸文件跳过；已有不同尺寸文件记录冲突，不覆盖。下载器没有覆盖开关，冲突必须由人工核对后另行处理。
- 下载器不写入 Git；下载清单、失败清单和词库内容属于本地数据产物。
- 清理脚本只能统计、定位、候选标记和校验；语义修正必须逐条人工阅读并记录理由。
- 本轮不修改 Dart 运行时、数据库 schema、学习记录和 i18n catalog。

## 实施步骤

1. 新增 `scripts/download_remote_wordbooks.py`，使用标准库实现 S3 SigV4、分页列举、路径安全检查、重试、长度校验、唯一 `.part` 下载和无覆盖发布。
2. 先以 list-only 方式输出远程对象数量、总字节数并写入 manifest，再执行完整下载。
3. 新增 [`WORD_BOOK_CLEANUP_HANDOFF_PROMPT`](../docs/learning/WORD_BOOK_CLEANUP_HANDOFF_PROMPT.md)，规定一次性启动“一本词库一个主会话”，由执行模型在会话内部自动拆分并连续处理子任务；默认内部子任务 20 条（长内容 5～10 条，上限 40 条），每个子任务两轮全量逐条复核、断点恢复和报告。
4. 同步开发指南和 changelog，记录下载边界、工具链阻塞、fallback 和未处理风险。

## 验证与记录

- Python AST 语法检查通过；后续执行使用 `-B` 避免生成仓库内缓存。
- `python -X utf8 -B -m unittest discover -s scripts/tests -p test_remote_wordbooks.py -v`：16 项通过。
- `python scripts/download_remote_wordbooks.py --help`
- `python scripts/verify_remote_wordbooks.py`：32 个词库、387,000 条词条、611,804,329 字节，失败 0；另有 1 个 S3 目录标记 `wordbooks/`。
- `git diff --check`
- 远程 list-only 输出：33 个对象、611,804,329 字节；manifest 为 `L:\wordbook2.0\_remote_wordbooks_manifest.json`。
- 完整下载输出：32 个词库下载成功，0 冲突，0 实际失败；目录占位对象被单独计入 `directories`。

## 风险

- Flutter 3.44.1 / Dart 3.12.1 的现有 Dart list 入口在 FFI transformer 阶段崩溃，尚未发起远程请求；因此本轮使用独立 Python fallback。
- 远程访问仍依赖 `S3_ACCESS_KEY_ID`、`S3_SECRET_ACCESS_KEY`；凭据只从环境变量读取并不输出。
- 大词库下载可能耗时或因网络失败；脚本可重跑并保留失败清单。
- 低能力模型可能把候选问题误判为确定错误；提示词要求不确定时保留原值并标记人工复核。

## 执行记录

### 2026-09-27

- 已确认用户选择：下载 `wordbooks/` 全部对象，保留相对路径写入 `L:\wordbook2.0`。
- 已新增 Python 标准库下载器、只读结构校验器和低模型清理交接提示词。
- 远程 list-only：33 个对象、611,804,329 字节；其中 1 个是 `wordbooks/` 目录标记。
- 完整下载：32 个词库、611,804,329 字节已落盘；已有不同大小文件 0 个，实际下载失败 0 个。
- 下载校验：32 个文件严格 JSON 解析通过，387,000 条词条，失败 0；本校验不宣称内容语义正确。
- 交接提示词已明确多语言方向、一次性主会话、会话内自动子任务队列、默认 20 条内部子任务（长内容 5～10 条，上限 40 条）、两轮全量逐条内容复核、断点恢复和 `needs_manual_review` 停止条件。子任务粒度不是会话限制，不要求用户反复开启会话；抽样不能代替任一轮，未决项必须报告为 reviewed_with_pending。
- 提示词副本已同步到 `L:\wordbook2.0\_handoff\WORD_BOOK_CLEANUP_HANDOFF_PROMPT.md`，供其他会话直接复制。
- `_handoff/tasks/INDEX.md` 提供 32 份含实际路径、SHA-256、索引范围和完整规则的独立启动提示词。
- 修正版重跑：downloaded=0、skipped=32、conflicts=0、failed=0、directories=1；本地无 `.part` 残留。首次运行误报目录标记，修正版已纠正。
- 31 个 wordbook.v1 各 12,000 条；另一个远程 15k 为 metadata + entries 旧格式，33,783,160 bytes，与仓库内 32,480,966 bytes 的 15k 样本不同，不混用清理状态。
- 本地 SHA-256 是留存基线；远程 ETag 为不透明标记，不能当作 MD5。本轮做了长度/JSON/哈希留存，未做远程哈希对照或全量语义审核。
- 已检查 PROJECT_DOMAIN.md：本轮为离线数据交接，应用范围未改变。i18n 新增/退休 key 均为 0；未触达 UI，未运行 i18n 与 Flutter 回归。

### 2026-09-30（一次性主会话修订）

- 根据 12,000～15,000 条词库的规模，移除“每批需要重新开会话”的隐含执行方式；每份词库现在一次性启动一个主会话，由模型内部自动建立子任务队列并连续处理完整范围。
- 32 份启动提示词已重新生成，参数显式包含 `session_scope=whole_wordbook`、`execution_mode=single_session_with_internal_subtasks`、`subtask_size=20` 和 `max_subtask_size=40`。
- 子任务仍需两轮逐条复核和断点保存；上下文不足时只允许通过 `progress.json` 与 `CONTINUE_PROMPT.md` 恢复，不得把未处理范围声明为完成。
