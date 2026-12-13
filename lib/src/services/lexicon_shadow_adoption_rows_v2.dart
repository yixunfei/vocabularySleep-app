part of 'lexicon_shadow_preparation_v2.dart';

const _adoptionChangedWordColumns = {
  'entry_uid',
  'word',
  'meaning',
  'primary_gloss',
  'search_word',
  'search_meaning',
  'search_details',
  'search_word_compact',
  'search_details_compact',
  'schema_version',
  'source_payload_json',
  'sort_index',
  'extension_json',
  'entry_json',
};

void _validateAdoptionWords(Database db, Database input, Database identity) {
  if (db.select('SELECT count(*) AS n FROM words').single['n'] !=
      identity.select('SELECT count(*) AS n FROM words').single['n']) {
    throw StateError('Legacy word inventory mismatch');
  }
  final store = LexiconUserStoreV2(db);
  final books = {
    for (final book in db.select('SELECT * FROM v2_shadow_adoption_books'))
      book['old_book_id']: book,
  };
  var expectedSequence = 1;
  final statement = input.prepare(
    '''SELECT c.*,row_number() OVER(PARTITION BY w.wordbook_id ORDER BY w.sort_index,w.id) AS ordinal
    FROM v2_shadow_content_rows c JOIN words w ON w.id=c.old_word_id ORDER BY w.wordbook_id,w.sort_index,w.id''',
  );
  try {
    final cursor = statement.selectCursor();
    while (cursor.moveNext()) {
      final row = cursor.current;
      final book = books[row['old_book_id']]!;
      if ((row['ordinal'] as int) > (book['processed'] as int)) {
        if (archiveShadowLegacyWordV2(db, row['old_word_id'] as int, (_) {}) !=
            row['raw_sha']) {
          throw StateError('Retained legacy word changed');
        }
        continue;
      }
      _verifyAdoptedWord(db, identity, store, row, book, expectedSequence);
      expectedSequence += 2;
    }
  } finally {
    statement.dispose();
  }
}

void _requireAdoptionStableCells(
  List<String> original,
  List<String> actual,
  Set<String> allowed,
) {
  if (original.length != 2 ||
      actual.length != 2 ||
      original.first != actual.first) {
    throw StateError('Legacy typed row structure changed');
  }
  final columns = (jsonDecode(original.first) as Map)['columns'] as List;
  final before = jsonDecode(original[1]) as List,
      after = jsonDecode(actual[1]) as List;
  for (var i = 0; i < columns.length; i++) {
    if (!allowed.contains(columns[i]) &&
        jsonEncode(before[i]) != jsonEncode(after[i])) {
      throw StateError('Unrelated legacy cell changed');
    }
  }
}

void _verifyAdoptedWord(
  Database db,
  Database identity,
  LexiconUserStoreV2 store,
  Row row,
  Row book,
  int expectedSequence,
) {
  final original = identity
      .select(
        "SELECT payload FROM raw_records WHERE kind='word' AND owner_id=? ORDER BY ordinal LIMIT 2",
        [row['old_word_id']],
      )
      .map((r) => r['payload'] as String)
      .toList();
  final retained = <String>[];
  archiveShadowLegacyWordV2(db, row['old_word_id'] as int, (record) {
    if (retained.length < 2) retained.add(record);
  });
  _requireAdoptionStableCells(original, retained, _adoptionChangedWordColumns);
  final binding = _adoptionBinding(identity, row);
  final actual = db.select('SELECT * FROM v2_study_items WHERE local_id=?', [
    binding.localId,
  ]).single;
  if (jsonEncode(LexiconStudyBindingV2.fromJson(actual).toJson()) !=
      jsonEncode(binding.toJson())) {
    throw StateError('Adopted study identity changed');
  }
  final reference = db.select(
    'SELECT * FROM v2_app_word_refs WHERE word_id=?',
    [binding.localId],
  ).single;
  final overlay = db.select('SELECT * FROM v2_overlays WHERE study_id=?', [
    binding.studyId,
  ]).single;
  final base = _adoptionBase(row);
  if (reference['study_id'] != binding.studyId ||
      reference['package_id'] != row['package_id'] ||
      reference['revision'] != base.revision ||
      overlay['base_json'] != base.toJson() ||
      overlay['ops_json'] != row['ops_json'] ||
      overlay['version'] != 1 ||
      overlay['overlay_id'] != binding.studyId ||
      overlay['base_revision'] != base.revision) {
    throw StateError('Adopted reference or captured overlay changed');
  }
  final view = store.resolve(binding.studyId, base);
  if (lexiconContentRevisionV2(view.resolution.entry.data) !=
      row['content_sha']) {
    throw StateError('Adopted effective content mismatch');
  }
  final pinned = store.resolvePinned(
    binding.studyId,
    base,
    store.pinOverlay(binding.studyId),
  );
  if (pinned.overlayRevision != view.overlayRevision ||
      lexiconContentRevisionV2(pinned.resolution.entry.data) !=
          row['content_sha']) {
    throw StateError('Overlay revision mismatch');
  }
  final payloads = {
    'shadow-bind:${binding.studyId}': jsonEncode({
      'type': 'study.bind',
      'binding': binding.toJson(),
    }),
    'shadow-content:${binding.studyId}': _adoptionOverlayPayload(row),
  };
  for (final event in payloads.entries) {
    final mutation = db.select(
      'SELECT sequence,payload FROM v2_mutations WHERE event_id=?',
      [event.key],
    ).single;
    if (mutation['payload'] != event.value ||
        mutation['sequence'] != expectedSequence++) {
      throw StateError('Adoption mutation evidence mismatch');
    }
  }
  final word = LexiconWordProjectionV2.fromView(
    view: view,
    binding: binding,
    wordbookId: row['old_book_id'] as int,
    ordinal: row['ordinal'] as int,
    glossLanguage: book['gloss_language'] as String,
    packageId: row['package_id'] as String,
    fieldLabel: (_) => '',
  ).word;
  verifyLexiconLegacyProjectionV2(db, word);
}
