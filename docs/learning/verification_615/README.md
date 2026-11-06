# PLAN_615 完整字段保留

## 根因和修复契约

当前words.extension_json排除了meaning/examples/etymology/roots/affixes/variations/memory/story等字段，它们以及样式/标签/媒体存于word_fields与附属表。WordEntry.fromMap的内联内容非空，不等于完整存储内容。合并与upsert原来直接fromMap，单条hydrate和getFullWordsByIds原来遇到内联字段非空即跳过字段表，造成合并/覆盖写入和展示/恢复内容不完整。

修复统一为getWords既有的子表优先：有存储字段则完整使用；空子表保留内联回退。批量完整读取仍最多100词；合并新增字段读取按100词分批，避免额外保留整书字段图。既有源行列表/整体事务仍在，不称合并已完全流式化。显式updateWord仍是替换语义，不改变为累加。

## 失败和内容证据

- 首次夹具误把importWordbook返回的数量当ID，已修正，不算产品失败；第二次contains(Map)断言采用对象相等，改为按key深比较，不算产品失败。
- 将两份生产文件临时替换为c1a7c11（614显式投影前）并在finally恢复，最终七测试中6失败/1空表回退通过：独立确认既有内容缺陷，不归因614。
- 最终新增测试覆盖源保留/删除两种合并、重叠合并、upsert保留既有字段/元数据、单条和批量hydrate、空子表回退、注入失败整体回滚。现有mixed batch测试改为存储字段优先，不再断言不完整内联内容覆盖子表。
- [真实50k核对](real50k.json)：50000词，241895个存储字段与解码字段逐条一致，内容SHA仍5e2103c8…，源SHA f37618fd…前后不变。ECDICT样本的内联内容恰好完整，因此不同于新增缺陷夹具；保留此前样本内容证据，不声称此前50k数据丢失。

## 影响与限制

修复增加必要的字段表读取。既有Trace标签`full_words.field_fallback`现在记录完整字段表读取，不再表示仅空内联时回退。旧宿主/Windows性能时间不能直接作为新代码结果，需重新采当前完整会话/恢复流程；不能为保留旧计时而继续跳过字段。既有已丢失内容不会凭空恢复，当前修复保护仍存在于表中的信息。

无文案/schema/版本修改，无线上调用或用户库修改；canonical迁移/旧owner兼容继续暂停。i18n新增/退休0，保留612审计与维护债务；真实设备门禁仍待。

## 最终验证

新增9测试、94联合、最终全量1785通过/22条件跳过（4:58），六文件分析无问题/格式通过；第一轮1784/22后按100词收口并补跨批次用例，最终全量重新执行。Windows Release94.9秒、Android Debug57秒通过，正式入口/版本/ABI/ELF及备份核对见[android.json](android.json)。Debug含三ABI，不宣称单ABI或真机通过。[regression.json](regression.json)与[原始日志SHA](artifacts.json)保留初稿失败、最终通过及边界。
