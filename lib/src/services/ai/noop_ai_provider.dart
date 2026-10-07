/// 默认的不可用 provider：AI 功能关闭或无任何配置时的占位实现。
///
/// 恒不可用且 `complete` 抛出 [AiAssistantErrorKind.unavailable]，
/// 保证「关闭 AI 时学习/练习全部可用」的边界可被测试固定。
library;

import 'ai_assistant_gateway.dart';
import 'ai_assistant_models.dart';

class NoopAiProvider implements AiAssistantProvider {
  const NoopAiProvider();

  static const String id = 'noop';

  @override
  String get providerId => id;

  @override
  bool get isAvailable => false;

  @override
  Future<AiAssistantResponse> complete(
    AiAssistantRequest request, {
    AiCancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    throw const AiAssistantException(AiAssistantErrorKind.unavailable);
  }
}
