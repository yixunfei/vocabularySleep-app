import '../models/practice_persistence_batch.dart';
import '../models/practice_session_record.dart';
import '../models/learning_activity_summary.dart';
import '../models/word_memory_progress.dart';
import '../services/database_service.dart';

abstract class PracticeRepository {
  Map<int, WordMemoryProgress> getWordMemoryProgressByWordIds(
    Iterable<int> wordIds,
  );

  void upsertWordMemoryProgress(WordMemoryProgress progress);

  void insertWordMemoryEvent({
    required int wordId,
    required String eventKind,
    required int quality,
    List<String> weakReasonIds,
    String? sessionTitle,
    DateTime? createdAt,
  });

  Future<String> writeTextExport({
    required String contents,
    required String defaultFileStem,
    required String extension,
    String? directoryPath,
    String? fileName,
  });
}

/// Optional capability for stores that can commit all runtime projections together.
abstract interface class AtomicPracticePersistence {
  bool get supportsAtomicPracticePersistence;
  void persistPracticeBatch(PracticePersistenceBatch batch);
}

class DatabasePracticeRepository
    implements PracticeRepository, AtomicPracticePersistence {
  DatabasePracticeRepository(this._database);

  final AppDatabaseService _database;
  String get databasePath => _database.dbPath;
  List<Map<String, Object?>> recentMemoryEvents(int wordId) =>
      _database.getWordMemoryEvents(wordId, limit: 50);
  Map<int, int> learningTodayAnswerCounts(int wordbookId, DateTime now) =>
      _database.learningTodayAnswerCounts(wordbookId, now);
  LearningActivitySummary? learningActivitySummary(
    DateTime now,
    Iterable<PracticeSessionRecord> history,
  ) {
    final completedDays = <String, int>{};
    for (final record in history) {
      if (record.total <= 0) continue;
      final at = record.practicedAt;
      final key =
          '${at.year}-'
          '${at.month.toString().padLeft(2, '0')}-'
          '${at.day.toString().padLeft(2, '0')}';
      completedDays.update(
        key,
        (count) => count + record.total,
        ifAbsent: () => record.total,
      );
    }
    return _database.learningActivitySummary(now, completedDays);
  }

  void recoverIdlePracticeOwnership() =>
      _database.recoverIdlePracticeOwnership();
  bool get hasPendingPracticeTasks => _database.hasPendingPracticeTasks;

  @override
  bool get supportsAtomicPracticePersistence =>
      _database.supportsAtomicPracticePersistence;

  @override
  void persistPracticeBatch(PracticePersistenceBatch batch) =>
      _database.persistPracticeBatch(batch);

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
  }) {
    _database.insertWordMemoryEvent(
      wordId: wordId,
      eventKind: eventKind,
      quality: quality,
      weakReasonIds: weakReasonIds,
      sessionTitle: sessionTitle,
      createdAt: createdAt,
    );
  }

  @override
  Future<String> writeTextExport({
    required String contents,
    required String defaultFileStem,
    required String extension,
    String? directoryPath,
    String? fileName,
  }) {
    return _database.writeTextExport(
      contents: contents,
      defaultFileStem: defaultFileStem,
      extension: extension,
      directoryPath: directoryPath,
      fileName: fileName,
    );
  }
}
