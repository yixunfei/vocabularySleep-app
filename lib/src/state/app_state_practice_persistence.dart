part of 'app_state.dart';

extension _AppStatePracticePersistence on AppState {
  bool get _supportsAtomicPracticePersistence {
    final repository = _practiceRepository;
    return repository is AtomicPracticePersistence &&
        (repository as AtomicPracticePersistence)
            .supportsAtomicPracticePersistence;
  }

  void _persistAtomicPracticeBatch(AtomicPracticePersistence repository) {
    final watch = Stopwatch()..start();
    final progress = _pendingPracticeProgressByWordId.values.toList(
      growable: false,
    );
    final events = _pendingPracticeMemoryEvents.toList(growable: false);
    repository.persistPracticeBatch(
      PracticePersistenceBatch(
        dashboard: _practiceDashboardSnapshot(),
        rememberedWords: _rememberedWords,
        progress: progress,
        events: events
            .map(
              (event) => PracticeMemoryEventWrite(
                wordId: event.wordId,
                eventKind: event.eventKind,
                quality: event.quality,
                weakReasonIds: event.weakReasonIds,
                sessionTitle: event.sessionTitle,
                createdAt: event.createdAt,
              ),
            )
            .toList(growable: false),
      ),
    );
    // A failed transaction leaves both queues intact for retry.
    for (final item in progress) {
      if (identical(_pendingPracticeProgressByWordId[item.wordId], item)) {
        _pendingPracticeProgressByWordId.remove(item.wordId);
      }
    }
    for (final event in events) {
      if (_pendingPracticeMemoryEvents.isNotEmpty &&
          identical(_pendingPracticeMemoryEvents.first, event)) {
        _pendingPracticeMemoryEvents.removeFirst();
      } else {
        _pendingPracticeMemoryEvents.remove(event);
      }
    }
    _practiceAnswerPersistTimer?.cancel();
    _practiceAnswerPersistTimer = null;
    _practiceDashboardPersistTimer?.cancel();
    _practiceDashboardPersistTimer = null;
    _practiceDashboardPersistPending = false;
    if (watch.elapsedMilliseconds >= _practiceAnswerWriteWarnThresholdMs) {
      _log.w(
        'practice',
        'atomic practice batch persist slow',
        data: {
          'elapsedMs': watch.elapsedMilliseconds,
          'progressUpdates': progress.length,
          'events': events.length,
        },
      );
    }
  }
}
