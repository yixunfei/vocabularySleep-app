import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http_testing;

import 'package:vocabulary_sleep_app/src/services/ai/ai_assistant_gateway.dart';
import 'package:vocabulary_sleep_app/src/services/ai/ai_assistant_models.dart';
import 'package:vocabulary_sleep_app/src/services/ai/openai_compatible_provider.dart';

AiAssistantRequest _request() {
  return const AiAssistantRequest(
    capability: AiCapability.explainMistake,
    prompt: 'Explain why "apple" was answered wrong.',
    context: AiAssistantContext(
      currentWord: 'apple',
      privacyLevel: AiPrivacyLevel.minimalContext,
    ),
  );
}

http_testing.MockClient _mockHttp(
  Future<http.Response> Function(http.Request) handler,
) {
  return http_testing.MockClient(handler);
}

http.Response _chatResponse(String content) {
  return http.Response(
    jsonEncode(<String, Object?>{
      'choices': <Map<String, Object?>>[
        <String, Object?>{
          'message': <String, Object?>{'role': 'assistant', 'content': content},
        },
      ],
    }),
    200,
    headers: <String, String>{'content-type': 'application/json'},
  );
}

void main() {
  group('availability', () {
    test('unavailable when disabled even with key', () async {
      final provider = OpenAiCompatibleProvider(
        endpoint: 'https://example.test/v1/chat/completions',
        model: 'm',
        apiKeyReader: () async => 'sk-test',
        enabledReader: () async => false,
        httpClient: _mockHttp((_) async => _chatResponse('x')),
      );

      await provider.refreshAvailability();
      expect(provider.isAvailable, isFalse);
      expect(
        () => provider.complete(_request()),
        throwsA(
          isA<AiAssistantException>().having(
            (e) => e.kind,
            'kind',
            AiAssistantErrorKind.unavailable,
          ),
        ),
      );
    });

    test('unavailable when key missing even if enabled', () async {
      final provider = OpenAiCompatibleProvider(
        endpoint: 'https://example.test/v1/chat/completions',
        model: 'm',
        apiKeyReader: () async => null,
        enabledReader: () async => true,
        httpClient: _mockHttp((_) async => _chatResponse('x')),
      );

      await provider.refreshAvailability();
      expect(provider.isAvailable, isFalse);
      expect(
        () => provider.complete(_request()),
        throwsA(
          isA<AiAssistantException>().having(
            (e) => e.kind,
            'kind',
            AiAssistantErrorKind.missingCredentials,
          ),
        ),
      );
    });

    test('available only when enabled and key present', () async {
      final provider = OpenAiCompatibleProvider(
        endpoint: 'https://example.test/v1/chat/completions',
        model: 'm',
        apiKeyReader: () async => 'sk-test',
        enabledReader: () async => true,
        httpClient: _mockHttp((_) async => _chatResponse('x')),
      );

      await provider.refreshAvailability();
      expect(provider.isAvailable, isTrue);
    });

    test('key reader failure degrades to unavailable', () async {
      final provider = OpenAiCompatibleProvider(
        endpoint: 'https://example.test/v1/chat/completions',
        model: 'm',
        apiKeyReader: () async => throw StateError('secure store down'),
        enabledReader: () async => true,
        httpClient: _mockHttp((_) async => _chatResponse('x')),
      );

      await provider.refreshAvailability();
      expect(provider.isAvailable, isFalse);
    });
  });

  group('complete', () {
    test(
      'local-only context cannot leave the device even through direct provider calls',
      () async {
        var calls = 0;
        final provider = OpenAiCompatibleProvider(
          endpoint: 'https://example.test/v1/chat/completions',
          model: 'm',
          apiKeyReader: () async => 'fake',
          enabledReader: () async => true,
          httpClient: _mockHttp((_) async {
            calls++;
            return _chatResponse('unexpected');
          }),
        );
        await expectLater(
          provider.complete(
            const AiAssistantRequest(
              capability: AiCapability.freeChat,
              prompt: 'private local prompt',
            ),
          ),
          throwsA(isA<AiAssistantException>()),
        );
        expect(calls, 0);
      },
    );
    test('parses first choice content and sends minimal body', () async {
      String? capturedBody;
      final provider = OpenAiCompatibleProvider(
        endpoint: 'https://example.test/v1/chat/completions',
        model: 'gpt-test',
        apiKeyReader: () async => 'sk-test',
        enabledReader: () async => true,
        httpClient: _mockHttp((request) async {
          capturedBody = request.body;
          return _chatResponse('  Because it is a fruit.  ');
        }),
      );

      final response = await provider.complete(_request());

      expect(response.text, 'Because it is a fruit.');
      expect(response.providerId, 'openai_compatible');
      expect(response.modelId, 'gpt-test');
      expect(response.fromCache, isFalse);

      // 请求体必须最小化：只含 model/messages，prompt 来自调用方，
      // 不含词库、学习历史或用户标识字段。
      final decoded = jsonDecode(capturedBody!) as Map<String, Object?>;
      expect(decoded.keys, containsAll(<String>['model', 'messages']));
      expect(decoded.containsKey('wordbook'), isFalse);
      expect(decoded.containsKey('history'), isFalse);
      expect(decoded.containsKey('user'), isFalse);
      expect(decoded.containsKey('stream'), isTrue);
      expect(decoded['stream'], isFalse);
    });

    test('sends bearer authorization header', () async {
      String? auth;
      final provider = OpenAiCompatibleProvider(
        endpoint: 'https://example.test/v1/chat/completions',
        model: 'm',
        apiKeyReader: () async => 'sk-secret',
        enabledReader: () async => true,
        httpClient: _mockHttp((request) async {
          auth = request.headers['Authorization'];
          return _chatResponse('ok');
        }),
      );

      await provider.complete(_request());
      expect(auth, 'Bearer sk-secret');
    });

    test('maps http error to providerFailure', () async {
      final provider = OpenAiCompatibleProvider(
        endpoint: 'https://example.test/v1/chat/completions',
        model: 'm',
        apiKeyReader: () async => 'sk-test',
        enabledReader: () async => true,
        httpClient: _mockHttp((_) async => http.Response('{"error":"x"}', 500)),
      );

      expect(
        () => provider.complete(_request()),
        throwsA(
          isA<AiAssistantException>().having(
            (e) => e.kind,
            'kind',
            AiAssistantErrorKind.providerFailure,
          ),
        ),
      );
    });

    test('maps HTTP 429 to rateLimited', () async {
      final provider = OpenAiCompatibleProvider(
        endpoint: 'https://example.test/v1/chat/completions',
        model: 'm',
        apiKeyReader: () async => 'sk-test',
        enabledReader: () async => true,
        httpClient: _mockHttp((_) async => http.Response('Busy', 429)),
      );

      await expectLater(
        provider.complete(_request()),
        throwsA(
          isA<AiAssistantException>().having(
            (e) => e.kind,
            'kind',
            AiAssistantErrorKind.rateLimited,
          ),
        ),
      );
    });

    test('maps socket exception to offline', () async {
      final provider = OpenAiCompatibleProvider(
        endpoint: 'https://example.test/v1/chat/completions',
        model: 'm',
        apiKeyReader: () async => 'sk-test',
        enabledReader: () async => true,
        httpClient: _mockHttp(
          (_) async => throw const SocketException('no route'),
        ),
      );

      expect(
        () => provider.complete(_request()),
        throwsA(
          isA<AiAssistantException>().having(
            (e) => e.kind,
            'kind',
            AiAssistantErrorKind.offline,
          ),
        ),
      );
    });

    test('maps malformed body to invalidResponse', () async {
      final provider = OpenAiCompatibleProvider(
        endpoint: 'https://example.test/v1/chat/completions',
        model: 'm',
        apiKeyReader: () async => 'sk-test',
        enabledReader: () async => true,
        httpClient: _mockHttp((_) async => http.Response('not json', 200)),
      );

      expect(
        () => provider.complete(_request()),
        throwsA(
          isA<AiAssistantException>().having(
            (e) => e.kind,
            'kind',
            AiAssistantErrorKind.invalidResponse,
          ),
        ),
      );
    });

    test('empty choices maps to invalidResponse', () async {
      final provider = OpenAiCompatibleProvider(
        endpoint: 'https://example.test/v1/chat/completions',
        model: 'm',
        apiKeyReader: () async => 'sk-test',
        enabledReader: () async => true,
        httpClient: _mockHttp(
          (_) async => http.Response('{"choices":[]}', 200),
        ),
      );

      expect(
        () => provider.complete(_request()),
        throwsA(
          isA<AiAssistantException>().having(
            (e) => e.kind,
            'kind',
            AiAssistantErrorKind.invalidResponse,
          ),
        ),
      );
    });

    test(
      'cancelled before request throws cancelled without http call',
      () async {
        var httpCalls = 0;
        final provider = OpenAiCompatibleProvider(
          endpoint: 'https://example.test/v1/chat/completions',
          model: 'm',
          apiKeyReader: () async => 'sk-test',
          enabledReader: () async => true,
          httpClient: _mockHttp((_) async {
            httpCalls += 1;
            return _chatResponse('x');
          }),
        );
        final token = AiCancellationToken()..cancel();

        expect(
          () => provider.complete(_request(), cancellation: token),
          throwsA(
            isA<AiAssistantException>().having(
              (e) => e.kind,
              'kind',
              AiAssistantErrorKind.cancelled,
            ),
          ),
        );
        expect(httpCalls, 0);
      },
    );
  });
}
