# 学习/练习性能真机采样标准操作步骤（SOP）

## 文档信息

- **日期**：2026-10-07
- **配套计划**：[`PLAN_477`](../../plans/PLAN_477_真机采样步骤SOP切片.md)
- **上游计划**：[`PLAN_453`](../../plans/PLAN_453_学习与练习深入优化执行计划.md) 阶段 0
- **桌面基线**：[`PLAN_476`](../../plans/PLAN_476_学习练习操作桌面Stopwatch基线切片.md)（`build/profile-learning-operations-20261007.json`）
- **性质**：**采样 SOP，未做真机测量**。设备/系统/构建类型实际值待真机环境填写。

## 一、前置条件

- 一台 Android 真机（优先低端机），开启开发者选项与 USB 调试。
- 本仓库可构建的 `profile` 构建（`flutter run --profile` 或 `.\scripts\build.ps1 -Target android-apk` 后安装）。
- 词库：内置15,000条词库 + PLAN_524真实50,000条ECDICT样本（K:/wordbook_samples/learning_524/en_zh_ecdict_real_50000.json；来源/哈希见[50k报告](LEARNING_REAL_50K_BASELINE_20261102.md)）。两者来源与字段形状不同，不直接解释为同条件规模对比。
- 计时工具：应用内已有慢查询日志（PLAN_457）+ `Stopwatch` 埋点；外部可用 Flutter DevTools 的 profile 时间线。

## 二、设备/系统/构建类型记录模板（每次采样必填）

| 项 | 值 |
|---|---|
| 设备型号 | （待填，如 Redmi 9A） |
| SoC / RAM | （待填） |
| Android 版本 | （待填） |
| 构建类型 | profile / release（注明） |
| Flutter 版本 | （待填，`flutter --version`） |
| 词库规模 | 15,000 / 50,000（注明） |
| 采样日期 | （待填） |

## 三、采样操作步骤（对应性能表各指标）

对每项指标，**同条件重复 ≥20 次**，记录 p50/p95/min/max，与 PLAN_476 桌面基线同口径。

1. **学习/练习首屏可交互**（目标 < 300 ms，缓存命中）
   - 冷启动后到学习 tab 首帧可交互；热启动（缓存命中）各测。
   - 用 profile 时间线 + 首帧时间戳。
2. **搜索首个结果**（目标 p95 < 250 ms，15k 词）
   - 词本浏览页输入固定查询词（覆盖 all/word/fuzzy 三模式），记录从输入提交到首个结果渲染。
3. **下一题反馈**（目标 p95 < 100 ms）
   - 练习会话页连续答题，记录从点击答案到下一题渲染（不含网络 AI）。
4. **答题写入不阻塞主 isolate**
   - 连续答题时观察 profile 时间线是否有主 isolate 长任务；慢写日志（`_practiceAnswerWriteWarnThresholdMs`）有无触发。
5. **详情内存窗口**
   - 连续打开多个词条详情，观察 hydrate 缓存是否稳定在 64 条上限（PLAN_453 阶段 2），heap snapshot 或运行时计数。
6. **导入峰值内存**
   - 分别导入15k与已取得的真实50k词库，观察 profile 内存峰值是否超过设备可用内存安全余量。
7. **滚动/切题帧率**
   - 词本长列表滚动、练习连续切题，观察是否持续掉帧（profile 帧时间线）。

## 四、数据记录格式

每项指标记录为：

```json
{
  "device": {"model": "", "soc": "", "ram": "", "android": ""},
  "build": {"type": "profile|release", "flutter": ""},
  "wordbookSize": 15000,
  "metric": "search_first_result",
  "repetitions": 20,
  "p50Micros": 0,
  "p95Micros": 0,
  "minMicros": 0,
  "maxMicros": 0,
  "meetsTarget": null,
  "notes": ""
}
```

## 五、与桌面基线（PLAN_476）的对照方法

- 同一操作、同一词库规模、同 ≥20 次重复、同 p50/p95/min/max 口径。
- 真机值 ÷ PLAN_476 桌面基线值 = 设备性能系数参考（仅作相对比较，不作绝对结论）。
- **只有真机数据可用于「性能已达标/已改善」的结论**；桌面基线只用于开发期相对比较（开发指南第五章：没有真机测量时不得宣称性能已改善）。

## 六、本 SOP 未做的事

- 未做任何真机测量；设备/系统/构建类型实际值待真机环境填写。
- 2026-11-02已取得真实50k并完成桌面异步导入/字段画像（PLAN_524）；设备导入、页面、帧与峰值内存仍待，不再以素材缺失作为阻碍。
- 未宣称任何性能结论。
