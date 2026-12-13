# 独立词本工具（0.2.0 / pipeline.v2.0）

只运行离线转换。依赖、入口与Flutter分离；所有out必须不存在，产物禁止直接覆盖assets或用户数据库。发布标记始终false。

50k 样本默认从 `build/en_zh_ecdict_real_50000.json` 读取，可通过环境变量 `WORDBOOK_50K_SOURCE` 指定文件。历史验收回放需要本地 `docs/wordbooks/` 存档，缺少该目录时会单独跳过这些用例。

```powershell
python -m venv build/wordbook_pipeline_venv
build/wordbook_pipeline_venv/Scripts/python -m pip install -r tools/wordbook_pipeline/requirements.lock
$pipelinePython = 'build/wordbook_pipeline_venv/Scripts/python'
& $pipelinePython tools/wordbook_pipeline/cli.py inspect --source <file> --out <new-inspection>
& $pipelinePython tools/wordbook_pipeline/cli.py convert --source <file> --source-id <stable-source> --language en --gloss-language zh --out <new-staging>
& $pipelinePython tools/wordbook_pipeline/cli.py validate --input <staging>
& $pipelinePython tools/wordbook_pipeline/cli.py diff --before <old-staging> --after <new-staging> --out <new-diff>
& $pipelinePython tools/wordbook_pipeline/cli.py build --input <staging> --out <new-package>
& $pipelinePython tools/wordbook_pipeline/cli.py verify --input <package>
& $pipelinePython -m unittest discover -s tools/wordbook_pipeline/tests -v
& $pipelinePython tools/wordbook_pipeline/acceptance.py <new-real-sample-output>
```

转换支持动态JSON/wordbook.v1、CSV/TSV、XLSX、XLS与固定来源TXT。无表头必须明确`--columns word,meaning`；Java XLS样本采用该配置。TXT按POS边界解析，未识别行隔离；不拆坏短语。CLI错误/隔离返回2，严格build拒绝不完整转换。`--registry`承接之前身份注册表，source-id不可随版本变化；无ID同形歧义全部隔离。

输出包含manifest、entries/items JSONL、逐条report、identity_registry及诊断staging.sqlite。只有package目录是内容分发原型；staging的原文是审计材料，不是运行时副本。SQLite原型单份detail+必要查询列、外键、词面/词书顺序索引，不含用户表，不能与完整应用数据库直接算体积优化率。压缩分片2MiB，整行不截断，gzip level9/mtime0；相同Python/SQLite/zlib环境重复构建确定，不承诺跨库版本SQLite字节一致。

需要保存紧凑逻辑内容时，将已验证的 staging 目录编码为 `canonical-lexicon-jsonl-v1`。目录包含 `content.logical.jsonl`、原逐行处置报告和身份表。展开会重新校验全部摘要与逐行处置，再写出可交给现有构建命令的目录。

```powershell
& $pipelinePython tools/wordbook_pipeline/cli.py compact --input <staging> --out <new-logical-directory>
& $pipelinePython tools/wordbook_pipeline/cli.py expand --input <logical-directory> --out <new-staging>
& $pipelinePython tools/wordbook_pipeline/cli.py validate --input <new-staging>
```

逻辑字节以完整的 `content.logical.jsonl` 计量，含书与来源元数据、符号表、词条和编排。报告与身份表随目录校验，单独计量。编码和展开均要求新的输出目录。包含隔离项的输入保持原处置状态，后续 `validate` 和 `build` 继续执行完整转换检查。

`build --compact-sqlite --packed-sqlite` 选择 32 KiB SQLite 页和无损行编码。后者仅压缩能缩小的详情和出处字段，并在清单标注 `sqlite_row_codec`。词条和编排 JSONL 分片保持字节一致。构建与验收使用对应的新读取器。

XLS 转换读取 BIFF 公式位置，含原生公式的行按 `formula_not_evaluated` 隔离。处置报告保留行位置、解码后的缓存单元格和从 1 开始的公式列。自动识别表头遇到公式时停止转换。未裁决的 XLSX 公式继续隔离，XLSX 隐藏或合并表拒绝。

diff 和身份集合的内存占用随词条数增长。包保留未知扩展，压缩目标仍待核。模板文本只警告，完整 JSON 数组结构预检需要额外扫描。PDF 候选提取和比对见下方复核命令。原始词书缺件或缺少远端内容 SHA 时记录为未知。

来源许可、逐条语义、全32本/967源与PDF独有性、Flutter新模型、设备性能、真实迁移/回滚与发布均不由转换成功证明。

## 0.1.1 校验补强
包和staging共享严格envelope检查；拒绝发布标记篡改、未知字段、错误计数/编排类型、来源引用偏离、注册表碰撞。报告接受项逐条对应输出和源位置，合并项必须有真实目标。既有13项加7项反例共20项测试通过；10组旧staging（含两组隔离产物，仅非严格审计）及8包重新校验通过。记录见PLAN_631；不代表内部所有扩展结构已有强schema或内容语义已核准。

## 0.2.0 编排守恒与全量治理
重复内容合并词条但保留每次book_item；表头输出excluded/source_header。真实新概念样本870词条/908编排/1表头，build/verify通过。重复调序及伪造表头反例通过；相同内容的不可辨别课次在增删时仍需要显式来源项身份，不用出现次数冒充已解决该歧义。

`govern_upstream.py --acquisition <completed-acquisition.json> --out <new-directory>`对固定967候选逐文件处置，复验SHA与blob后转换，缺下载/隔离/失败与结构完整分开。Java已检查样本使用显式无表头映射，其他XLS不猜测。
`fetch_locked.py --out <new-directory> --retry <completed-acquisition.json>`只重试失败文件，成功项引用原隔离文件且转换前重新核验；不覆盖首轮证据。转换完成不代表语言语义或再分发许可通过。

## 按逐源配置复转

`reconvert_profiled.py --previous <governance.json> --acquisition <completed-acquisition.json> --out <new-directory>`默认复用 `source_profiles.json` 的表格列映射。追加 `--profiles tools/wordbook_pipeline/text_source_profiles.json` 选择已复核的 11 份 TXT。程序检查固定路径、Git blob 与源 SHA-256，其他来源继承前一份完整账册。有隔离内容时退出 2。

表格追加审查会沿用前一账册验证过的列映射与审查配置，并按行合并新旧表格决定。`placeholder_context_profiles.json` 记录考研词表逐格核定的「无」和「找不到解释」释义。每项更正同时匹配原书摘要、原行摘要和文本释义单元格。

每份 TXT 的配置声明严格解码、补充词性边界的物理行、已核对的空行和仍隔离的行。空行以 `excluded/source_blank_line` 附原文入账，词性补充仅应用到指定行。普通 TXT 转换继续使用 UTF-8 和原词性边界。

选择 `--profiles tools/wordbook_pipeline/spreadsheet_source_profiles.json` 复转已复核的表格单元格。配置限定文件 SHA-256、表名、行、列、单元格原始类型和原始行摘要。已复核的公式按标注保留为文本，语义待确认的公式继续隔离。报告同时保存裁决与原始行，源工作簿不写回。

选择 `--profiles tools/wordbook_pipeline/pronunciation_source_profiles.json` 复转已核对的缺音标重复组。命令继承前一次转换的列映射和表格裁决。整组经来源摘要校验后，共用词条并逐次保留编排。报告保留原行和提供音标的位置。

选择 `--profiles tools/wordbook_pipeline/gloss_source_profiles.json` 复转已核对的同形异释义组。裁决固定整组原行及来源摘要，分别保留的用途使用编辑标识生成词条身份，截断释义使用同源完整行，仍存疑的条目继续隔离。

## PDF 候选和结构化来源比对

`extract_pdf.py --acquisition <acquisition.json> --out <new-directory>` 读取固定词汇表。PDF 布局配置绑定来源摘要，跨行连接额外核对原行。每页保留原文与原行坐标，并记录候选、连接的续行及未解析行。

`compare_pdf_sources.py --extraction <extraction.json> --governance <governance.json> --out <new-directory>` 比对候选与固定 967 来源的接纳条目。输出逐条来源证据及完整来源、隔离来源的匹配情况。未匹配项交由版面和语义复核，所有产物的发布标记仍为 false。

`extract_pdf_notes.py --acquisition <acquisition.json> --governance <governance.json> --out <new-directory>` 用 pypdf 和 pdfplumber 审计锁定的第三册混合讲义。输出词汇章界、章节原行、正式词头候选及对应表格编排位置。候选与 967 来源全量比对，并独立保留同册结果。

## 发布审查

`review_release.py --notices <locked-readmes> --governance <governance.json> --android <retained.apk> --windows <retained-directory> --out <new-directory>` 生成逐来源审查账册和现存产物预检结果。保留发布暂停的退出码 2。
