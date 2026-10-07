# 学习/练习搜索索引迁移成本评估（FTS5 / 前缀索引 / 包含搜索）

## 文档信息

- **日期**：2026-10-07
- **配套计划**：[`PLAN_465`](../../plans/PLAN_465_搜索索引FTS5前缀索引迁移成本评估切片.md)
- **上游计划**：[`PLAN_453`](../../plans/PLAN_453_学习与练习深入优化执行计划.md) 阶段 2
- **性质**：**只评估，未实施**。未创建虚拟表、未改 schema、未改查询、未做真机测量。

## 一、现状事实（代码证据）

### 搜索查询形态

`lib/src/services/wordbook_search_query.dart` 的 `buildWordbookSearchSqlPlan` 为 4 种模式生成 where 子句，全部经 `_buildContainsLikePattern` 产出 `LIKE '%q%'` **前导通配符**：

- `all`：`search_word LIKE ? OR search_meaning LIKE ? OR search_details LIKE ?`
- `word`：`search_word LIKE ?`
- `meaning`：`search_meaning LIKE ? OR search_details LIKE ?`
- `fuzzy`：`search_word_compact LIKE ? OR search_details_compact LIKE ?`（fuzzy 模式 `_buildFuzzySqlLikePattern` 在字符间插入 `%`，仍是前导 `%`）

### 索引有效性

`lib/src/services/database_service_schema.dart` 现有 6 个搜索列 B-tree 索引（204-216 行）：`idx_words_search_word` / `search_meaning` / `search_details` / `search_word_compact` / `search_details_compact`（均含 `wordbook_id` 前缀）。

**关键结论**：B-tree 索引对 `LIKE '%q%'`（前导 `%`）**完全无效**——SQLite 无法对前导通配符做索引范围扫描，包含搜索必然全表扫描。现有索引只对 `LIKE 'q%'`（前缀匹配）有效，而当前代码不产生前缀模式。

### 数据冗余

`words` 表已冗余存储 `search_word`/`search_meaning`/`search_details` 及 compact 变体（由 `search_text_normalizer` 归一化生成），FTS5 可直接以这些列建**外部内容表**（contentless/external content），避免二次存储正文。

### schema 迁移策略

`_currentSchemaVersion = 10`，`_applySchemaMigrations`（`database_service_schema.dart` 259-276）采用 **new-only baseline**：只做版本校验 + `_assertCurrentSchemaShape`（列存在性断言），不做增量 `ALTER`。新增 FTS5 结构需：
1. 提升 `_currentSchemaVersion`；
2. 新建虚拟表；
3. 一次性回填（`INSERT INTO fts SELECT ...`）；
4. 对存量用户库需在新版本首次打开时回填（当前 baseline 策略会拒绝旧版本库，回填逻辑需与 baseline 策略协调）。

### FTS5 可用性（已实测）

2026-10-07 用临时探针实测：`sqlite3: ^2.9.4` 捆绑 SQLite **3.43.2**，`CREATE VIRTUAL TABLE ... USING fts5(...)` **创建成功**。FTS5 在 Android/Windows 运行时均可用（`sqlite3_flutter_libs` 捆绑编译）。

## 二、三条路径对比

| 维度 | 保持 `LIKE '%q%'` | 前缀索引（`LIKE 'q%'`） | FTS5 |
|---|---|---|---|
| 覆盖包含搜索 | ✅（全表扫描） | ❌ 只覆盖前缀 | ✅（倒排索引） |
| 覆盖模糊搜索 | ✅（fuzzy 字符间插 `%`） | ❌ | 部分（需 trigram tokenizer 或保留 LIKE 兜底） |
| 索引有效性 | 无（全表） | B-tree 范围扫描 | 倒排，近 O(log n) |
| 15k 词预期 | 可接受（测试已过） | 仅前缀场景加速 | 显著加速 |
| 50k+ 词预期 | 全表扫描成本线性增长 | 同上 | 优势扩大 |
| 存储开销 | 0（现有冗余列） | 0（现有索引） | 外部内容表近 0；内容表则需正文副本 |
| 迁移成本 | 0 | 低（仅查询改写或索引提示） | 中（建表 + 回填 + 同步 + 降级） |
| 行为一致性风险 | 0（现状） | 中（前缀 ≠ 包含，结果集变化） | 中高（分词边界、排序、CJK） |

## 三、FTS5 迁移成本明细

### 必做项

1. **表结构**：推荐外部内容表 `CREATE VIRTUAL TABLE words_fts USING fts5(search_word, search_meaning, search_details, content='words', content_rowid='id')`，避免正文二次存储。
2. **回填**：迁移时 `INSERT INTO words_fts(words_fts) VALUES('rebuild')` 或逐行 `INSERT ... SELECT`。
3. **同步**：`words` 的 INSERT/UPDATE/DELETE 需同步 FTS——外部内容表**不自动同步**，需 3 个触发器（`words_ai`/`words_ad`/`words_au`）或在每个写路径手动维护（当前写路径集中在 `database_service_wordbook_import.dart` 与 `database_service_core.dart` 的 upsert/addWord/updateWord/deleteWord/clearWordbook/mergeWordbooks）。
4. **查询改写**：`buildWordbookSearchSqlPlan` 需为 FTS 模式产出 `words_fts MATCH ?` + `words.rowid = words_fts.rowid` 关联；`MATCH` 语法（短语、前缀 `q*`、AND/OR）与现有 `LIKE` 语义不同，需映射。
5. **降级路径**：FTS5 查询异常或虚拟表缺失时必须回退到现有 `LIKE` 查询（try/catch + 标记位），保证旧库/异常库可用。

### 风险点

- **CJK 分词**：FTS5 默认 `unicode61` tokenizer 对中文按空格/标点分词，**无中文分词**。中文释义搜索（`search_meaning`）在 FTS5 下的召回与现有 `LIKE '%中%'` **不一致**——这是最大的行为一致性风险。可选 `trigram` tokenizer（3.34+）支持子串匹配，但索引体积增大且需逐案例验证。
- **fuzzy 模式**：现有 fuzzy 在字符间插 `%`（如 `abc` → `%a%b%c%`），FTS5 无直接等价，需保留 LIKE 兜底或用 trigram 近似。
- **排序**：现有结果按 `_wordOrderClause`（`sort_index, id`）排序，FTS `MATCH` 默认按 rank，需显式 `ORDER BY` 保持现有排序。
- **baseline 迁移策略**：new-only baseline 拒绝旧版本库，FTS 回填需在该策略下设计「新版本首次打开时一次性回填且不阻塞启动」的方案。

## 四、前缀索引成本与局限

- **成本极低**：现有 `idx_words_search_*` 索引已存在，只需把 `word` 模式（精确词面搜索）的 `LIKE '%q%'` 改为 `LIKE 'q%'`（或先 `= ?` 精确、再 `LIKE 'q%'` 前缀），即可让 B-tree 索引生效。
- **局限**：只能加速**前缀匹配**，不能覆盖包含搜索（`%q%`）与模糊搜索。对 `meaning`/`all`/`fuzzy` 模式无帮助。
- **行为变化**：前缀匹配的结果集是包含搜索的子集，**会改变搜索结果**——这直接违反 PLAN_453「查询优化改变搜索结果」的中风险约束，需固定排序 + 旧新结果对比测试，且不能静默替换。

## 五、决策建议（后续切片方向，本评估不实施）

1. **短期（低风险、先做）**：保持现有 `LIKE '%q%'` 包含搜索。15k 词库下现有测试已过，无真机证据表明包含搜索是当前瓶颈。**不建议在没有 50k/真机 p95 数据前迁移**——PLAN_453 明确「不在没有设备数据和失败复现前宣称完成性能治理」。
2. **中期（若真机 p95 超标）**：优先评估 **FTS5 + trigram tokenizer**（覆盖包含/子串，对 CJK 友好度高于 unicode61），以独立切片实施，必须含：回填方案、触发器同步、LIKE 降级路径、旧新结果对比测试、固定排序。fuzzy 模式保留 LIKE 兜底。
3. **前缀索引**：仅作为 `word` 精确/前缀场景的**可选增量优化**，且必须显式保留包含搜索语义（例如精确词面先 `= ?` 再前缀 `LIKE 'q%'`），不静默替换包含搜索。
4. **前置条件（无论选哪条）**：先补 50k 词库画像与真机搜索 p95 基线（阶段 0 待办），让迁移决策有数据支撑。

## 六、本评估未做的事

- 未创建任何虚拟表、未改 schema 版本、未加触发器、未改 `buildWordbookSearchSqlPlan`。
- 未做真机/50k 性能测量；所有「预期」均为基于索引原理的定性分析，非实测。
- 未决定最终方案；仅给出后续切片的方向、成本与前置条件。
