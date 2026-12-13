part of 'app_state.dart';

extension AppStateLexiconDirectory on AppState {
  LexiconDirectoryRepository? get _offlineDirectoryRepository {
    final repository = _wordbookRepository;
    return repository is LexiconDirectoryRepository
        ? repository as LexiconDirectoryRepository
        : null;
  }

  LexiconLocalDirectoryV2? get offlineLexiconDirectory =>
      _offlineDirectoryRepository?.offlineDirectory;

  Set<String> get installedDirectoryBookIds =>
      _offlineDirectoryRepository?.installedDirectoryBookIds ?? const {};

  Map<String, LexiconDirectoryInstallationV2> get installedDirectoryBooks =>
      _offlineDirectoryRepository?.installedDirectoryBooks ?? const {};

  Future<LexiconBookUpdatePreviewV2> previewDirectoryBookUpdate(
    String bookId, {
    required int wordbookId,
  }) {
    final repository = _offlineDirectoryRepository;
    if (_disposed || busy || wordbookImportActive || repository == null) {
      return Future.error(StateError('Offline directory update unavailable'));
    }
    return repository.previewDirectoryBookUpdate(
      bookId,
      wordbookId: wordbookId,
    );
  }

  Future<void> installDirectoryBook(String bookId) =>
      _withPracticeSubmissionBarrier(() async {
        final repository = _offlineDirectoryRepository;
        if (_disposed ||
            busy ||
            wordbookImportActive ||
            repository == null ||
            repository.offlineDirectory == null) {
          throw StateError('Offline directory install unavailable');
        }
        _setBusy(true, messageKey: 'processing');
        try {
          await repository.installDirectoryBook(bookId);
          if (!_disposed) {
            await _reloadWordbooks(keepCurrentSelection: true);
          }
        } catch (error, stackTrace) {
          _log.e(
            'app_state',
            'offline directory install failed',
            error: error,
            stackTrace: stackTrace,
            data: {'bookId': bookId},
          );
          rethrow;
        } finally {
          if (!_disposed) _setBusy(false);
        }
      });
}
