import 'package:flutter_test/flutter_test.dart';

import 'package:vocabulary_sleep_app/src/services/ai/ai_assistant_gateway.dart';
import 'package:vocabulary_sleep_app/src/services/ai/ai_assistant_models.dart';
import 'package:vocabulary_sleep_app/src/services/ai/ai_assistant_service.dart';
import 'package:vocabulary_sleep_app/src/services/ai/local_template_ai_provider.dart';
import 'package:vocabulary_sleep_app/src/services/ai/noop_ai_provider.dart';

class _FakeProvider implements AiAssistantProvider {
  _FakeProvider({
    required this.id,
    this.available = true,
    this.responder,
    this.latency = Duration.zero,
  });

  final String id;
  final bool available;
  final AiAssistantResponse Function(AiAssistantRequest request)? responder;
  final Duration latency;
  int calls = 0;

  @override
  String get providerId => id;

  @override
  bool get isAvailable => available;

  @override
  Future<AiAssistantResponse> complete(
    AiAssistantRequest request, {
    AiCancellationToken? cancellation,
  }) async {
    calls += 1;
    cancellation?.throwIfCancelled();
    if (latency > Duration.zero) {
      await Future<void>.delayed(latency);
    }
    cancellation?.throwIfCancelled();
    final fn = responder;
    if (fn == null) {
      throw const AiAssistantException(AiAssistantErrorKind.providerFailure);
    }
    return fn(request);
  }
}

AiAssistantRequest _request({
  AiCapability capability = AiCapability.explainMistake,
  String prompt = 'explain',
  AiAssistantContext context = const AiAssistantContext(
    currentWord: 'apple',
    weakReasonIds: <String>['meaning'],
  ),
}) {
  return AiAssistantRequest(
    capability: capability,
    prompt: prompt,
    context: context,
  );
}

void main() {
  test('noop provider is unavailable and throws unavailable', () async {
    const provider = NoopAiProvider();
    expect(provider.isAvailable, isFalse);
    expect(provider.providerId, 'noop');
    await expectLater(
      provider.complete(_request()),
      throwsA(
        isA<AiAssistantException>().having(
          (error) => error.kind,
          'kind',
          AiAssistantErrorKind.unavailable,
        ),
      ),
    );
  });

  test('local template provider answers deterministically offline', () async {
    const provider = LocalTemplateAiProvider();
    expect(provider.isAvailable, isTrue);

    final first = await provider.complete(_request());
    final second = await provider.complete(_request());

    expect(first.providerId, 'local_template');
    expect(first.fromCache, isFalse);
    expect(first.localTextKey, second.localTextKey);
    expect(first.localTextKey, 'ai.local.explain');
    expect(first.localParams['word'], 'apple');
  });

  test('gateway uses primary provider when available', () async {
    final primary = _FakeProvider(
      id: 'fake_primary',
      responder: (request) => AiAssistantResponse(
        text: 'primary:${request.prompt}',
        fromCache: false,
        providerId: 'fake_primary',
      ),
    );
    final service = AiAssistantService(primaryProvider: primary);

    final response = await service.complete(_request());

    expect(response.text, 'primary:explain');
    expect(primary.calls, 1);
    expect(service.activeProviderId, 'fake_primary');
    expect(service.isEnabled, isTrue);
  });

  test('gateway falls back when primary is unavailable', () async {
    final primary = _FakeProvider(id: 'down', available: false);
    const fallback = LocalTemplateAiProvider();
    final service = AiAssistantService(
      primaryProvider: primary,
      fallbackProvider: fallback,
    );

    final response = await service.complete(_request());

    expect(response.providerId, 'local_template');
    expect(primary.calls, 0);
    expect(service.activeProviderId, 'local_template');
  });

  test('gateway falls back when primary throws provider failure', () async {
    final primary = _FakeProvider(id: 'failing');
    const fallback = LocalTemplateAiProvider();
    final service = AiAssistantService(
      primaryProvider: primary,
      fallbackProvider: fallback,
    );

    final response = await service.complete(_request());

    expect(response.providerId, 'local_template');
    expect(primary.calls, 1);
  });

  test('disabled gateway fails fast without touching providers', () async {
    final primary = _FakeProvider(
      id: 'fake',
      responder: (request) => const AiAssistantResponse(
        text: 'should not run',
        fromCache: false,
        providerId: 'fake',
      ),
    );
    final service = AiAssistantService(
      primaryProvider: primary,
      enabled: false,
    );

    await expectLater(
      service.complete(_request()),
      throwsA(
        isA<AiAssistantException>().having(
          (error) => error.kind,
          'kind',
          AiAssistantErrorKind.unavailable,
        ),
      ),
    );
    expect(primary.calls, 0);
  });

  test('cancellation before request aborts without provider call', () async {
    final primary = _FakeProvider(id: 'fake');
    final service = AiAssistantService(primaryProvider: primary);
    final token = AiCancellationToken()..cancel();

    await expectLater(
      service.complete(_request(), cancellation: token),
      throwsA(
        isA<AiAssistantException>().having(
          (error) => error.kind,
          'kind',
          AiAssistantErrorKind.cancelled,
        ),
      ),
    );
    expect(primary.calls, 0);
  });

  test('cancellation does not fall back to secondary provider', () async {
    final primary = _FakeProvider(id: 'primary');
    const fallback = LocalTemplateAiProvider();
    final service = AiAssistantService(
      primaryProvider: primary,
      fallbackProvider: fallback,
    );
    final token = AiCancellationToken()..cancel();

    await expectLater(
      service.complete(_request(), cancellation: token),
      throwsA(
        isA<AiAssistantException>().having(
          (error) => error.kind,
          'kind',
          AiAssistantErrorKind.cancelled,
        ),
      ),
    );
  });

  test('slow provider surfaces timeout error', () async {
    final primary = _FakeProvider(
      id: 'slow',
      latency: const Duration(milliseconds: 80),
      responder: (request) => const AiAssistantResponse(
        text: 'late',
        fromCache: false,
        providerId: 'slow',
      ),
    );
    final service = AiAssistantService(
      primaryProvider: primary,
      timeout: const Duration(milliseconds: 10),
    );

    await expectLater(
      service.complete(_request()),
      throwsA(
        isA<AiAssistantException>().having(
          (error) => error.kind,
          'kind',
          AiAssistantErrorKind.timeout,
        ),
      ),
    );
  });

  test('failed gateway does not block caller flow when caught', () async {
    final service = AiAssistantService(primaryProvider: const NoopAiProvider());

    var answeredLocally = false;
    try {
      await service.complete(_request());
    } on AiAssistantException {
      answeredLocally = true;
    }

    expect(answeredLocally, isTrue);
  });

  test('cache key is stable and capability-scoped', () {
    final a = _request();
    final b = _request();
    final c = _request(capability: AiCapability.generateExamples);

    expect(a.cacheKey(), b.cacheKey());
    expect(a.cacheKey(), isNot(c.cacheKey()));
  });
}
