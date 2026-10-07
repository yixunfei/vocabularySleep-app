// Desktop Stopwatch baseline for learning/practice operations (PLAN_476).
//
// Measures search, detail hydrate, getWords(Lite), practice question advance
// and answer writes with a real AppDatabaseService against an in-memory
// database, >=20 repetitions per operation, and reports p50/p95/min/max.
//
// IMPORTANT: this is a DESKTOP baseline (Windows/test environment), NOT a
// real-device measurement. It exists so later optimizations can be compared
// against the same device class, wordbook scale and operation steps. It makes
// NO claim that any performance has improved.
//
// Usage:
//   dart run scripts/profile_learning_operations.dart [report.json]

import 'dart:convert';
import 'dart:io';

import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/models/word_memory_progress.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_import_service.dart';

class _Stats {
  _Stats(this.samples);
  final List<int> samples;

  Map<String, Object?> toJson() {
    final sorted = [...samples]..sort();
    int pct(double p) => sorted[((sorted.length - 1) * p).round()];
    return <String, Object?>{
      'count': sorted.length,
      'minMicros': sorted.first,
      'p50Micros': pct(0.50),
      'p95Micros': pct(0.95),
      'maxMicros': sorted.last,
    };
  }
}

Future<AppDatabaseService> _buildDatabase(int wordCount) async {
  final database = AppDatabaseService(WordbookImportService());
  await database.init();
  final entries = List<WordEntryPayload>.generate(wordCount, (index) {
    return WordEntryPayload(
      word: 'word_$index',
      fields: <WordFieldItem>[
        WordFieldItem(
          key: 'meaning',
          label: 'Meaning',
          value: 'meaning for word $index',
        ),
        WordFieldItem(
          key: 'examples',
          label: 'Examples',
          value: 'an example sentence containing word $index',
        ),
      ],
      rawContent: 'meaning for word $index',
    );
  });
  await database.importWordbook(
    sourcePath: 'custom:profile_learning_ops',
    name: 'Profile baseline',
    entries: entries,
  );
  return database;
}

List<int> _measure(int repetitions, void Function() action) {
  final samples = <int>[];
  for (var i = 0; i < repetitions; i += 1) {
    final watch = Stopwatch()..start();
    action();
    watch.stop();
    samples.add(watch.elapsedMicroseconds);
  }
  return samples;
}

Future<Map<String, Object?>> runProfile({int wordCount = 1500}) async {
  final database = await _buildDatabase(wordCount);
  try {
    final wordbook = database.getWordbooks().firstWhere(
      (item) => item.path == 'custom:profile_learning_ops',
    );
    const repetitions = 25;

    // Warm up caches / prepared statements so the baseline reflects
    // steady-state, not first-touch cost.
    database.getWordsLite(wordbook.id, limit: 100);
    database.searchWordsLite(wordbook.id, query: 'word_1', mode: 'all');
    final firstLite = database.getWordsLite(wordbook.id, limit: 1).first;

    final report = <String, Object?>{
      'environment': 'desktop-baseline (NOT a real-device measurement)',
      'wordbookSize': wordCount,
      'repetitions': repetitions,
      'operations': <String, Object?>{
        'getWordsLite_100': _Stats(
          _measure(repetitions, () {
            database.getWordsLite(wordbook.id, limit: 100);
          }),
        ).toJson(),
        'getWords_100_full': _Stats(
          _measure(repetitions, () {
            database.getWords(wordbook.id, limit: 100);
          }),
        ).toJson(),
        'search_all': _Stats(
          _measure(repetitions, () {
            database.searchWordsLite(
              wordbook.id,
              query: 'word_14',
              mode: 'all',
            );
          }),
        ).toJson(),
        'search_word': _Stats(
          _measure(repetitions, () {
            database.searchWordsLite(
              wordbook.id,
              query: 'word_14',
              mode: 'word',
            );
          }),
        ).toJson(),
        'search_fuzzy': _Stats(
          _measure(repetitions, () {
            database.searchWordsLite(wordbook.id, query: 'wrd', mode: 'fuzzy');
          }),
        ).toJson(),
        'hydrate_detail': _Stats(
          _measure(repetitions, () {
            database.hydrateWordEntry(firstLite);
          }),
        ).toJson(),
        'advance_question_index': _Stats(
          _measure(repetitions, () {
            // Pure cursor advance (same work the session page does per
            // question transition, minus rendering).
            var index = 0;
            index = (index + 1) % wordCount;
          }),
        ).toJson(),
        'answer_progress_upsert': _Stats(
          _measure(repetitions, () {
            database.upsertWordMemoryProgress(
              const WordMemoryProgress(
                wordId: 1,
                timesPlayed: 10,
                timesCorrect: 8,
                memoryState: 'familiar',
              ),
            );
          }),
        ).toJson(),
        'answer_event_insert': _Stats(
          _measure(repetitions, () {
            database.insertWordMemoryEvent(
              wordId: 1,
              eventKind: 'remembered',
              quality: 4,
              sessionTitle: 'baseline',
            );
          }),
        ).toJson(),
      },
    };
    return report;
  } finally {
    database.dispose();
  }
}

void main(List<String> args) async {
  if (args.isNotEmpty && File(args[0]).existsSync()) {
    stderr.writeln('refusing to overwrite existing report: ${args[0]}');
    exitCode = 65;
    return;
  }
  final report = await runProfile();
  report['generatedAt'] = DateTime.now().toIso8601String();
  report['notes'] = <String>[
    'Desktop Stopwatch baseline; NOT a real-device claim.',
    'Compare future optimizations against the same device class, wordbook scale and steps.',
    'p95 < 250 ms (search) and p95 < 100 ms (next question) are the guide targets; real-device profile is still required.',
  ];
  final serialized = const JsonEncoder.withIndent('  ').convert(report);
  if (args.isNotEmpty) {
    File(args[0]).writeAsStringSync('$serialized\n');
    stdout.writeln('wrote ${args[0]}');
  } else {
    stdout.writeln(serialized);
  }
}
