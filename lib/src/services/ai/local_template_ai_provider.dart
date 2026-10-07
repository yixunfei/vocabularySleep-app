/// 本地模板 provider：离线降级实现，输出确定性的本地文本。
///
/// [风险] 本 provider 不访问网络、不读取词库、不产生随机输出，
/// 相同输入永远得到相同输出（fromCache = true），便于测试与离线验收。
/// 模板文本是技术占位符而非用户可见 UI 文案：真实 UI 展示层在后续
/// 切片接入时必须替换为 `AppI18n.t(...)` 的 catalog key。
library;

import 'ai_assistant_gateway.dart';
import 'ai_assistant_models.dart';

class LocalTemplateAiProvider implements AiAssistantProvider {
  const LocalTemplateAiProvider();

  static const String id = 'local_template';

  @override
  String get providerId => id;

  @override
  bool get isAvailable => true;

  @override
  Future<AiAssistantResponse> complete(
    AiAssistantRequest request, {
    AiCancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    final body = switch (request.capability) {
      AiCapability.explainMistake => _explainMistake(request),
      AiCapability.generateExamples => _generateExamples(request),
      AiCapability.suggestQuestions => _suggestQuestions(request),
      AiCapability.summarizeSession => _summarizeSession(request),
      AiCapability.freeChat => _freeChat(request),
    };
    cancellation?.throwIfCancelled();
    return AiAssistantResponse(
      text: body,
      fromCache: true,
      providerId: providerId,
    );
  }

  String _explainMistake(AiAssistantRequest request) {
    final word = request.context.currentWord ?? '';
    final reasons = request.context.weakReasonIds.join(', ');
    return '[local-template] explainMistake word="$word" reasons="$reasons". '
        'Review the word, then answer again without hints.';
  }

  String _generateExamples(AiAssistantRequest request) {
    final word = request.context.currentWord ?? '';
    return '[local-template] generateExamples word="$word". '
        'Write one short sentence using the word, then read it aloud.';
  }

  String _suggestQuestions(AiAssistantRequest request) {
    final word = request.context.currentWord ?? '';
    return '[local-template] suggestQuestions word="$word". '
        'Prefer recall questions for weak words and spelling for confusions.';
  }

  String _summarizeSession(AiAssistantRequest request) {
    final summary = request.context.sessionSummary ?? '';
    return '[local-template] summarizeSession summary="$summary". '
        'Keep the next session short and finish every started round.';
  }

  String _freeChat(AiAssistantRequest request) {
    return '[local-template] freeChat unavailable offline. '
        'Enable an online provider to chat.';
  }
}
