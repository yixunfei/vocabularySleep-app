part of 'app_state.dart';

extension AppStateLexiconExport on AppState {
  bool canImportLexiconCollection(int id) {
    final repository = _wordbookRepository;
    return !_disposed &&
        repository is LexiconCollectionImportRepository &&
        (repository as LexiconCollectionImportRepository).canImportCollection(
          id,
        );
  }

  Future<LexiconCollectionImportV2> importLexiconCollection(
    int id,
    String directory, {
    LexiconCollectionImportV2? confirmedPreview,
  }) async {
    Future<LexiconCollectionImportV2> run() async {
      final repository = _wordbookRepository;
      if (!canImportLexiconCollection(id) || busy || wordbookImportActive) {
        throw StateError('Collection import unavailable during maintenance');
      }
      final result = await (repository as LexiconCollectionImportRepository)
          .importCollection(id, directory, confirmedPreview: confirmedPreview);
      if (confirmedPreview != null && !_disposed) {
        await _reloadWordbooks(keepCurrentSelection: true);
        if (!_disposed) _notifyStateChanged();
      }
      return result;
    }

    if (confirmedPreview == null) return run();
    final result = await _withPracticeSubmissionBarrier(run);
    // The collection sync waits for the submission barrier to clear.
    if (!_disposed) await _syncSpecialWordbooks();
    return result;
  }

  Future<LexiconWordbookExportV2> exportLexiconBook(
    int wordbookId,
    String outputRoot,
  ) {
    final repository = _wordbookRepository;
    if (_disposed || repository is! LexiconExportRepository) {
      throw UnsupportedError('Canonical export unavailable');
    }
    // Content-only export owns a read snapshot; it need not block practice
    // submissions or edits for the entire duration of writing a large book.
    return (repository as LexiconExportRepository).exportCanonicalBook(
      wordbookId,
      outputRoot,
    );
  }
}
