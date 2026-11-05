# 计划534：发音预览过期回退隔离

- 日期：2026-11-05
- 状态：已完成
- 主线：PLAN_453，TTS交互边界。

## 范围与步骤

1. 可控异步播放复现旧请求迟到失败覆盖新请求、销毁后回退及通知重入边界。
2. 发音预览增加请求代次与销毁校验，阻止过期错误提示/本地回退；当前请求正常失败回退保持。
3. 运行针对性回归、全量测试、目标分析及格式；按触达范围运行i18n审计，记录实际验证边界。
4. 更新changelog和主计划并提交。

不修改TTS提供商、联网授权、实际音频引擎取消语义或UI文案，不以fake播放测试冒充真机发声验收。保留远端失败的有效本地降级；新增/退休key预期0。

## 结果与证据

五项回归在原实现均失败（7原有通过/5失败）：旧远端错误、旧本地回退错误、dispose后的错误、stop后的错误、错误通知监听器重入发起新预览。旧请求会追加本地播放或覆盖错误；证据build/learning-534-before.log。

AppState持有预览代次，新有效预览递增、stop立即递增；两个异步错误出口和错误通知后的回退入口检查代次/销毁状态，销毁后入口直接返回。空文本保持无操作，正常远端失败及本地回退保留。AppState为既有超限文件，本轮仅增加生命周期身份和必要守卫，stop位于现有playback part，不另造跨模块协调层；实际音频引擎停止/取消与播放成功先后语义未改变。

- `flutter test --no-pub test/app_state_startup_test.dart test/tts_service_test.dart --reporter expanded`：24通过。
- `flutter test --no-pub --reporter expanded`：1578通过、3 opt-in跳过，4:30、退出0。
- `flutter analyze --no-pub lib/src/state/app_state.dart lib/src/state/app_state_playback.dart test/app_state_startup_test.dart`：45.7秒，0 error/warning、5既有prefer_initializing_formals info，退出1；已与HEAD相同构造函数核对，不写作零问题。
- `dart format --output=none --set-exit-if-changed` 三文件及`git diff --check`通过。
- `flutter build windows --release --no-pub`：108.7秒、退出0。未重复Android构建。
- `node scripts/audit_i18n_placeholders.js`：16478 key/1075 placeholder key，缺失/不匹配0。
- `node scripts/maintain_i18n_catalog.js --limit 20`：3520潜在未引用、417旧source、15 ready退休，fatal/blocked0；新增/退休0，不清历史债务。
- 旧helper与catalog Dart插值rg扫描均退出1、零匹配；不是扫描命令错误。

[证据与日志SHA](../docs/learning/verification_534/regression.json)。本轮不改变PROJECT_DOMAIN范围或1.0.2+3版本。fake播放Future证明并发控制，不能替代真实TTS发声、真机键盘/IME或底层音频生命周期验证；下一步继续这些边界及剩余性能工作，旧迁移兼容暂缓。
