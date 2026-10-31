part of 'database_service_native.dart';

extension AppDatabasePracticePersistence on AppDatabaseService {
  void recoverIdlePracticeOwnership() =>
      recoverPracticeWriterOwnership(_db, dbPath);

  bool get hasPendingPracticeTasks =>
      _db
          .select(
            "SELECT 1 FROM sqlite_master WHERE type='table' AND name='practice_task_outbox'",
          )
          .isNotEmpty &&
      _db.select('SELECT 1 FROM practice_task_outbox LIMIT 1').isNotEmpty;

  bool get hasActivePracticeWriter =>
      _db
          .select(
            "SELECT name FROM sqlite_master WHERE type='table' AND name='practice_writer_lease'",
          )
          .isNotEmpty &&
      _db.select('SELECT 1 FROM practice_writer_lease LIMIT 1').isNotEmpty;

  T runPracticeWriterTransaction<T>(T Function() action) =>
      _runInTransaction(action);

  void persistPracticeBatch(PracticePersistenceBatch batch) {
    if (!_initialized) throw StateError('Database is not initialized');
    // Serialize before BEGIN so invalid input cannot leave an open transaction.
    final dashboard = jsonEncode(batch.dashboard.toJsonMap());
    final remembered = batch.rememberedWords.toList()..sort();
    final rememberedJson = jsonEncode(remembered);
    _runInTransaction<void>(() {
      for (final progress in batch.progress) {
        upsertWordMemoryProgress(progress);
      }
      for (final event in batch.events) {
        insertWordMemoryEvent(
          wordId: event.wordId,
          eventKind: event.eventKind,
          quality: event.quality,
          weakReasonIds: event.weakReasonIds,
          sessionTitle: event.sessionTitle,
          createdAt: event.createdAt,
        );
      }
      setSetting('rememberedWords', rememberedJson);
      setSetting('practiceDashboard', dashboard);
    });
  }
}
