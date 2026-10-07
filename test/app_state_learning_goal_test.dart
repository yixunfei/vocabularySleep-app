import 'package:flutter_test/flutter_test.dart';

import 'package:vocabulary_sleep_app/src/models/learning_goal.dart';
import 'package:vocabulary_sleep_app/src/models/word_memory_progress.dart';
import 'package:vocabulary_sleep_app/src/repositories/practice_repository.dart';
import 'package:vocabulary_sleep_app/src/repositories/settings_store_repository.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_import_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'test_support/app_state_test_doubles.dart';

class _MemoryDatabaseService extends AppDatabaseService {
  _MemoryDatabaseService() : super(WordbookImportService());

  final Map<String, String> _settings = <String, String>{};

  String? getSetting(String key) => _settings[key];

  void setSetting(String key, String value) {
    _settings[key] = value;
  }

  Map<int, WordMemoryProgress> getWordMemoryProgressByWordIds(
    Iterable<int> wordIds,
  ) => <int, WordMemoryProgress>{};

  void upsertWordMemoryProgress(WordMemoryProgress progress) {}
}

class _MapSettingsStoreRepository implements SettingsStoreRepository {
  const _MapSettingsStoreRepository(this._values);

  final Map<String, String> _values;

  @override
  String? getSetting(String key) => _values[key];

  @override
  void setSetting(String key, String value) {
    _values[key] = value;
  }
}

class _MemoryPracticeRepository implements PracticeRepository {
  _MemoryPracticeRepository(this._database);

  final _MemoryDatabaseService _database;

  @override
  Map<int, WordMemoryProgress> getWordMemoryProgressByWordIds(
    Iterable<int> wordIds,
  ) => _database.getWordMemoryProgressByWordIds(wordIds);

  @override
  void upsertWordMemoryProgress(WordMemoryProgress progress) {}

  @override
  void insertWordMemoryEvent({
    required int wordId,
    required String eventKind,
    required int quality,
    List<String> weakReasonIds = const <String>[],
    String? sessionTitle,
    DateTime? createdAt,
  }) {}

  @override
  Future<String> writeTextExport({
    required String contents,
    required String defaultFileStem,
    required String extension,
    String? directoryPath,
    String? fileName,
  }) async => '';
}

LearningGoal _goal({int target = 600}) {
  return LearningGoal(
    targetWordCount: target,
    deadline: DateTime(2026, 12, 31),
    createdAt: DateTime(2026, 10, 1),
    dailyNewQuota: 20,
    dailyReviewLimit: 100,
    scopeWordbookId: 7,
  );
}

AppState _buildState(_MemoryDatabaseService database) {
  final settings = SettingsService.fromRepository(
    _MapSettingsStoreRepository(database._settings),
  );
  return AppState(
    database: database,
    settings: settings,
    playback: TrackingPlaybackService(),
    ambient: StubAmbientService(),
    asr: StubAsrService(),
    focusService: StubFocusService(database, settings: settings),
    practiceRepository: _MemoryPracticeRepository(database),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('learningGoal is null when nothing saved', () {
    final state = _buildState(_MemoryDatabaseService());
    expect(state.learningGoal, isNull);
  });

  test('saveLearningGoal persists and round-trips', () {
    final database = _MemoryDatabaseService();
    final state = _buildState(database);
    final goal = _goal();

    state.saveLearningGoal(goal);

    final restored = state.learningGoal;
    expect(restored, isNotNull);
    expect(restored!.targetWordCount, 600);
    expect(restored.dailyNewQuota, 20);
    expect(restored.dailyReviewLimit, 100);
    expect(restored.scopeWordbookId, 7);
    expect(restored.deadline, DateTime(2026, 12, 31));
  });

  test('learningGoal survives a new AppState on the same store', () {
    final database = _MemoryDatabaseService();
    final first = _buildState(database);
    first.saveLearningGoal(_goal(target: 300));

    // 模拟重启：同一 settings store，新建 AppState。
    final second = _buildState(database);
    final restored = second.learningGoal;

    expect(restored, isNotNull);
    expect(restored!.targetWordCount, 300);
  });

  test('clearLearningGoal removes the goal', () {
    final database = _MemoryDatabaseService();
    final state = _buildState(database);

    state.saveLearningGoal(_goal());
    expect(state.learningGoal, isNotNull);

    state.clearLearningGoal();
    expect(state.learningGoal, isNull);

    final afterRestart = _buildState(database);
    expect(afterRestart.learningGoal, isNull);
  });

  test('corrupted stored json falls back to null without throwing', () {
    final database = _MemoryDatabaseService();
    database.setSetting(SettingsService.learningGoalKey, '{not valid json');

    final state = _buildState(database);
    expect(state.learningGoal, isNull);
  });

  test('saving goal does not change practice counters', () {
    final database = _MemoryDatabaseService();
    final state = _buildState(database);

    state.recordPracticeSession(
      title: 'Morning',
      total: 5,
      remembered: 4,
      rememberedWords: const <String>[],
      weakWords: const <String>[],
    );
    final sessionsBefore = state.practiceTodaySessions;
    final reviewedBefore = state.practiceTodayReviewed;

    state.saveLearningGoal(_goal());
    state.clearLearningGoal();

    expect(state.practiceTodaySessions, sessionsBefore);
    expect(state.practiceTodayReviewed, reviewedBefore);
  });
}
