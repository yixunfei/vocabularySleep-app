part of 'database_service_native.dart';

extension AppDatabasePracticePersistence on AppDatabaseService {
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
