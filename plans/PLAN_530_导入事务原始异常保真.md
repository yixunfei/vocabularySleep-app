# 计划530：导入事务原始异常保真

- 日期：2026-11-02
- 状态：已完成
- 主线：PLAN_453，承接529真实磁盘满时ROLLBACK掩盖原异常。

## 实施步骤

1. 用真实SQLite自动回滚故障复现同步/异步/后台导入的错误覆盖，保留修改前失败证据；不再次填满宿主磁盘。
2. 基于连接autocommit状态，避免事务已自动结束时继续ROLLBACK；保留正常事务与嵌套savepoint回滚语义及depth恢复。
3. 验证原始错误、失败导入原子性、现有词库保留和解除故障后重试；覆盖仍活动的事务以及嵌套事务。
4. 运行相称回归、分析/格式和构建；先更新changelog，再更新主计划并提交。

## 边界

不修改导入格式、词条内容、正常提交、schema、UI文案或旧迁移兼容。真实宿主磁盘满发生于529，后续用隔离库故障重现相同自动回滚状态，不冒称完成真机磁盘满验收。

## 2026-11-05 续验

已复现同步/异步/后台入口及嵌套事务的自动回滚错误覆盖；同时发现同步解析器吞掉数据库ABORT异常并返回部分成功。现改为仅捕获JSON解码FormatException，消费者/进度回调异常原样传播；连接autocommit已开启时跳过重复回滚。正常活动事务仍执行原回滚/savepoint逻辑。

新增8项真实SQLite导入原子性/重试用例与17项回调错误/JSONL回归，联合92项通过，五文件分析无问题。修改前失败日志build/learning-530-before.log；最终联合日志build/learning-530-target-final.log。i18n新增/退休0，无文案调用变化。全量1571项通过/3 opt-in跳过（4:49、退出0），Windows Release129.1秒通过，四文件格式0 changed、差异检查通过。Android构建/真机磁盘满本轮未复验。源码中的既有长解析函数仅收紧异常边界，不做无关拆分。

后续继续PLAN_453卡片刷新、加载/搜索/TTS和设备验收。本修复验证SQLite自动回滚状态及正常ABORT回滚，不等于重做宿主磁盘满或Android真机验收。

## Android补验进行中（2026-11-05）

正式ARM64目标Debug首次197.2秒/退出0并生成含新代码APK，但日志出现rquickjs-sys bindgen找不到stdbool.h，不能作为完整构建成功。证据docs/learning/verification_530/android-build.json明确标记未接受。旧包保留L:/workspace/vocabularySleep-app-diagnostics/recovery-530-before。

NDK资源头文件已核实在llvm/prebuilt/windows-x86_64/lib/clang/19/include；仅本次进程设置BINDGEN_EXTRA_CLANG_ARGS=-resource-dir=<该clang/19目录>后重跑，日志build/learning-530-android-retry.log。当前exec会话83259仍需轮询，未完成验收或提交补验文档。

第二次构建（83259）41.2秒退出0但仍出现相同原生错误，未接受：cargokit的目标专用bindgen参数覆盖通用参数。第三次仅本进程设置C_INCLUDE_PATH=<NDK>/toolchains/llvm/prebuilt/windows-x86_64/lib/clang/19/include与CLANG_PATH=<NDK>/toolchains/llvm/prebuilt/windows-x86_64/bin/clang.exe，日志build/learning-530-android-headers.log，exec会话2081仍在运行；已确认cargo/rustc活跃。完成后必须核对原生日志、libfjs.so新产物与APK内哈希，旧ARM64库时间为2026-11-01，不可将旧缓存打包当作成功。

最终第三次会话2081已退出0，302.5秒；无SEVERE/fatal error。新ARM64 libfjs生成于2026-11-05，与merged库哈希相同；APK内库与stripped库哈希相同且ELF machine183，新导入守卫存在/测试入口不存在。APK SHA256=394577e31ce28295cc129627ec14977110034349818d6b84442a366ccf74798e。补验完成，证据../docs/learning/verification_530/android-build.json；两次拒绝原因保留，不作为真机或其他ABI验收。
