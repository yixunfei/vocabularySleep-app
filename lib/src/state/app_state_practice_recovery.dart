part of 'app_state.dart';

extension _AppStatePracticeRecovery on AppState {
  Future<void> _registerRecoveryContext(
    PracticeSessionWriter writer,
    PracticeRecoveryContext context,
    Map<String, Object?> view,
  ) async {
    // Keep only the current definition; don't resend the entire queue per answer.
    if (identical(_registeredRecoveryContext, context)) return;
    await writer.registerRecovery(context, view);
    _registeredRecoveryContext = context;
  }

  Future<T> _withRecoveryWriter<T>(
    Future<T> Function(PracticeSessionWriter) action,
  ) => _withPracticeSubmissionBarrier(() async {
    if (_disposed ||
        _busy ||
        lexiconMaintenanceActive ||
        wordbookImportActive) {
      throw StateError('Practice recovery unavailable during maintenance');
    }
    if (!_supportsAtomicPracticePersistence ||
        _practiceRepository is! DatabasePracticeRepository) {
      throw UnsupportedError('Durable practice requires native atomic storage');
    }
    _flushLegacyPracticeBeforeCommit();
    PracticeSessionWriter? writer;
    try {
      writer = await _acquirePracticeWriter();
      return await action(writer);
    } finally {
      await writer?.release();
    }
  });
}
