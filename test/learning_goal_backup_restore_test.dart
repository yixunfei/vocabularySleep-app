import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/learning_goal.dart';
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
  late AppState state;
  late FlutterSecureStoragePlatform originalSecureStorage;

  LearningGoal goal(int count) => LearningGoal(
    targetWordCount: count,
    createdAt: DateTime(2026, 1, 1),
    deadline: DateTime(2027, 1, 1),
  );

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('goal-backup-');
    originalSecureStorage = FlutterSecureStoragePlatform.instance;
    FlutterSecureStorage.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => temp.path);
    AppLogService.instance.resetForTest();
    database = AppDatabaseService(WordbookImportService());
    await database.init();
    final settings = SettingsService(database);
    state = AppState(
      database: database,
      settings: settings,
      playback: TrackingPlaybackService(),
      ambient: StubAmbientService(),
      asr: StubAsrService(),
      focusService: StubFocusService(database, settings: settings),
    );
    await state.init();
  });

  tearDown(() async {
    await state.closePracticePersistence();
    state.dispose();
    database.dispose();
    await AppLogService.instance.flushForTest();
    AppLogService.instance.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    FlutterSecureStoragePlatform.instance = originalSecureStorage;
    await temp.delete(recursive: true);
  });

  test(
    'restoring a backup refreshes a previously loaded learning goal',
    () async {
      state.saveLearningGoal(goal(7));
      final backupPath = await database.createSafetyBackup(
        reason: 'goal_restore',
      );
      state.saveLearningGoal(goal(12));
      expect(state.learningGoal?.targetWordCount, 12);

      final backup = (await state.listDatabaseBackups()).singleWhere(
        (b) => b.path == backupPath,
      );
      expect(
        await state.restoreDatabaseBackup(backup),
        isTrue,
        reason: state.error,
      );
      expect(state.learningGoal?.targetWordCount, 7);
      expect(SettingsService(database).loadLearningGoal()?.targetWordCount, 7);
    },
  );

  test('restoring a backup without a goal clears the cached goal', () async {
    final backupPath = await database.createSafetyBackup(reason: 'goal_absent');
    state.saveLearningGoal(goal(12));
    expect(state.learningGoal?.targetWordCount, 12);

    final backup = (await state.listDatabaseBackups()).singleWhere(
      (b) => b.path == backupPath,
    );
    expect(
      await state.restoreDatabaseBackup(backup),
      isTrue,
      reason: state.error,
    );
    expect(state.learningGoal, isNull);
    expect(SettingsService(database).loadLearningGoal(), isNull);
  });
}
