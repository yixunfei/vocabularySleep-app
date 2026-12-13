import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as path;

import '../scripts/reading_budget_trial.dart';

const _model = 'fixture-provider-hidden-from-reviewer';
const _privateField = 'provider-detail-not-in-the-passage';

Future<ProcessResult> _runReview(List<String> args) => Process.run('dart', [
  'run',
  'scripts/reading_budget_review.dart',
  ...args,
], runInShell: Platform.isWindows);

Map _readObject(File file) => jsonDecode(file.readAsStringSync()) as Map;

http.Response _completion(String reason, String text, {int output = 100}) =>
    http.Response(
      jsonEncode({
        'choices': [
          {
            'finish_reason': reason,
            'message': {'content': text},
          },
        ],
        'usage': {'prompt_tokens': 100, 'completion_tokens': output},
      }),
      200,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

http.Response _trialResponse(ReadingTrialSample sample, int budget) {
  if (sample.id == 'en-river-story' && budget == 800) {
    return _completion('length', '{"version":1', output: 800);
  }
  if (sample.id == 'en-travel-notice') {
    if (budget == 800) return http.Response('rate limited', 429);
    return _completion('stop', 'Not a passage');
  }
  final text = switch (sample.id) {
    'en-river-story' => 'We waited on the river bank until the ferry arrived.',
    'en-class-email' =>
      'Please confirm the deadline.\n```\nThe attachment gives the details.',
    'ja-reservation' => '本を予約して借りる。期限までに返す。',
    'zh-neighborhood' => '夜市很热闹。别犹豫，以免错过末班车。',
    _ => sample.generation.targets.map((target) => target.word).join(' '),
  };
  final multiEvidence = sample.id == 'de-appointment';
  const time = 'Die Praxis öffnet um neun Uhr.';
  return _completion(
    'stop',
    jsonEncode({
      'version': 1,
      'title': 'Fixture passage',
      'paragraphs': [
        {
          'spans': [
            {'text': text},
          ],
          if (sample.id == 'en-river-story') 'translation': '我们在河岸等渡轮。',
        },
        if (multiEvidence)
          {
            'spans': [
              {'text': time},
            ],
          },
      ],
      'questions': [
        if (sample.id != 'es-town-notice')
          {
            'prompt': 'What was stated?',
            'answer': multiEvidence ? '$text $time' : text,
            'evidence': 0,
            if (multiEvidence) 'additionalEvidence': [1],
          },
        if (sample.id == 'en-class-email' && budget == 800)
          {'prompt': 'Unsupported?', 'answer': 'Unknown', 'evidence': 9},
      ],
      'unusedProviderField': _privateField,
    }),
  );
}

void _recordJudgments(Map row) {
  row['natural'] = true;
  row['taskFulfilled'] = true;
  row['noMisleadingContent'] = true;
  if (row.containsKey('translationAccurate')) row['translationAccurate'] = true;
  for (final group in ['targets', 'questions']) {
    for (final item in row[group] as List) {
      (item as Map)
        ..['pass'] = true
        ..['evidence'] = 'Synthetic review of fixture';
    }
  }
}

void main() {
  late Directory temporary;
  late File report, manifest, scores;
  late String packetDirectory;
  late Map reportContent;

  setUpAll(() async {
    temporary = Directory.systemTemp.createTempSync('vocab-reading-review-');
    final samples = readingTrialSamples();
    var sent = 0;
    Future<http.Response> respond(http.Request request) async {
      final wire = jsonDecode(request.body) as Map;
      final sample = samples[sent++ ~/ 2];
      return _trialResponse(sample, wire['max_completion_tokens'] as int);
    }

    reportContent = await compareReadingBudgets(
      samples: samples,
      endpoint: 'https://trial.test/v1/chat/completions',
      model: _model,
      apiKey: 'synthetic-fixture-key',
      clientFactory: () => MockClient(respond),
      rates: (inputUsdPerMillion: 2, outputUsdPerMillion: 6),
      evidenceDirectory: temporary,
    );
    expect(sent, 16);
    expect(reportContent['sampleInputs'], hasLength(8));
    report = File(path.join(temporary.path, 'comparison.json'));
    expect(_readObject(report), reportContent);
    packetDirectory = path.join(temporary.path, 'packet');
    final prepared = await _runReview([
      '--prepare',
      report.path,
      packetDirectory,
    ]);
    expect(prepared.exitCode, 0, reason: '${prepared.stderr}');
    manifest = File(path.join(packetDirectory, 'manifest.json'));
    scores = File(path.join(packetDirectory, 'scores.json'));
  });

  tearDownAll(() {
    final resolved = temporary.resolveSymbolicLinksSync();
    expect(
      path.dirname(resolved),
      Directory.systemTemp.resolveSymbolicLinksSync(),
    );
    Directory(resolved).deleteSync(recursive: true);
  });

  test('freezes the plan and each result next to the full comparison', () {
    Map readEvidence(String name) =>
        _readObject(File(path.join(temporary.path, name)));

    final run = readEvidence('run.json');
    final schedule = run['schedule'] as List;
    final attempts = reportContent['attempts'] as List;
    expect(run['model'], _model);
    expect(run['pricingUsdPerMillion'], reportContent['pricingUsdPerMillion']);
    expect(run['sampleInputs'], reportContent['sampleInputs']);
    expect(schedule, hasLength(16));
    expect(DateTime.parse(run['createdAtUtc'] as String).isUtc, isTrue);
    for (final (index, attempt) in attempts.indexed) {
      final stem = (index + 1).toString().padLeft(2, '0');
      final started = readEvidence('$stem-started.json');
      final result = readEvidence('$stem-result.json');
      final startedAt = DateTime.parse(started['startedAtUtc'] as String);
      final finishedAt = DateTime.parse(
        result.remove('finishedAtUtc') as String,
      );
      expect(startedAt.isUtc, isTrue);
      expect(finishedAt.isUtc, isTrue);
      expect(schedule[index], {
        'attempt': index + 1,
        'sample': attempt['sample'],
        'budget': attempt['budget'],
      });
      expect(started['sample'], attempt['sample']);
      expect(started['budget'], attempt['budget']);
      expect(result, attempt);
    }
    for (final file in temporary.listSync().whereType<File>()) {
      final contents = file.readAsStringSync();
      expect(contents, isNot(contains('synthetic-fixture-key')));
      expect(contents, isNot(contains('https://trial.test')));
    }
  });

  test(
    'blinds all eight sample pairs and retains the original trial denominators',
    () async {
      final reviewer = File(
        path.join(packetDirectory, 'reviewer.md'),
      ).readAsStringSync();
      final blanks = scores.readAsStringSync();
      final mapping = _readObject(manifest);
      final cards = mapping['cards'] as Map;
      expect(cards, hasLength(13));
      expect(reviewer, contains('land beside a river'));
      expect(reviewer, contains('本を予約して借りる。期限までに返す。'));
      expect(reviewer, contains('夜市很热闹。别犹豫，以免错过末班车。'));
      expect(reviewer, contains('标注证据 第 1 段'));
      expect(reviewer, contains('标注证据 第 1、2 段'));
      expect(reviewer, contains('原稿有 1 道题未通过'));
      expect(reviewer, contains('\n````text\n'));
      final blindFiles = '$reviewer\n$blanks'.replaceAll(
        mapping['packet'] as String,
        '',
      );
      for (final hidden in [
        _model,
        _privateField,
        'estimatedUsd',
        '1600',
        '800',
        mapping['reportSha256'] as String,
        ...(reportContent['sampleInputs'] as Map).keys.cast<String>(),
      ]) {
        expect(blindFiles, isNot(contains(hidden)));
      }
      final returned = _readObject(scores);
      final rows = (returned['reviews'] as List).cast<Map>();
      expect(rows.map((row) => row['id']), orderedEquals(cards.keys));
      for (final row in rows) {
        _recordJudgments(row);
      }
      Map rowFor(String sample, {int budget = 1600}) {
        final id = cards.entries.singleWhere((entry) {
          final key = entry.value as Map;
          return key['sample'] == sample && key['budget'] == budget;
        }).key;
        return rows.singleWhere((row) => row['id'] == id);
      }

      rowFor('en-instructions')['taskFulfilled'] = false;
      final wrongSense =
          (rowFor('zh-neighborhood', budget: 800)['targets'] as List).first
              as Map;
      wrongSense['pass'] = false;
      wrongSense['evidence'] = 'Synthetic finding of an incorrect sense.';
      expect(rowFor('es-town-notice')['questions'], isEmpty);
      final pendingQuestion =
          (rowFor('de-appointment')['questions'] as List).single as Map;
      pendingQuestion['evidence'] = '';
      final filled = File(path.join(temporary.path, 'returned.json'));
      Future<Map> merge() async {
        filled.writeAsStringSync(jsonEncode(returned));
        final result = await _runReview([
          '--merge',
          report.path,
          manifest.path,
          filled.path,
        ]);
        expect(result.exitCode, 0, reason: '${result.stderr}');
        return (jsonDecode(result.stdout as String) as Map)['summary'] as Map;
      }

      final partial = await merge();
      expect(partial['800'], containsPair('attempts', 8));
      expect(partial['800'], containsPair('decodedPassages', 6));
      expect(partial['800'], containsPair('truncated', 1));
      expect(partial['800'], containsPair('knownFinishReasons', 7));
      expect(partial['800'], containsPair('validReviews', 6));
      expect(partial['800'], containsPair('reviewPassed', 4));
      expect(
        partial['800'],
        containsPair('estimatedUsdPerAcceptedPassage', null),
      );
      expect(partial['1600'], containsPair('attempts', 8));
      expect(partial['1600'], containsPair('decodedPassages', 7));
      expect(partial['1600'], containsPair('validReviews', 6));
      expect(partial['1600'], containsPair('reviewPending', 1));
      expect(
        partial['1600'],
        containsPair('estimatedUsdPerAcceptedPassage', null),
      );

      pendingQuestion['evidence'] = 'The evidence has now been reviewed.';
      final finished = (await merge())['1600'] as Map;
      expect(finished['validReviews'], 7);
      expect(finished['reviewPassed'], 6);
      expect(finished['reviewPending'], 0);
      expect(
        finished['latencyMs'],
        (reportContent['summary'] as Map)['1600']['latencyMs'],
      );
      expect(
        finished['estimatedUsdPerAcceptedPassage'],
        closeTo(0.0064 / 6, 1e-12),
      );
    },
  );

  test(
    'requires the original report, packet and unambiguous evidence numbers',
    () async {
      final overwrite = await _runReview([
        '--prepare',
        report.path,
        packetDirectory,
      ]);
      expect(overwrite.exitCode, 65, reason: '${overwrite.stderr}');
      final changed = File(path.join(temporary.path, 'changed.json'))
        ..writeAsStringSync('${report.readAsStringSync()}\n');
      final wrongReport = await _runReview([
        '--merge',
        changed.path,
        manifest.path,
        scores.path,
      ]);
      expect(wrongReport.exitCode, 65, reason: '${wrongReport.stderr}');
      expect(wrongReport.stdout, isEmpty);

      final invalid = File(path.join(temporary.path, 'invalid.json'));
      final wrongPacket = _readObject(scores)..['packet'] = 'different-packet';
      invalid.writeAsStringSync(jsonEncode(wrongPacket));
      final mixed = await _runReview([
        '--merge',
        report.path,
        manifest.path,
        invalid.path,
      ]);
      expect(mixed.exitCode, 65, reason: '${mixed.stderr}');
      expect(mixed.stdout, isEmpty);

      final ambiguous = _readObject(scores);
      final first = (ambiguous['reviews'] as List).first as Map;
      final targets = first['targets'] as List;
      targets.add(targets.first);
      invalid.writeAsStringSync(jsonEncode(ambiguous));
      final repeated = await _runReview([
        '--merge',
        report.path,
        manifest.path,
        invalid.path,
      ]);
      expect(repeated.exitCode, 65, reason: '${repeated.stderr}');
      expect(repeated.stderr, contains('duplicate number'));
      expect(repeated.stdout, isEmpty);
    },
  );
}
