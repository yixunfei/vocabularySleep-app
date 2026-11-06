import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/app_home_tab.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_import_service.dart';
import 'practice_process_sandbox.dart';
import 'learning_objective_profile.dart';
import 'learning_page_profile_support.dart';

bool get profileReal50k => Platform.environment['PROFILE_DATASET'] == 'real50k';
int get profileWordCount => profileReal50k ? 50000 : 15000;
String get profileSourcePath => profileReal50k
    ? File(Platform.environment['REAL_50K_SOURCE']!).absolute.path
    : 'custom:page-profile';
const real50kSha256 =
    '33232279d8ba053f8e4668da909702cedccf6038441e96f8db737474b77cdc5d';

Future<Map<String, Object?>> seedProfileDataset(
  PracticeProcessSandbox sandbox, {
  bool allowMixed = false,
}) async {
  if (File(sandbox.databasePath).existsSync()) {
    throw StateError('Refusing existing DB');
  }
  final dataset = Platform.environment['PROFILE_DATASET'];
  if (dataset != null && dataset != 'real50k' && dataset != 'builtin15k') {
    throw StateError('Unknown profile dataset: $dataset');
  }
  final importer = WordbookImportService();
  final asset = profileReal50k
      ? null
      : await rootBundle.load('assets/en_zh_15000_wordbook.json');
  final data = profileReal50k
      ? await File(profileSourcePath).readAsBytes()
      : asset!.buffer.asUint8List(asset.offsetInBytes, asset.lengthInBytes);
  final hash = sha256.convert(data).toString();
  if (profileReal50k) expect(hash, real50kSha256);
  final result = <String, Object?>{
    'sourceSha256': hash,
    'wordCount': profileWordCount,
  };
  final database = AppDatabaseService(importer);
  await database.init();
  try {
    final settings = SettingsService(database);
    settings.saveUiLanguage('en');
    settings.saveStartupPage(AppHomeTab.practice);
    settings.saveFirstRunSetupCompleted(true);
    settings.saveStartupTodoPromptEnabled(false);
    settings.saveRemoteResourcePrewarmCompleted(true);
    settings.saveWeatherEnabled(false);
    settings.savePracticeDashboard(
      PracticeDashboardState(
        sessionPrefs: PracticeSessionPreferences(
          defaultQuestionType: profileQuestionType(allowMixed: allowMixed),
          showAnswerFeedbackDialog: false,
        ),
      ),
    );
    final watch = Stopwatch()..start();
    if (profileReal50k) {
      await database.importWordbookFileAsync(
        filePath: profileSourcePath,
        name: 'Profile',
      );
    } else {
      final entries = importer.parseJsonText(utf8.decode(data));
      expect(entries.length, profileWordCount);
      await database.importWordbook(
        sourcePath: profileSourcePath,
        name: 'Profile',
        entries: entries,
      );
    }
    result['importMicros'] = watch.elapsedMicroseconds;
    final book = database.getWordbooks().singleWhere(
      (b) => b.path == profileSourcePath,
    );
    expect(book.wordCount, profileWordCount);
    if (profileReal50k) {
      result['queries'] = sampleProfileQueries(database, book.id);
    }
  } finally {
    database.dispose();
  }
  return result;
}

Map<String, Object?> sampleProfileQueries(AppDatabaseService db, int bookId) {
  final first = db.getWordsLite(bookId, limit: 100);
  final last = db.getWordsLite(bookId, limit: 100, offset: 49900);
  expect(first, hasLength(100));
  expect(last, hasLength(100));
  expect(
    first.map((w) => w.id).toSet().intersection(last.map((w) => w.id).toSet()),
    isEmpty,
  );
  final samples = <String, Object?>{};
  void measure(String name, void Function(int) query) {
    final times = <int>[];
    for (var i = 0; i < 30; i++) {
      final watch = Stopwatch()..start();
      query(i);
      if (i >= 5) times.add(watch.elapsedMicroseconds);
    }
    samples[name] = profileStats(times);
  }

  measure('first100', (_) {
    final rows = db.getWordsLite(bookId, limit: 100);
    expect(rows.map((w) => w.id), first.map((w) => w.id));
  });
  measure('last100Offset49900', (_) {
    final rows = db.getWordsLite(bookId, limit: 100, offset: 49900);
    expect(rows.map((w) => w.id), last.map((w) => w.id));
  });
  // Short substrings (e.g. "ze") can match >100 earlier rows; choose longer
  // terms so identity assertions respect the production result window.
  final hitEntries = last.where((entry) => entry.word.length >= 5).toList();
  expect(hitEntries.length, greaterThanOrEqualTo(30));
  measure('wordHit', (i) {
    final entry = hitEntries[i];
    final rows = db.searchWordsLite(bookId, query: entry.word, mode: 'word');
    expect(rows.any((w) => w.id == entry.id), isTrue);
  });
  for (final mode in ['word', 'meaning', 'fuzzy', 'all']) {
    measure('${mode}Miss', (_) {
      expect(db.searchWordsLite(bookId, query: '龘龘龘龘龘龘', mode: mode), isEmpty);
    });
  }
  measure('hydrateDistinctEntries', (i) {
    final hydrated = db.hydrateWordEntry(last[i]);
    expect(hydrated?.id, last[i].id);
    expect(hydrated?.word, last[i].word);
  });
  return {
    'context':
        'Same connection after import; warm caches, 5 warmup + 25 samples; includes result assertions. Hit/hydration use distinct entries.',
    'samples': samples,
  };
}
