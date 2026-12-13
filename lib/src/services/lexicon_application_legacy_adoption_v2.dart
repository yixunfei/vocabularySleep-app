part of 'lexicon_application_catalog_v2.dart';

/// Explicit isolated migration connection only; does not open application paths.
void prepareLexiconLegacyAdoptionV2(Database db) {
  assertIsolatedApplicationConnection(db);
  LexiconUserStoreV2(db);
  _ensureApplicationCatalog(db);
}

/// Caller owns the package activation transaction. Stable migration event IDs
/// preserve the reviewed study identity instead of allocating another UUID.
void adoptLexiconLegacyWordV2({
  required Database db,
  required LexiconUserStoreV2 store,
  required LexiconStudyBindingV2 binding,
  required LexiconEntryV2 base,
  required List<LexiconOverlayOp> operations,
  required String contentSha,
  required int wordbookId,
  required int ordinal,
  required String glossLanguage,
  required LexiconContentSelectionV2 selected,
}) {
  assertIsolatedApplicationConnection(db);
  if (db.autocommit ||
      binding.localId != binding.legacyWordId ||
      binding.bookId != selected.bookId ||
      binding.entryId != base.entryId ||
      lexiconContentRevisionV2(base.data) != base.revision) {
    throw StateError(
      'Legacy adoption requires a verified binding and transaction',
    );
  }
  final old = db.select('SELECT wordbook_id FROM words WHERE id=?', [
    binding.localId,
  ]);
  if (old.length != 1 ||
      old.single['wordbook_id'] != wordbookId ||
      db.select('SELECT 1 FROM v2_app_word_refs WHERE word_id=?', [
        binding.localId,
      ]).isNotEmpty) {
    throw StateError('Legacy adoption identity already changed');
  }
  store.replay(
    LexiconMutationV2(
      0,
      'shadow-bind:${binding.studyId}',
      jsonEncode({'type': 'study.bind', 'binding': binding.toJson()}),
    ),
  );
  store.saveOverlay(
    studyId: binding.studyId,
    base: base,
    operations: operations,
    expectedVersion: 0,
    eventId: 'shadow-content:${binding.studyId}',
  );
  final view = store.resolve(binding.studyId, base);
  if (lexiconContentRevisionV2(view.resolution.entry.data) != contentSha) {
    throw StateError('Legacy adoption effective content changed');
  }
  final word = LexiconWordProjectionV2.fromView(
    view: view,
    binding: binding,
    wordbookId: wordbookId,
    ordinal: ordinal,
    glossLanguage: glossLanguage,
    packageId: selected.packageId,
    fieldLabel: (_) => '',
  ).word;
  db.execute(
    '''UPDATE words SET entry_uid=?,schema_version='pipeline.v2.0',
    entry_json=NULL,extension_json=NULL WHERE id=?''',
    [binding.studyId, binding.localId],
  );
  _writeCanonicalSummary(db, word, storeReference: true);
  db.execute('DELETE FROM word_fields WHERE word_id=?', [binding.localId]);
  db.execute('INSERT INTO v2_app_word_refs VALUES(?,?,?,?)', [
    binding.localId,
    binding.studyId,
    selected.packageId,
    base.revision,
  ]);
}

/// Checks the actual runtime projection, including the locator's overlay hash.
void verifyLexiconLegacyProjectionV2(Database db, WordEntry word) {
  final row = db.select('SELECT * FROM words WHERE id=?', [word.id]).single;
  final details = word.searchDetailsText;
  final expected = {
    'wordbook_id': word.wordbookId,
    'entry_uid': word.entryUid,
    'word': word.word,
    'meaning': word.displayMeaning,
    'primary_gloss': word.primaryGloss,
    'search_word': search_text.normalizeSearchText(word.word),
    'search_meaning': search_text.normalizeSearchText(word.searchMeaningText),
    'search_details': search_text.normalizeSearchText(details),
    'search_word_compact': search_text.normalizeFuzzyCompactText(word.word),
    'search_details_compact': search_text.normalizeFuzzyCompactText(details),
    'source_payload_json': word.sourcePayloadJson,
    'sort_index': word.sortIndex,
    'schema_version': 'pipeline.v2.0',
    'entry_json': null,
    'extension_json': null,
  };
  if (expected.entries.any((e) => row[e.key] != e.value) ||
      db.select('SELECT 1 FROM word_fields WHERE word_id=? LIMIT 1', [
        word.id,
      ]).isNotEmpty) {
    throw StateError('Migrated runtime summary or legacy fields mismatch');
  }
}
