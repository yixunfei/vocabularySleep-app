/// AI 辅助 gateway 与 provider 的抽象边界。
///
/// 设计约束（开发指南第六章）：
/// - AI 不参与本地判题、SM-2 调度、到期计算或数据迁移。
/// - AI 失败不能阻断学习流程：所有错误以 [AiAssistantException] 抛出，
///   调用方必须能降级。
/// - provider 通过依赖注入传入；本文件不提供全局单例。
library;

import 'dart:async';
import 'ai_assistant_models.dart';

/// 取消 token：调用方持有并在用户离开页面或发起新请求时取消。
///
/// 同时提供协作检查与异步信号，传输层可监听信号关闭当前连接。
class AiCancellationToken {
  bool _cancelled = false;
  final _completion = Completer<void>();
  Future<void> get whenCancelled => _completion.future;

  bool get isCancelled => _cancelled;

  void cancel() {
    _cancelled = true;
    if (!_completion.isCompleted) _completion.complete();
  }

  void throwIfCancelled() {
    if (_cancelled) {
      throw const AiAssistantException(AiAssistantErrorKind.cancelled);
    }
  }
}

/// provider 抽象：真实实现（OpenAI 兼容等）与本地实现（noop/模板）
/// 都实现同一接口，便于 fake provider 测试与离线降级。
abstract class AiAssistantProvider {
  /// provider 稳定标识，用于缓存与诊断。
  String get providerId;

  /// 当前是否可用（例如 noop 恒不可用、本地模板恒可用、
  /// 远程 provider 依赖 key 与网络）。
  bool get isAvailable;

  /// 执行一次请求。实现必须：
  /// - 在协作点检查 [cancellation]（至少入口一次）；
  /// - 不抛出除 [AiAssistantException] 之外的异常；
  /// - 不修改 [request]。
  Future<AiAssistantResponse> complete(
    AiAssistantRequest request, {
    AiCancellationToken? cancellation,
  });
}

/// gateway 抽象：学习/练习链路只依赖此接口。
abstract class AiAssistantGateway {
  /// 当前生效的 provider 标识（诊断/设置页展示用）。
  String get activeProviderId;

  /// gateway 是否整体可用（关闭 AI 时为 false）。
  bool get isEnabled;

  /// 发起一次请求。取消/超时/失败都以 [AiAssistantException] 抛出，
  /// 调用方负责降级为本地行为。
  Future<AiAssistantResponse> complete(
    AiAssistantRequest request, {
    AiCancellationToken? cancellation,
  });

  /// 清空该 gateway 持有的响应缓存（若 provider 无缓存则为 no-op）。
  Future<void> clearCache();
}
