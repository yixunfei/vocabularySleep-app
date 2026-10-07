import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../scripts/profile_learning_operations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('profile_learning_ops_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
          return tempDir.path;
        });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('profile run produces stats for all operations', () async {
    // Small wordbook to keep the structural test fast; the script validates
    // the measurement pipeline, not the absolute numbers.
    final report = await runProfile(wordCount: 60);

    expect(report['wordbookSize'], 60);
    expect(report['repetitions'], 25);
    final operations = report['operations'] as Map<String, Object?>;
    const expected = <String>[
      'getWordsLite_100',
      'getWords_100_full',
      'search_all',
      'search_word',
      'search_fuzzy',
      'hydrate_detail',
      'advance_question_index',
      'answer_progress_upsert',
      'answer_event_insert',
    ];
    for (final name in expected) {
      final stats = operations[name] as Map<String, Object?>?;
      expect(stats, isNotNull, reason: '$name missing');
      expect(stats!['count'], 25, reason: '$name count');
      final min = stats['minMicros'] as int;
      final p50 = stats['p50Micros'] as int;
      final p95 = stats['p95Micros'] as int;
      final max = stats['maxMicros'] as int;
      expect(min <= p50, isTrue, reason: '$name ordering');
      expect(p50 <= p95, isTrue, reason: '$name ordering');
      expect(p95 <= max, isTrue, reason: '$name ordering');
    }
  });

  test('generates the desktop baseline report artifact', () async {
    // 1500-word proportional sample keeps the run fast while exercising the
    // same query shapes as the 15k built-in wordbook. Explicitly a DESKTOP
    // baseline, not a real-device measurement.
    final report = await runProfile(wordCount: 1500);
    report['generatedAt'] = DateTime(2026, 10, 7).toIso8601String();
    report['notes'] = <String>[
      'Desktop Stopwatch baseline; NOT a real-device claim.',
      'Compare future optimizations against the same device class, wordbook scale and steps.',
      'Guide targets: search p95 < 250 ms, next-question p95 < 100 ms; real-device profile still required.',
    ];

    final outFile = File('build/profile-learning-operations-20261007.json');
    if (outFile.existsSync()) {
      outFile.deleteSync();
    }
    outFile.createSync(recursive: true);
    outFile.writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert(report)}\n',
    );
    expect(outFile.existsSync(), isTrue);

    final parsed = jsonDecode(outFile.readAsStringSync());
    expect(parsed['environment'], contains('desktop-baseline'));
    expect((parsed['operations'] as Map).length, 9);
  });
}
