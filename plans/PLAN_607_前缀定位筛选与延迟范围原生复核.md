# 计划607：前缀定位筛选与延迟范围原生复核

- 日期：2026-11-06
- 状态：已完成
- 目标：补606仅已加载无搜索的原生范围缺口，验证延迟词库与四搜索模式定位、窗口和等待。

## 执行
1. 扩展既有显式前缀Profile目标，默认loaded行为保持；新增deferred/word/meaning/fuzzy/all配置，非法配置拒绝。搜索场景完成范围准备后才开始测跳转，不将搜索加载和跳转混计。
2. 每场景新独立标记数据库，同一真实50k素材；近/远两目标各20轮实际对话框/回顶操作，要求当前ID及可命中行一致。deferred保持selectedWordbookLoaded=false与主词表空，Indexed范围驻留<=240；这不等于进程内存峰值。
3. 独立SQL复核范围数量/目标/素材SHA及完整性，使用实际时间戳归属帧，保留任何失败与慢帧。最远选择位置为min(49000,范围长度-1)，不伪称每个筛选范围均有50k匹配。
4. 若发现生产缺陷先定位修复并相称验证；仅诊断时不重复606全量/Release，核对正式产物SHA，分析/格式/解析器负例通过后先CHANGELOG再453。

## 边界
- UI文本不新增，测试输入不当真实IME；设备/冷绘制/全程内存/完整恢复门禁保持。
- i18n新增/退休0，无catalog/AppI18n变化；范围/schema/版本及暂缓迁移兼容不变。

## 执行记录

- deferred原生1:40两项通过，40目标与范围/SQL/源SHA核对通过，始终未加载且主词表0条；近/远p95 268.889/36.534ms，1337操作帧零慢build、一慢raster。Indexed驻留为null表示无该类scope，不冒称未解码行或内存0。
- 原始分析1条if括号info已修，随后word/meaning/fuzzy/all在各自新隔离目录串行完成，结果见下方。正式606 Release哈希核对未变，无生产差异。

## 最终结果

- 五场景均两项通过，共200次目标/可命中行、独立SQL范围/数量/integrity/素材SHA一致。范围数deferred50000、word26518、meaning17355、fuzzy/all各50000；近端p95 268.889/269.817/281.994/269.204/268.567ms，远端36.534/34.766/34.607/52.787/53.051ms，详见[对照](../docs/learning/performance_607/comparison.json)。
- deferred主词表始终空且未加载；四搜索Indexed最大驻留118/75/120/120。6708操作帧2慢build、2慢raster，保留全部而不挑样：deferred jump_0_0 raster16.795ms、fuzzy jump_19_49000 build19.097ms、all jump_0_0 raster16.788ms/jump_0_49000 build18.473ms。
- 1文件最终分析无问题/格式、6项Python通过；606实际帧摘要重新计算与冻结值相同，正式app.so SHA核对未变。[回归](../docs/learning/performance_607/regression.json)明确仅诊断、不重复606全量1762/21及Release72.1秒。i18n新增/退休0，无文案调用触达，PROJECT_DOMAIN范围/schema/版本保持。
- 下一项不同首次远端目标/随机窗口（当前主要是两端重复热样本），按实际成本评估剩余OFFSET；不重复已验的相同端点，不宣称手机/真实IME/峰值或全程无掉帧。整体453继续。
