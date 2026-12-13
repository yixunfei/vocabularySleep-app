import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';

import 'package:vocabulary_sleep_app/src/models/study_sense_snapshot.dart';
import 'package:vocabulary_sleep_app/src/services/ai/ai_assistant_models.dart';
import 'package:vocabulary_sleep_app/src/services/ai/openai_compatible_provider.dart';
import 'package:vocabulary_sleep_app/src/services/learning/reading_generation.dart';

const _responseLimit = 24 * 1024;
const _timeout = Duration(seconds: 5);
const _title = 'Train update 🚉';

final _reading = ReadingGeneration(
  targets: const [
    StudySenseSnapshot(
      wordbookId: 1,
      identity: 'fixture:platform',
      senseIndex: 0,
      word: 'platform',
      meaning: 'a place to board a train',
      language: 'en',
    ),
  ],
  language: 'en',
  translationLanguage: 'zh',
  genre: ReadingGenre.practical,
  level: ReadingLevel.basic,
  length: ReadingLength.brief,
  topic: 'Train travel',
);

List<int> _envelope({int? size}) {
  final content = jsonEncode({
    'version': 1,
    'title': _title,
    'paragraphs': [
      {
        'spans': [
          {'text': 'Wait on '},
          {'text': 'platform', 'target': 0},
          {'text': ' four.'},
        ],
        'translation': '请在四号站台候车。',
      },
    ],
    'questions': [],
  });
  final body = utf8.encode(
    jsonEncode({
      'choices': [
        {
          'finish_reason': 'stop',
          'message': {'content': content},
        },
      ],
    }),
  );
  return size == null
      ? body
      : [...body, ...List.filled(size - body.length, 32)];
}

Future<OpenAiCompatibleProvider> _localProvider(
  Future<void> Function(HttpRequest) handle,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  final client = IOClient(
    _LoopbackHttpOverrides().createHttpClient(null)
      ..findProxy = (_) => 'DIRECT',
  );
  addTearDown(client.close);
  server.listen((request) async {
    request.response.done.ignore();
    request.response.bufferOutput = false;
    await handle(request);
  });
  return OpenAiCompatibleProvider(
    endpoint:
        'http://${server.address.address}:${server.port}/chat/completions',
    model: 'fixture',
    apiKeyReader: () async => 'fixture-key',
    enabledReader: () async => true,
    httpClient: client,
    timeout: _timeout,
  );
}

class _LoopbackHttpOverrides extends HttpOverrides {}

Matcher _failure(AiAssistantErrorKind kind) => throwsA(
  isA<AiAssistantException>().having((error) => error.kind, 'kind', kind),
);

void main() {
  for (final (name, completion) in [
    ('reading', _reading.request()),
    (
      'free chat',
      const AiAssistantRequest(
        capability: AiCapability.freeChat,
        prompt: 'Explain the word platform.',
        context: AiAssistantContext(
          privacyLevel: AiPrivacyLevel.minimalContext,
        ),
      ),
    ),
  ]) {
    test('$name uses only the configured HTTP endpoint', () async {
      final requests = <(String, String)>[];
      final provider = await _localProvider((request) async {
        await request.drain<void>();
        requests.add((request.method, request.uri.path));
        if (request.uri.path == '/chat/completions') {
          request.response.statusCode = HttpStatus.seeOther;
          request.response.headers.set(HttpHeaders.locationHeader, '/other');
        } else {
          request.response.add(_envelope());
        }
        await request.response.close();
      });

      final outcome = await provider
          .complete(completion)
          .then<Object>((result) => result, onError: (Object error) => error);
      expect(requests, [('POST', '/chat/completions')]);
      expect(
        outcome,
        isA<AiAssistantException>()
            .having(
              (error) => error.kind,
              'kind',
              AiAssistantErrorKind.providerFailure,
            )
            .having((error) => error.message, 'message', 'http 303'),
      );
    });
  }

  test(
    'exact limit accepts UTF-8 split across HTTP chunks at both budgets',
    () async {
      final received = <int>[];
      final bytes = _envelope(size: _responseLimit);
      final split = bytes.indexOf(0xf0) + 2;
      expect(split, greaterThan(2));
      final provider = await _localProvider((request) async {
        final payload =
            jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        received.add(payload['max_completion_tokens'] as int);
        expect(payload['stream'], isFalse);
        final response = request.response;
        response.headers.chunkedTransferEncoding = true;
        response.add(bytes.sublist(0, split));
        await response.flush();
        response.add(bytes.sublist(split));
        await response.close();
      });

      for (final budget in [800, 1600]) {
        final reply = await provider.complete(
          _reading.request(maxTokens: budget),
        );
        final passage = _reading.decode(reply.text);
        expect(passage.title, _title);
        expect(passage.paragraphs.single.translation, '请在四号站台候车。');
        expect(passage.coveredTargets, {0});
      }
      expect(received, [800, 1600]);
    },
  );

  test(
    'rejects the first excess chunk while the HTTP response stays open',
    () async {
      final provider = await _localProvider((request) async {
        await request.drain<void>();
        final response = request.response;
        response.headers.chunkedTransferEncoding = true;
        response.add(_envelope(size: _responseLimit));
        await response.flush();
        response.add([32]);
        await response.flush();
      });

      await expectLater(
        provider.complete(_reading.request()),
        _failure(AiAssistantErrorKind.invalidResponse),
      );
    },
  );

  test(
    'declared oversize fails without its body and preserves HTTP 429',
    () async {
      final statusCodes = [HttpStatus.ok, HttpStatus.tooManyRequests].iterator;
      final provider = await _localProvider((request) async {
        await request.drain<void>();
        statusCodes.moveNext();
        final response = request.response;
        response.statusCode = statusCodes.current;
        response.contentLength = _responseLimit + 1;
        response.add([32]);
        await response.flush();
      });

      await expectLater(
        provider.complete(_reading.request()),
        _failure(AiAssistantErrorKind.invalidResponse),
      );
      await expectLater(
        provider.complete(_reading.request()),
        _failure(AiAssistantErrorKind.rateLimited),
      );
    },
  );

  test(
    'compressed responses are limited by the bytes read after decoding',
    () async {
      final equal = GZipCodec(level: 0).encode(_envelope(size: _responseLimit));
      final over = gzip.encode(_envelope(size: _responseLimit + 1));
      expect(equal.length, greaterThan(_responseLimit));
      expect(over.length, lessThan(_responseLimit));
      final bodies = [equal, over].iterator;
      final provider = await _localProvider((request) async {
        await request.drain<void>();
        bodies.moveNext();
        final body = bodies.current;
        final response = request.response;
        response.headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
        response.contentLength = body.length;
        response.add(body);
        await response.close();
      });

      final reply = await provider.complete(_reading.request());
      expect(_reading.decode(reply.text).title, _title);
      await expectLater(
        provider.complete(_reading.request()),
        _failure(AiAssistantErrorKind.invalidResponse),
      );
    },
  );

  test(
    'rejects damaged UTF-8 with valid JSON structure and accepts a retry',
    () async {
      final damaged = _envelope();
      damaged[damaged.indexOf(0xf0) + 1] = 0xff;
      final bodies = [damaged, _envelope()].iterator;
      final provider = await _localProvider((request) async {
        await request.drain<void>();
        bodies.moveNext();
        request.response.add(bodies.current);
        await request.response.close();
      });

      await expectLater(
        provider.complete(_reading.request()),
        _failure(AiAssistantErrorKind.invalidResponse),
      );
      final reply = await provider.complete(_reading.request());
      expect(_reading.decode(reply.text).title, _title);
    },
  );
}
