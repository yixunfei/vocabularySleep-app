import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_import_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'test_support/app_state_test_doubles.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory temp;
  late AppDatabaseService database;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('practice-atomic-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => temp.path);
    AppLogService.instance.resetForTest();
    database = AppDatabaseService(WordbookImportService());
    await database.init();
    await database.importWordbook(
      sourcePath: 'custom:atomic',
      name: 'atomic',
      entries: const [
        WordEntryPayload(word: 'alpha', fields: []),
        WordEntryPayload(word: 'beta', fields: []),
      ],
    );
  });
  tearDown(() async {
    database.dispose();
    await AppLogService.instance.flushForTest();
    AppLogService.instance.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await temp.delete(recursive: true);
  });

  for (final failure in [
    'progress',
    'word_memory_events',
    'rememberedWords',
    'practiceDashboard',
  ]) {
    test('real AppState flush rolls back $failure and retries entire batch', () {
      final settings = SettingsService(database);
      final state = AppState(
        database: database,
        settings: settings,
        playback: TrackingPlaybackService(),
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(database, settings: settings),
      );
      final book = database.getWordbooks().firstWhere(
        (b) => b.path == 'custom:atomic',
      );
      final words = database.getWords(book.id);
      final sql = sqlite3.open(database.dbPath);
      try {
        final beforeDashboard = database.getSetting('practiceDashboard');
        final beforeRemembered = database.getSetting('rememberedWords');
        state.recordPracticeAnswer(entry: words.first, remembered: true);
        state.recordPracticeAnswer(entry: words.last, remembered: false);
        expect(database.getSetting('rememberedWords'), beforeRemembered);
        final table = failure == 'progress' || failure == 'word_memory_events'
            ? failure
            : 'settings';
        final condition = table == 'settings'
            ? "WHEN NEW.key = '$failure'"
            : '';
        sql.execute(
          "CREATE TRIGGER fail_flush BEFORE INSERT ON $table $condition BEGIN SELECT RAISE(ABORT, 'injected'); END",
        );
        state.flushPendingPersistence();
        expect(sql.select('SELECT * FROM progress'), isEmpty);
        expect(sql.select('SELECT * FROM word_memory_events'), isEmpty);
        expect(database.getSetting('practiceDashboard'), beforeDashboard);
        expect(database.getSetting('rememberedWords'), beforeRemembered);
        sql.execute('DROP TRIGGER fail_flush');
        state.flushPendingPersistence();
        expect(sql.select('SELECT * FROM progress'), hasLength(2));
        expect(sql.select('SELECT * FROM word_memory_events'), hasLength(2));
        expect(settings.loadPracticeDashboard().totalReviewed, 2);
        expect(
          settings.loadRememberedWords(),
          contains(words.first.collectionReferenceKey.toLowerCase()),
        );
        state.flushPendingPersistence();
        expect(sql.select('SELECT * FROM word_memory_events'), hasLength(2));
      } finally {
        sql.execute('DROP TRIGGER IF EXISTS fail_flush');
        state.dispose();
        sql.dispose();
      }
    });
  }

  test(
    'invalid or unrelated backups leave the current database usable',
    () async {
      database.setSetting('sentinel', 'preserved');
      final corrupt = File('${temp.path}/corrupt.db')
        ..writeAsStringSync('broken');
      await expectLater(
        database.restoreSafetyBackup(corrupt.path),
        throwsA(isA<SqliteException>()),
      );
      final unrelated = sqlite3.open('${temp.path}/unrelated.db')
        ..execute('CREATE TABLE other(id)');
      unrelated.dispose();
      await expectLater(
        database.restoreSafetyBackup('${temp.path}/unrelated.db'),
        throwsFormatException,
      );
      await expectLater(
        database.restoreSafetyBackup(database.dbPath),
        throwsArgumentError,
      );
      expect(database.getSetting('sentinel'), 'preserved');
      database.setSetting('stillWritable', 'yes');
      expect(database.getSetting('stillWritable'), 'yes');
    },
  );

  test(
    'replacement preparation failure restores the previous database',
    () async {
      database.setSetting('sentinel', 'current');
      final backup = await database.createSafetyBackup(reason: 'bad_schema');
      final source = sqlite3.open(backup);
      source.execute('DROP TABLE wordbooks');
      source.execute('CREATE TABLE wordbooks(unexpected TEXT)');
      source.dispose();
      await expectLater(database.restoreSafetyBackup(backup), throwsStateError);
      expect(database.getSetting('sentinel'), 'current');
      database.setSetting('afterFailure', 'writable');
      expect(database.getSetting('afterFailure'), 'writable');
    },
  );

  test(
    'busy checkpoint refuses restore without closing or replacing current data',
    () async {
      database.setSetting('sentinel', 'before');
      final backup = await database.createSafetyBackup(reason: 'busy');
      final reader = sqlite3.open(database.dbPath);
      try {
        reader.execute('BEGIN');
        reader.select("SELECT value FROM settings WHERE key='sentinel'");
        database.setSetting('sentinel', 'after');
        await expectLater(
          database.restoreSafetyBackup(backup),
          throwsStateError,
        );
        expect(database.getSetting('sentinel'), 'after');
        database.setSetting('stillWritable', 'yes');
        expect(database.getSetting('stillWritable'), 'yes');
      } finally {
        reader.execute('ROLLBACK');
        reader.dispose();
      }
    },
  );

  test('saved answer projections survive database reconstruction', () async {
    final settings = SettingsService(database);
    final state = AppState(
      database: database,
      settings: settings,
      playback: TrackingPlaybackService(),
      ambient: StubAmbientService(),
      asr: StubAsrService(),
      focusService: StubFocusService(database, settings: settings),
    );
    final book = database.getWordbooks().firstWhere(
      (b) => b.path == 'custom:atomic',
    );
    final word = database.getWords(book.id).first;
    state.recordPracticeAnswer(entry: word, remembered: true);
    state.flushPendingPersistence();
    state.dispose();
    database.dispose();
    database = AppDatabaseService(WordbookImportService());
    await database.init();
    final restored = SettingsService(database);
    expect(restored.loadPracticeDashboard().totalReviewed, 1);
    expect(
      restored.loadRememberedWords(),
      contains(word.collectionReferenceKey.toLowerCase()),
    );
    expect(
      database.getWordMemoryProgressByWordIds([word.id!])[word.id]!.timesPlayed,
      1,
    );
    final sql = sqlite3.open(database.dbPath);
    try {
      expect(sql.select('SELECT * FROM word_memory_events'), hasLength(1));
    } finally {
      sql.dispose();
    }
  });

  test(
    'backup restoration preserves snapshot and accepts a WAL source',
    () async {
      database.setSetting('sentinel', 'snapshot');
      final backup = await database.createSafetyBackup(reason: 'atomic_test');
      final source = sqlite3.open(backup);
      try {
        source.execute('PRAGMA journal_mode=WAL');
        source.execute(
          "UPDATE settings SET value='wal-value' WHERE key='sentinel'",
        );
        database.setSetting('sentinel', 'current');
        await database.restoreSafetyBackup(backup);
        expect(database.getSetting('sentinel'), 'wal-value');
        database.setSetting('afterRestore', 'writable');
        expect(database.getSetting('afterRestore'), 'writable');
      } finally {
        source.dispose();
      }
    },
  );
}
