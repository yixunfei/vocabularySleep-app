import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:http/testing.dart';
import 'package:path/path.dart' as path;

import '../scripts/reading_budget_trial.dart';

http.Response completion(String reason, String text, {int? completionTokens}) =>
    http.Response(
      jsonEncode({
        'choices': [
          {
            'finish_reason': reason,
            'message': {'content': text},
          },
        ],
        if (completionTokens != null)
          'usage': {
            'prompt_tokens': 100,
            'completion_tokens': completionTokens,
          },
      }),
      200,
    );

void main() {
  test(
    'pairs the same requests and reports truncation, latency and known cost',
    () async {
      final payloads = <Map>[];
      Future<http.Response> respond(http.Request request) async {
        final body = jsonDecode(request.body) as Map;
        payloads.add(body);
        final requestText =
            (body['messages'] as List).last['content'] as String;
        expect(requestText, isNot(contains('trial-en-')));
        return switch (payloads.length) {
          1 => completion('length', '{"version":1', completionTokens: 800),
          2 => completion(
            'stop',
            jsonEncode({
              'version': 1,
              'title': 'Evening crossing',
              'paragraphs': [
                {
                  'spans': [
                    {'text': 'They reached the '},
                    {'text': 'bank', 'target': 0},
                    {'text': ' at sunset.'},
                  ],
                },
              ],
              'questions': [],
            }),
            completionTokens: 500,
          ),
          3 => completion('stop', 'Not a passage'),
          4 => http.Response('rate limited', 429),
          _ => throw StateError('Unexpected extra request'),
        };
      }

      var waits = 0;
      final samples = readingTrialSamples();
      expect(samples, hasLength(8));
      expect(samples.first.generation.request().maxTokens, 1600);
      final report = await compareReadingBudgets(
        samples: samples.take(2).toList(),
        endpoint: 'https://trial.test/v1/chat/completions',
        model: 'example-model',
        apiKey: 'fake-local-test-key',
        clientFactory: () => MockClient(respond),
        rates: (inputUsdPerMillion: 2, outputUsdPerMillion: 6),
        waitBetweenRequests: () async {
          waits++;
        },
      );
      expect(payloads.map((payload) => payload['max_completion_tokens']), [
        800,
        1600,
        1600,
        800,
      ]);
      expect(waits, 3);
      expect(payloads[0]['messages'], payloads[1]['messages']);
      expect(payloads[2]['messages'], payloads[3]['messages']);
      expect(jsonEncode(report), isNot(contains('fake-local-test-key')));

      final attempts = report['attempts'] as List;
      expect(attempts.map((row) => row['outcome']), [
        'truncated',
        'decoded',
        'invalidPassage',
        'rateLimited',
      ]);
      expect(attempts[0]['estimatedUsd'], closeTo(0.005, 0.000001));
      expect(attempts[1]['estimatedUsd'], closeTo(0.0032, 0.000001));
      expect(attempts[1]['coveredTargets'], 1);
      expect(attempts[2]['usage'], isNull);
      expect(attempts[3]['finishReason'], isNull);
      expect(attempts[3]['httpStatus'], 429);
      final summary = report['summary'] as Map;
      expect(summary['800']['attempts'], 2);
      expect(summary['800']['knownFinishReasons'], 1);
      expect(summary['800']['truncationRateAmongKnown'], 1);
      expect(summary['1600']['knownFinishReasons'], 2);
      expect(summary['1600']['truncationRateAmongKnown'], 0);
      expect(summary['1600']['decodedPassages'], 1);
      expect(
        summary['1600']['decodedLatencyMs']['p95'],
        greaterThanOrEqualTo(0),
      );
      expect(summary['1600']['completeEstimatedUsd'], isNull);
    },
  );

  test(
    'stops on a result write failure and leaves earlier evidence intact',
    () async {
      final root = Directory.systemTemp;
      final temporary = root.createTempSync('reading-trial-test-');
      addTearDown(() {
        final resolved = temporary.resolveSymbolicLinksSync();
        expect(path.dirname(resolved), root.resolveSymbolicLinksSync());
        Directory(resolved).deleteSync(recursive: true);
      });
      File evidence(String name) => File(path.join(temporary.path, name));

      final obstruction = evidence('02-result.json.tmp')
        ..writeAsStringSync('reserved');
      var sent = 0;
      final budgets = <int>[];
      final startedBudgets = <Object?>[];
      var firstResultAtSecondSend = false;
      Future<http.Response> respond(http.Request request) async {
        final stem = (++sent).toString().padLeft(2, '0');
        final started = jsonDecode(
          evidence('$stem-started.json').readAsStringSync(),
        );
        final body = jsonDecode(request.body) as Map;
        budgets.add(body['max_completion_tokens'] as int);
        startedBudgets.add(started['budget']);
        if (sent == 2) {
          firstResultAtSecondSend = evidence('01-result.json').existsSync();
        }
        return completion('length', '{"version":1', completionTokens: 800);
      }

      Future<Map<String, Object?>> run() => compareReadingBudgets(
        samples: readingTrialSamples().take(2).toList(),
        endpoint: 'https://trial.test/v1/chat/completions',
        model: 'example-model',
        apiKey: 'fake-local-test-key',
        clientFactory: () => MockClient(respond),
        rates: (inputUsdPerMillion: 2, outputUsdPerMillion: 6),
        evidenceDirectory: temporary,
      );

      final writeFailed = throwsA(isA<FileSystemException>());
      await expectLater(run(), writeFailed);
      expect(budgets, [800, 1600]);
      expect(startedBudgets, budgets);
      expect(firstResultAtSecondSend, isTrue);
      final first = evidence('01-result.json').readAsStringSync();
      expect(jsonDecode(first), containsPair('estimatedUsd', 0.005));
      expect(evidence('02-started.json').existsSync(), isTrue);
      expect(evidence('02-result.json').existsSync(), isFalse);
      expect(evidence('03-started.json').existsSync(), isFalse);
      expect(evidence('comparison.json').existsSync(), isFalse);
      expect(obstruction.readAsStringSync(), 'reserved');
      await expectLater(run(), writeFailed);
      expect(sent, 2);
      expect(evidence('01-result.json').readAsStringSync(), first);
    },
  );

  test(
    'the next budget waits for the timed-out HTTP connection to close',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final firstChunk = Completer<void>();
      final disconnected = Completer<void>();
      final payloads = <Map>[];
      final clients = <http.Client>[];
      addTearDown(() {
        for (final client in clients) {
          client.close();
        }
      });
      server.listen((request) async {
        final payload =
            jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        payloads.add(payload);
        if (payloads.length == 1) {
          request.response.done.ignore();
          final socket = await request.response.detachSocket(
            writeHeaders: false,
          );
          addTearDown(socket.destroy);
          void recordDisconnect() {
            if (!disconnected.isCompleted) disconnected.complete();
            socket.destroy();
          }

          socket.listen(
            (_) {},
            onDone: recordDisconnect,
            onError: (Object _) => recordDisconnect(),
            cancelOnError: true,
          );
          socket.write(
            'HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n1\r\n{\r\n',
          );
          await socket.flush();
          firstChunk.complete();
          return;
        }
        final reply = completion(
          'stop',
          jsonEncode({
            'version': 1,
            'title': 'Evening crossing',
            'paragraphs': [
              {
                'spans': [
                  {'text': 'They reached the '},
                  {'text': 'bank', 'target': 0},
                  {'text': ' at sunset.'},
                ],
              },
            ],
            'questions': [],
          }),
          completionTokens: 500,
        );
        request.response.add(reply.bodyBytes);
        await request.response.close();
      });

      final report = await compareReadingBudgets(
        samples: readingTrialSamples().take(1).toList(),
        endpoint:
            'http://${server.address.address}:${server.port}/chat/completions',
        model: 'fixture-model',
        apiKey: 'fixture-key',
        clientFactory: () {
          final transport = _LoopbackHttpOverrides().createHttpClient(null)
            ..findProxy = (_) => 'DIRECT';
          final client = IOClient(transport);
          clients.add(client);
          return client;
        },
        requestTimeout: const Duration(seconds: 2),
        waitBetweenRequests: () async {
          expect(firstChunk.isCompleted, isTrue);
          expect(payloads, hasLength(1));
          await disconnected.future.timeout(const Duration(seconds: 3));
        },
        rates: (inputUsdPerMillion: 2, outputUsdPerMillion: 6),
      );

      expect(payloads.map((payload) => payload['max_completion_tokens']), [
        800,
        1600,
      ]);
      expect(payloads[0]['messages'], payloads[1]['messages']);
      expect(clients, hasLength(2));
      final attempts = report['attempts']! as List;
      expect(attempts.map((row) => row['outcome']), ['timeout', 'decoded']);
      expect(attempts[0]['httpStatus'], 200);
      expect(attempts[0]['finishReason'], isNull);
      expect(attempts[0]['usage'], isNull);
      expect(attempts[0]['estimatedUsd'], isNull);
      expect(attempts[1]['estimatedUsd'], closeTo(0.0032, 0.000001));
    },
  );
}

class _LoopbackHttpOverrides extends HttpOverrides {}
