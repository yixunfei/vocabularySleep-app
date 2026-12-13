/// Local study suggestions are key references, rendered in the UI language.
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
    final key = switch (request.capability) {
      AiCapability.explainMistake => 'ai.local.explain',
      AiCapability.generateExamples => 'ai.local.examples',
      AiCapability.suggestQuestions => 'ai.local.questions',
      AiCapability.summarizeSession => 'ai.local.summary',
      AiCapability.freeChat => 'ai.local.chat',
      AiCapability.reading ||
      AiCapability.wordUsage ||
      AiCapability.sentenceReview => 'ai.failed',
    };
    return AiAssistantResponse(
      text: '',
      fromCache: false,
      providerId: id,
      localTextKey: key,
      localParams: {
        'word': request.context.currentWord ?? '',
        'meaning': request.context.currentMeaning ?? '',
      },
    );
  }
}
