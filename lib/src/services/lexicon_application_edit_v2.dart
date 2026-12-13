part of 'lexicon_application_catalog_v2.dart';

extension LexiconApplicationEditV2 on LexiconApplicationCatalogV2 {
  Future<LexiconEditDraftV2> loadEditDraft(WordEntry summary) =>
      _enqueueRead(() async {
        final row = _editBinding(summary);
        final selected = _selectionForWord(summary.id!, row);
        final reader = await _reader(selected);
        final upstream = await reader.detail(
          row['entry_id'] as String,
          revision: row['revision'] as String,
        );
        if (upstream == null || _closed) {
          throw StateError('Edit content unavailable');
        }
        if (!_db.autocommit) throw StateError('Draft requires idle connection');
        _db.execute('BEGIN');
        try {
          if (!mapEquals(row, _editBinding(summary))) {
            throw StateError('Edit binding changed');
          }
          final active = _selectionForWord(summary.id!, row);
          if (active.packageId != selected.packageId ||
              active.generation != selected.generation) {
            throw StateError('Edit package changed during draft read');
          }
          final view = _userStore.resolve(summary.entryUid!, upstream);
          final overlays = _db.select(
            'SELECT ops_json FROM v2_overlays WHERE study_id=?',
            [summary.entryUid],
          );
          final draft = LexiconEditDraftV2(
            summary: summary,
            upstream: upstream,
            current: view.resolution.entry,
            overlayVersion: view.overlayVersion,
            conflicts: view.resolution.conflicts,
            operations: overlays.isEmpty
                ? const []
                : [
                    for (final op
                        in jsonDecode(overlays.single['ops_json'] as String)
                            as List)
                      LexiconOverlayOp.fromJson(
                        Map<String, Object?>.from(op as Map),
                      ),
                  ],
          );
          _db.execute('COMMIT');
          return draft;
        } catch (_) {
          if (!_db.autocommit) _db.execute('ROLLBACK');
          rethrow;
        }
      });

  /// Replaces the explicit overlay operation set, never inferred from a lossy
  /// WordEntry presentation. Returns the current version on an old-event replay.
  Future<int> saveOverlay({
    required WordEntry summary,
    required String expectedContentRevision,
    required int expectedOverlayVersion,
    required List<LexiconOverlayOp> operations,
    required String eventId,
    List<LexiconLocalMediaDraftV2> localMedia = const [],
  }) {
    final captured = List<LexiconOverlayOp>.unmodifiable(operations);
    final attachments = List<LexiconLocalMediaDraftV2>.unmodifiable(localMedia);
    return _enqueueRead(() async {
      final row = _editBinding(summary);
      if (row['revision'] != expectedContentRevision) {
        throw StateError('Edit content revision changed');
      }
      final selected = _selectionForWord(summary.id!, row);
      final reader = await _reader(selected);
      final base = await reader.detail(
        row['entry_id'] as String,
        revision: expectedContentRevision,
      );
      if (base == null || _closed) throw StateError('Edit content unavailable');
      final media = await _frozenMedia.prepareLocalMedia(attachments);
      var transactionStarted = false;
      try {
        if (_closed || !_db.autocommit) {
          throw StateError('Edit requires idle connection');
        }
        _db.execute('BEGIN IMMEDIATE');
        transactionStarted = true;
        final current = _editBinding(summary);
        if (!mapEquals(row, current)) throw StateError('Edit binding changed');
        final active = _selectionForWord(summary.id!, row);
        if (active.packageId != selected.packageId ||
            active.generation != selected.generation) {
          throw StateError('Edit package changed during content read');
        }
        final studyId = row['study_id'] as String;
        _userStore.saveOverlay(
          studyId: studyId,
          base: base,
          operations: captured,
          expectedVersion: expectedOverlayVersion,
          eventId: eventId,
        );
        final view = _userStore.resolve(studyId, base);
        media.register(view.resolution.entry);
        final binding = LexiconStudyBindingV2.fromJson({
          for (final key in [
            'local_id',
            'study_id',
            'book_id',
            'book_item_id',
            'entry_id',
            'legacy_word_id',
          ])
            key: row[key],
        });
        final word = LexiconWordProjectionV2.fromView(
          view: view,
          binding: binding,
          wordbookId: summary.wordbookId,
          ordinal: row['sort_index'] as int,
          glossLanguage: row['gloss_language'] as String,
          packageId: selected.packageId,
          fieldLabel: (_) => '',
        ).word;
        _publishEditedSummary(word);
        _db.execute('COMMIT');
        media.committed();
        return view.overlayVersion;
      } catch (_) {
        if (transactionStarted && !_db.autocommit) {
          media.discardUncommittedObjects();
          _db.execute('ROLLBACK');
        }
        rethrow;
      } finally {
        await media.dispose();
      }
    });
  }

  Map<String, Object?> _editBinding(WordEntry summary) {
    final rows = _db.select(
      '''SELECT s.*,r.package_id,r.revision,
      w.sort_index,b.gloss_language FROM v2_app_word_refs r
      JOIN v2_study_items s ON s.study_id=r.study_id
      JOIN words w ON w.id=r.word_id
      JOIN v2_app_books b ON b.wordbook_id=w.wordbook_id
      WHERE w.id=? AND w.wordbook_id=? AND s.study_id=?''',
      [summary.id, summary.wordbookId, summary.entryUid],
    );
    if (rows.length != 1) throw StateError('Edit study identity mismatch');
    return Map<String, Object?>.from(rows.single);
  }

  void _publishEditedSummary(WordEntry word) {
    // BEGIN IMMEDIATE excludes other writers. DDL is transactional; any failure
    // restores the guard and all overlay/event changes. No awaits in this scope.
    _db.execute('DROP TRIGGER v2_app_guard_words_update');
    _writeCanonicalSummary(
      _db,
      word,
      storeReference: !usesLexiconProjectedReferences(_db),
    );
    _db.execute(_wordUpdateGuardSql);
  }
}

// Caller owns the write transaction and temporarily disables the update guard.
void _writeCanonicalSummary(
  Database db,
  WordEntry word, {
  required bool storeReference,
}) {
  final details = word.searchDetailsText;
  db.execute(
    '''UPDATE words SET word=?,meaning=?,primary_gloss=?,
      search_word=?,search_meaning=?,search_details=?,search_word_compact=?,
      search_details_compact=?,source_payload_json=?,sort_index=? WHERE id=? AND entry_uid=?''',
    [
      word.word,
      word.displayMeaning,
      word.primaryGloss,
      search_text.normalizeSearchText(word.word),
      search_text.normalizeSearchText(word.searchMeaningText),
      search_text.normalizeSearchText(details),
      search_text.normalizeFuzzyCompactText(word.word),
      search_text.normalizeFuzzyCompactText(details),
      storeReference ? word.sourcePayloadJson : null,
      word.sortIndex,
      word.id,
      word.entryUid,
    ],
  );
  if (db.updatedRows != 1) throw StateError('Edit projection disappeared');
}
