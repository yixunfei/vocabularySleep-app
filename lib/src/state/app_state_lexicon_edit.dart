part of 'app_state.dart';

extension AppStateLexiconEdit on AppState {
  bool get supportsLexiconLocalMedia =>
      !_disposed && _wordbookRepository is LexiconLocalMediaEditRepository;

  bool usesLexiconEditor(WordEntry entry) {
    final repository = _wordbookRepository;
    if (repository is! LexiconEditRepository) return false;
    if (repository is! RevisionedWordDetails) return true;
    try {
      return (repository as RevisionedWordDetails).wordDetailsRevision(entry) !=
          null;
    } catch (_) {
      // A stale canonical identity must never fall through to legacy writes.
      return true;
    }
  }

  Future<LexiconEditDraftV2> loadLexiconEditDraft(WordEntry summary) async {
    final repository = _wordbookRepository;
    if (_disposed || repository is! LexiconEditRepository) {
      throw UnsupportedError('Canonical editing unavailable');
    }
    final draft = await (repository as LexiconEditRepository).loadEditDraft(
      summary,
    );
    if (_disposed) throw StateError('AppState disposed');
    return draft;
  }

  Future<int> saveLexiconEditDraft(
    LexiconEditDraftV2 draft,
    List<LexiconOverlayOp> operations, {
    required String eventId,
    List<LexiconLocalMediaDraftV2> media = const [],
  }) {
    final captured = List<LexiconOverlayOp>.unmodifiable(operations);
    final attachments = List<LexiconLocalMediaDraftV2>.unmodifiable(media);
    return _withPracticeSubmissionBarrier(() async {
      final repository = _wordbookRepository;
      if (_disposed ||
          _busy ||
          lexiconMaintenanceActive ||
          wordbookImportActive ||
          repository is! LexiconEditRepository) {
        throw StateError('Canonical editing unavailable during maintenance');
      }
      _flushLegacyPracticeBeforeCommit();
      try {
        if (attachments.isNotEmpty) {
          if (repository is! LexiconLocalMediaEditRepository) {
            throw StateError('Canonical media editing unavailable');
          }
          return await (repository as LexiconLocalMediaEditRepository)
              .saveEditDraftWithMedia(
                draft,
                captured,
                eventId: eventId,
                media: attachments,
              );
        }
        return await (repository as LexiconEditRepository).saveEditDraft(
          draft,
          captured,
          eventId: eventId,
        );
      } finally {
        // An unconfirmed reply can follow a committed write. Refresh even on
        // failure; caller retries the same event ID without duplicating the edit.
        if (!_disposed) {
          _clearHydratedWordCache();
          await _reloadWordbooks(keepCurrentSelection: true);
          if (!_disposed && _shouldSearchWordbookInBackground) {
            await _searchSelectedWordbookInBackground();
          }
          if (!_disposed) _notifyStateChanged();
        }
      }
    });
  }
}
