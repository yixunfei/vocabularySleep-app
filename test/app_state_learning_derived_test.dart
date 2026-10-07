import 'package:flutter_test/flutter_test.dart';

import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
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
  final Map<int, WordMemoryProgress> _progressByWordId =
      <int, WordMemoryProgress>{};

  String? getSetting(String key) => _settings[key];

  void setSetting(String key, String value) {
    _settings[key] = value;
  }

  Map<int, WordMemoryProgress> getWordMemoryProgressByWordIds(
    Iterable<int> wordIds,
  ) {
    final output = <int, WordMemoryProgress>{};
    for (final wordId in wordIds) {
      final progress = _progressByWordId[wordId];
      if (progress != null) {
        output[wordId] = progress;
      }
    }
    return output;
  }

  void upsertWordMemoryProgress(WordMemoryProgress progress) {
    _progressByWordId[progress.wordId] = progress;
  }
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
  ) {
    return _database.getWordMemoryProgressByWordIds(wordIds);
  }

  @override
  void upsertWordMemoryProgress(WordMemoryProgress progress) {
    _database.upsertWordMemoryProgress(progress);
  }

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

WordEntry _word(String value, {int? id}) {
  return WordEntry(
    id: id,
    wordbookId: 1,
    word: value,
    fields: const <WordFieldItem>[],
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

  group('learningProgressReport (read-only derived)', () {
    test('empty state yields empty report without throwing', () {
      final state = _buildState(_MemoryDatabaseService());

      final report = state.learningProgressReport;

      expect(report.currentStreakDays, 0);
      expect(report.laneDistribution.trackedCount, 0);
      expect(report.reviewedToday, 0);
      expect(report.dueNext7Days.length, 7);
    });

    test('reflects tracked progress in lane distribution', () {
      final database = _MemoryDatabaseService();
      final state = _buildState(database);

      state.recordPracticeAnswer(
        entry: _word('alpha', id: 1),
        remembered: true,
        sessionTitle: 's',
      );
      state.recordPracticeAnswer(
        entry: _word('bravo', id: 2),
        remembered: false,
        sessionTitle: 's',
      );

      final report = state.learningProgressReport;
      // 两个词都已跟踪：一个 learning（答对一次），一个 learning（答错）。
      expect(report.laneDistribution.trackedCount, 2);
      expect(report.laneDistribution.newCount, 0);
    });

    test('counts today sessions toward reviewedToday and streak', () {
      final database = _MemoryDatabaseService();
      final state = _buildState(database);

      state.recordPracticeSession(
        title: 'Morning',
        total: 5,
        remembered: 4,
        rememberedWords: const <String>[],
        weakWords: const <String>[],
      );

      final report = state.learningProgressReport;
      expect(report.reviewedToday, 5);
      expect(report.currentStreakDays, greaterThanOrEqualTo(1));
    });
  });

  group('learningDailySchedule (read-only derived)', () {
    test('empty wordbook yields empty schedule without throwing', () {
      final state = _buildState(_MemoryDatabaseService());

      final schedule = state.learningDailySchedule(newWordQuota: 10);

      expect(schedule.isEmpty, isTrue);
      expect(schedule.dueNext7Days.length, 7);
    });

    test('does not mutate existing practice getters', () {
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

      // 派生调用必须不改变既有练习 getter 的值。
      state.learningDailySchedule(newWordQuota: 10);
      state.learningProgressReport;

      expect(state.practiceTodaySessions, sessionsBefore);
      expect(state.practiceTodayReviewed, reviewedBefore);
    });
  });
}
