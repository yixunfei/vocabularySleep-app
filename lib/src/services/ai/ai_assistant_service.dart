/// gateway 默认实现：组合 provider、超时、取消与离线降级。
///
/// 降级链：primary provider 不可用/失败时，若配置了 [fallbackProvider]
/// 则降级；两者都失败时抛出最后的 [AiAssistantException]。
/// gateway 自身不持有网络依赖，也不做密钥读取——凭据 slot 协议由
/// 后续远程 provider 切片通过 `SecureKeyValueStore` 注入实现。
library;

import 'dart:async';

import 'ai_assistant_gateway.dart';
import 'ai_assistant_models.dart';

class AiAssistantService implements AiAssistantGateway {
  AiAssistantService({
    required AiAssistantProvider primaryProvider,
    AiAssistantProvider? fallbackProvider,
    Duration timeout = const Duration(seconds: 20),
    bool enabled = true,
  }) : _primaryProvider = primaryProvider,
       _fallbackProvider = fallbackProvider,
       _timeout = timeout,
       _enabled = enabled;

  final AiAssistantProvider _primaryProvider;
  final AiAssistantProvider? _fallbackProvider;
  final Duration _timeout;
  bool _enabled;

  // [lint 说明] 字段名带前导下划线且构造参数公开命名，initializing formal
  // 会要求参数也叫 _primaryProvider，破坏公开 API 命名；保持显式初始化列表。

  @override
  String get activeProviderId => _primaryProvider.isAvailable
      ? _primaryProvider.providerId
      : (_fallbackProvider?.providerId ?? _primaryProvider.providerId);

  @override
  bool get isEnabled => _enabled;

  /// 运行期开关：关闭后所有请求立即以 unavailable 失败，
  /// 不触碰任何 provider。
  set enabled(bool value) {
    _enabled = value;
  }

  @override
  Future<AiAssistantResponse> complete(
    AiAssistantRequest request, {
    AiCancellationToken? cancellation,
  }) async {
    if (!_enabled) {
      throw const AiAssistantException(AiAssistantErrorKind.unavailable);
    }
    cancellation?.throwIfCancelled();

    AiAssistantException? primaryError;
    if (_primaryProvider.isAvailable) {
      try {
        return await _attempt(_primaryProvider, request, cancellation);
      } on AiAssistantException catch (error) {
        primaryError = error;
        // 取消是用户意图，不降级重试。
        if (error.kind == AiAssistantErrorKind.cancelled) rethrow;
      }
    }

    final fallback = _fallbackProvider;
    if (fallback != null && fallback.isAvailable) {
      cancellation?.throwIfCancelled();
      return _attempt(fallback, request, cancellation);
    }

    throw primaryError ??
        const AiAssistantException(AiAssistantErrorKind.unavailable);
  }

  Future<AiAssistantResponse> _attempt(
    AiAssistantProvider provider,
    AiAssistantRequest request,
    AiCancellationToken? cancellation,
  ) async {
    try {
      final response = await provider
          .complete(request, cancellation: cancellation)
          .timeout(_timeout);
      cancellation?.throwIfCancelled();
      return response;
    } on TimeoutException {
      throw const AiAssistantException(AiAssistantErrorKind.timeout);
    }
  }

  @override
  Future<void> clearCache() async {
    // 本切片 provider 均无持久缓存；远程 provider 切片接入时在此委托。
  }
}
