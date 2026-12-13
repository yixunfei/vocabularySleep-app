import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vocabulary_sleep_app/src/services/ai/ai_assistant_gateway.dart';
import 'package:vocabulary_sleep_app/src/services/ai/ai_assistant_models.dart';
import 'package:vocabulary_sleep_app/src/services/ai/ai_study_controller.dart';
import 'package:vocabulary_sleep_app/src/services/ai/ai_study_request.dart';
import 'test_support/ai_study_harness.dart';

AiAssistantRequest request({
  String word = 'apple',
  bool online = true,
  String language = 'en',
}) => buildAiStudyRequest(
  capability: AiCapability.generateExamples,
  languageCode: language,
  word: word,
  meaning: 'fruit',
  online: online,
);
http.Response answer([String text = 'A test example.']) => http.Response(
  jsonEncode({
    'choices': [
      {
        'message': {'content': text},
      },
    ],
  }),
  200,
);

void main() {
  test(
    'invalid connection drafts cannot block revoking consent and deleting credentials',
    () async {
      final h = AiStudyHarness();
      await h.enable();
      await h.controller.save(
        enabled: false,
        endpoint: 'invalid draft',
        model: '',
        apiKey: '',
      );
      expect(h.controller.isEnabled, isFalse);
      expect(h.secrets.value, isNull);
      h.controller.dispose();
    },
  );
  test(
    'connection restored with unsafe URL stays local without constructing HTTP',
    () async {
      final h = AiStudyHarness(
        clientFactory: () => throw StateError('network'),
      );
      await h.enable();
      h.settings.saveAiAssistantConnection(
        endpoint: 'http://unsafe.test/api',
        model: 'test',
      );
      expect((await h.controller.complete(request())).localTextKey, isNotNull);
      h.controller.dispose();
    },
  );

  test(
    'online confirmation belongs to the approved connection version',
    () async {
      var clients = 0;
      final headers = <String?>[];
      http.Client createClient() {
        clients++;
        return MockClient((request) async {
          headers.add(request.headers['authorization']);
          return answer();
        });
      }

      final h = AiStudyHarness(clientFactory: createClient);
      final another = AiStudyHarness(clientFactory: createClient);
      addTearDown(h.controller.dispose);
      addTearDown(another.controller.dispose);
      await h.enable();
      await another.enable();
      final before = h.controller.onlineConnection!;
      final changed = throwsA(
        isA<AiAssistantException>().having(
          (error) => error.kind,
          'kind',
          AiAssistantErrorKind.connectionChanged,
        ),
      );
      await h.controller.clearCache();
      expect(h.controller.isCurrentOnlineConnection(before), isTrue);
      await expectLater(
        another.controller.complete(request(), confirmedConnection: before),
        changed,
      );
      await h.controller.save(
        enabled: true,
        endpoint: before.endpoint,
        model: before.model,
        apiKey: 'rotated-fake-key',
      );
      expect(h.controller.endpoint, before.endpoint);
      expect(h.controller.model, before.model);
      await expectLater(
        h.controller.complete(request(), confirmedConnection: before),
        changed,
      );
      expect(clients, 0);
      final approved = h.controller.onlineConnection!;
      await h.controller.complete(request(), confirmedConnection: approved);
      expect(clients, 1);
      expect(headers, ['Bearer rotated-fake-key']);

      await h.controller.save(
        enabled: false,
        endpoint: approved.endpoint,
        model: approved.model,
      );
      await h.enable();
      await expectLater(
        h.controller.complete(request(), confirmedConnection: approved),
        changed,
      );
      expect(clients, 1);
    },
  );

  test(
    'bounded cache evicts the least recently used response within its TTL',
    () async {
      var now = DateTime(2026, 11, 1);
      var calls = 0;
      final h = AiStudyHarness(
        now: () => now,
        clientFactory: () => MockClient((_) async {
          calls++;
          return answer();
        }),
      );
      await h.enable();
      for (var i = 0; i < 32; i++) {
        await h.controller.complete(request(word: 'word$i'));
        now = now.add(const Duration(seconds: 11));
      }
      expect(
        (await h.controller.complete(request(word: 'word0'))).fromCache,
        isTrue,
      );
      await h.controller.complete(request(word: 'word32'));
      now = now.add(const Duration(seconds: 11));
      expect(
        (await h.controller.complete(request(word: 'word0'))).fromCache,
        isTrue,
      );
      expect(
        (await h.controller.complete(request(word: 'word1'))).fromCache,
        isFalse,
      );
      expect(calls, 34);
      h.controller.dispose();
    },
  );

  test(
    'summary requires current consent before network and cache lookup',
    () async {
      final payloads = <Object?>[];
      final h = AiStudyHarness(
        clientFactory: () => MockClient((request) async {
          final body = jsonDecode(request.body) as Map;
          final prompt = (body['messages'] as List).last['content'] as String;
          payloads.add(jsonDecode(prompt.split('\n').last));
          return answer();
        }),
      );
      addTearDown(h.controller.dispose);
      final summary = List.filled(612, '𠮷').join();
      AiAssistantRequest buildSummary({bool confirmed = false}) =>
          buildAiStudyRequest(
            capability: AiCapability.summarizeSession,
            languageCode: 'en',
            word: 'private word',
            meaning: 'private meaning',
            reasons: const ['meaning'],
            submitted: 'prior answer',
            questionType: 'meaning_choice',
            summary: summary,
            question: 'unsent question',
            online: true,
            summaryConfirmed: confirmed,
          );
      final approved = buildSummary(confirmed: true);
      final unapproved = buildSummary();
      expect(approved.context.sessionSummary!.runes, hasLength(600));
      expect(
        (await h.controller.complete(approved)).localTextKey,
        'ai.local.summary',
      );

      await h.enable();
      final connection = h.controller.onlineConnection!;
      expect(
        (await h.controller.complete(
          unapproved,
          confirmedConnection: connection,
        )).localTextKey,
        'ai.local.summary',
      );
      expect(
        (await h.controller.complete(approved)).localTextKey,
        'ai.local.summary',
      );
      expect(payloads, isEmpty);

      expect(
        (await h.controller.complete(
          approved,
          confirmedConnection: connection,
        )).localTextKey,
        isNull,
      );
      expect(payloads.single, {'summary': approved.context.sessionSummary});
      final withoutConfirmation = await h.controller.complete(approved);
      expect(withoutConfirmation.localTextKey, 'ai.local.summary');
      expect(withoutConfirmation.fromCache, isFalse);
      expect(
        (await h.controller.complete(
          approved,
          confirmedConnection: connection,
        )).fromCache,
        isTrue,
      );
      expect(payloads, hasLength(1));
    },
  );
  test(
    'disabled and local-only requests never construct an HTTP client',
    () async {
      var calls = 0;
      final h = AiStudyHarness(
        clientFactory: () {
          calls++;
          throw StateError('network');
        },
      );
      expect(
        (await h.controller.complete(request())).localTextKey,
        'ai.local.examples',
      );
      await h.enable();
      expect(
        (await h.controller.complete(request(online: false))).localTextKey,
        'ai.local.examples',
      );
      expect(calls, 0);
      h.controller.dispose();
    },
  );

  test(
    'save persists connection and consent but secrets only in secure storage',
    () async {
      final h = AiStudyHarness();
      await h.enable();
      final restarted = AiStudyController(
        settings: h.settings,
        secureStore: h.secrets,
      );
      expect(restarted.isEnabled, isTrue);
      expect(restarted.model, 'test-model');
      expect(await restarted.hasApiKey(), isTrue);
      expect(jsonEncode(h.store.values), isNot(contains('fake-key')));
      await restarted.save(
        enabled: false,
        endpoint: restarted.endpoint,
        model: restarted.model,
        apiKey: '',
      );
      expect(h.secrets.value, isNull);
      expect(restarted.isEnabled, isFalse);
      restarted.dispose();
      h.controller.dispose();
    },
  );

  test(
    'secure storage failure disables online mode without persisting plaintext',
    () async {
      final h = AiStudyHarness();
      await h.enable();
      h.secrets.fail = true;
      await expectLater(h.enable(), throwsStateError);
      expect(h.controller.isEnabled, isFalse);
      expect(jsonEncode(h.store.values), isNot(contains('fake-key')));
      h.controller.dispose();
    },
  );

  test(
    'first enabled request reaches HTTP without startup refresh and sends only approved fields',
    () async {
      late Map<String, dynamic> body;
      final h = AiStudyHarness(
        clientFactory: () => MockClient((r) async {
          body = jsonDecode(r.body) as Map<String, dynamic>;
          expect(r.headers['Authorization'], 'Bearer fake-key');
          expect(r.url.toString(), 'https://provider.test/v1/chat/completions');
          return answer();
        }),
      );
      await h.enable();
      final response = await h.controller.complete(request());
      expect(response.providerId, 'openai_compatible');
      expect(response.localTextKey, isNull);
      expect(body['model'], 'test-model');
      expect(body['max_completion_tokens'], 800);
      expect(body.keys.toSet(), {
        'model',
        'messages',
        'stream',
        'max_completion_tokens',
      });
      final prompt = (body['messages'] as List)[1]['content'] as String;
      expect(prompt, contains('apple'));
      expect(prompt, contains('Respond in en'));
      expect(prompt, isNot(contains('fake-key')));
      h.controller.dispose();
    },
  );

  test(
    'no key, HTTP errors and malformed responses all give local references',
    () async {
      for (final response in [
        http.Response('no', 401),
        http.Response('bad json', 200),
      ]) {
        final h = AiStudyHarness(
          clientFactory: () => MockClient((_) async => response),
        );
        await h.enable();
        expect(
          (await h.controller.complete(request())).localTextKey,
          'ai.local.examples',
        );
        h.secrets.value = null;
        expect(
          (await h.controller.complete(request(word: 'pear'))).localTextKey,
          'ai.local.examples',
        );
        h.controller.dispose();
      }
    },
  );

  test(
    'cached responses expire, isolate language, and clear without leaking after key changes',
    () async {
      var now = DateTime(2026, 11, 1);
      var calls = 0;
      final h = AiStudyHarness(
        now: () => now,
        clientFactory: () => MockClient((_) async {
          calls++;
          return answer();
        }),
      );
      await h.enable();
      await h.controller.complete(request());
      expect((await h.controller.complete(request())).fromCache, isTrue);
      expect(calls, 1);
      await h.controller.complete(request(language: 'zh'));
      expect(calls, 2);
      now = now.add(const Duration(minutes: 16));
      await h.controller.complete(request());
      expect(calls, 3);
      await h.controller.clearCache();
      await h.controller.complete(request());
      expect(calls, 4);
      await h.enable();
      await h.controller.complete(request());
      expect(calls, 5);
      h.controller.dispose();
    },
  );

  test(
    'rate limit allows six remote requests and rejects concurrent generation',
    () async {
      final gate = Completer<http.Response>();
      final h = AiStudyHarness(
        clientFactory: () => MockClient((_) => gate.future),
      );
      await h.enable();
      final first = h.controller.complete(request());
      await expectLater(
        h.controller.complete(request(word: 'pear')),
        throwsA(isA<AiAssistantException>()),
      );
      gate.complete(answer());
      await first;
      for (var i = 0; i < 5; i++) {
        await h.controller.complete(request(word: 'word$i'));
      }
      await expectLater(
        h.controller.complete(request(word: 'last')),
        throwsA(
          isA<AiAssistantException>().having(
            (e) => e.kind,
            'kind',
            AiAssistantErrorKind.rateLimited,
          ),
        ),
      );
      h.controller.dispose();
    },
  );

  test('cancel discards late response and releases the request slot', () async {
    final gate = Completer<http.Response>();
    var calls = 0;
    final h = AiStudyHarness(
      clientFactory: () => MockClient((_) {
        calls++;
        return gate.future;
      }),
    );
    await h.enable();
    final token = AiCancellationToken();
    final pending = h.controller.complete(request(), cancellation: token);
    while (calls == 0) {
      await Future<void>.delayed(Duration.zero);
    }
    token.cancel();
    await expectLater(
      pending,
      throwsA(
        isA<AiAssistantException>().having(
          (e) => e.kind,
          'kind',
          AiAssistantErrorKind.cancelled,
        ),
      ),
    );
    gate.complete(answer('stale'));
    await Future<void>.delayed(Duration.zero);
    final response = await h.controller.complete(request());
    expect(response.fromCache, isFalse);
    expect(calls, 2);
    h.controller.dispose();
  });

  test(
    'revoking consent during HTTP cancels result and falls back locally on next click',
    () async {
      final gate = Completer<http.Response>();
      var started = false;
      final h = AiStudyHarness(
        clientFactory: () => MockClient((_) {
          started = true;
          return gate.future;
        }),
      );
      await h.enable();
      final pending = h.controller.complete(request());
      while (!started) {
        await Future<void>.delayed(Duration.zero);
      }
      final expectation = expectLater(
        pending,
        throwsA(isA<AiAssistantException>()),
      );
      await h.controller.save(
        enabled: false,
        endpoint: h.controller.endpoint,
        model: h.controller.model,
      );
      await expectation;
      gate.complete(answer('late'));
      expect((await h.controller.complete(request())).localTextKey, isNotNull);
      h.controller.dispose();
    },
  );

  test(
    'request crop preserves Unicode and cache boundaries are unambiguous',
    () {
      final r = request(word: List.filled(150, '𠮷').join());
      expect(r.context.currentWord!.runes.length, 120);
      expect(
        const AiAssistantContext(
          currentWord: 'ab',
          currentMeaning: 'c',
        ).cacheScope(),
        isNot(
          const AiAssistantContext(
            currentWord: 'a',
            currentMeaning: 'bc',
          ).cacheScope(),
        ),
      );
      expect(
        AiStudyController.validEndpoint('https://user:secret@host/api'),
        isFalse,
      );
      expect(AiStudyController.validEndpoint('http://host/api'), isFalse);
    },
  );
}
