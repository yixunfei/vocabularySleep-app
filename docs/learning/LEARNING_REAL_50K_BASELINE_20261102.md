# 真实50k词库与异步导入基线（2026-11-02）

执行：[PLAN_524](../../plans/PLAN_524_S3真实50k词库获取与验证.md)。用户要求优先取得真实50k词库并继续后续工作。本次解决素材缺失及阶段0文件/导入/数据库/运行时字段画像，不代表50k页面或Android真机性能验收。

## 来源与样本

- 当前S3已分页核查：wordbooks/为32个词库（31×12k、1×15k）及目录标记，总611804329 bytes；根目录无额外词库前缀，old_resources/仍为原词库副本，无现成50k。清单见[当前源](real_50k_524/s3-wordbooks.json)、[旧资源](real_50k_524/s3-old-resources.json)。只读远端，未写S3或修改用户旧文件。
- 转用公开[skywind3000/ECDICT](https://github.com/skywind3000/ECDICT)，固定ecdict.csv提交9c46923fb81a2eb6c264a3a1689562ea7bc56b6a。[来源](real_50k_524/source.json)、[上游Git对象与本地核对](real_50k_524/upstream-blob.json)、[原许可证](real_50k_524/LICENSE)均保留。仅下载数据，不执行上游脚本、不随应用打包。
- 原CSV为66,009,548 bytes、770,611条；SHA256=d1ecbdf9ee2b920afb6f430ca6b6bb9f559588cf0dff86e04bd255f9390843cc。Git blob SHA1与GitHub固定版本API一致，不把ETag当内容哈希。
- 选取有中文释义字段的ASCII英文词（允许连字符/撇号），按casefold去重；正BNC/FRQ最小名次优先、再按归一化词SHA256稳定排序，最终字母排序。满足条件的真实唯一词399,980个，选50,000个；没有复制、生成或拼接多语言词条。
- 每条保存原source_entry全部CSV字段与csvRecord位置，仅将释义/英文解释中的转义换行转换供展示，音标来自原phonetic。未捏造释义、例句或发音地址，来源字段空值保持。50,000条与原CSV逐条对照完全一致，见[映射校验](real_50k_524/source-parity.json)。此证据证明来源与结构，不是50k逐条语言质量审核或分级教材认证。
- 可导入文件：`K:/wordbook_samples/learning_524/en_zh_ecdict_real_50000.json`，35,993,952 bytes，SHA256=33232279d8ba053f8e4668da909702cedccf6038441e96f8db737474b77cdc5d。原CSV、LICENSE及来源信息同目录，样本不写Git、不覆盖内置15k。

## 字段画像

完整[样本报告](real_50k_524/sample.json)：word/translation均50,000；phonetic 41,895；definition 41,812；exchange 27,646；tag 13,981；audio 0。数值字段统计是非空字符串，不将值0误作有效频率名次。应用导入后的非空列统计见[运行时结果](real_50k_524/import-profile.json)：word、meaning、primary_gloss、检索列、extension_json、entry_json均50,000；entry_uid 6,805；schema_version与source_payload_json为0。该样本走既有legacy导入映射，尚未迁移canonical v2；原source_entry保留在样本，未宣称每一原字段都有专属SQL列。

## 实际导入

Windows/Flutter test JIT调用生产`importWordbookFileAsync`，新建带标记隔离库；不是内存假库、同步直写或合成WordEntry列表。完整测试退出0、53秒；导入调用耗时49,262,302µs，102次进度回调，最终50,000。SQL确认目标词书总数/大小写归一唯一词数均50,000且无空词，integrity_check=ok，默认getWordsLite仍为100条。

关闭后数据库354,263,040 bytes；RSS前206,532,608、后515,895,296 bytes，属于两点观察而非峰值/泄漏结论。单次导入不计算p95、不承诺真机速度；系统文件缓存并非冷缓存。真实50k与内置15k来自不同来源和字段结构，不能把两者差异直接当同条件规模扩展或优化收益。

本地隔离库位于运行命令生成的runtime子目录，确切路径记录在`build/learning-524-import-verified-root.txt`，原始日志`build/learning-524-import-verified.log`。所有旧失败库保留。

## 验证与复现

- Python新增5项真实数据筛选/去重、来源保真、确定性、不足拒绝、无覆盖及坏CSV测试；全量68项通过。
- 先生成样本：`python -B scripts/build_real_50k_wordbook.py --source K:/wordbook_samples/learning_524/ecdict.csv --provenance K:/wordbook_samples/learning_524/source.json --license K:/wordbook_samples/learning_524/LICENSE --output <不存在的新输出路径>`。脚本固定选50k，输出存在即拒绝。
- 导入设置`RUN_REAL_50K_IMPORT=1`、`REAL_50K_SOURCE`、`REAL_50K_REPORT`指向保存的sample.json，`REAL_50K_RUN_ROOT`指向新建含`.real-50k-profile`标记且没有vocabulary.db的独立目录，再运行`flutter test --no-pub test/profile_real_50k_import_test.dart --reporter expanded`。
- 本轮不改生产逻辑、版本、词库默认入口、凭据或catalog；i18n新增/退休0，不重跑与测试设施无关的全量Flutter/发行构建。

## 诊断边界

S3首次Python TLS校验失败；以Windows信任库导出的公共根/中间证书补充该进程信任后验证成功，未禁用TLS验证、未改系统证书或日志输出新凭据。CLI拒绝空prefix后使用同客户端的只读delimiter根目录请求查前缀，未绕过下载路径保护。

首次导入后测试对`getWordbooks().single`的错误假设碰到系统默认词书，改为精确源路径并限定wordbook_id。第二次已通过，但字段画像把合法英文词null当作JSON空值；最终仅JSON列排除JSON空容器/字面null，文本列只排空字符串，完整新库复验通过。失败与中间数据未被当作最终证据。
