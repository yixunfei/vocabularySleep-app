part of 'lexicon_legacy_rollback_v2.dart';

LexiconStudyBindingV2 _rollbackBinding(Map row) =>
    LexiconStudyBindingV2.fromJson({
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

void _validateRollbackLineage(
  Database legacy,
  Database current,
  List<Row> rows,
) {
  _validateAdoptedRollbackInventory(legacy, current);
  final highWater =
      legacy.select(
            '''SELECT max(
    (SELECT coalesce(max(id),0) FROM words),
    (SELECT coalesce(max(seq),0) FROM sqlite_sequence WHERE name='words')) n''',
          ).single['n']
          as int;
  for (final row in rows) {
    final binding = _rollbackBinding(row);
    final id = binding.localId;
    final staged = current.select(
      'SELECT old_book_id,study_id,raw_sha FROM v2_shadow_content_rows WHERE old_word_id=?',
      [id],
    );
    final old = legacy.select('SELECT wordbook_id FROM words WHERE id=?', [id]);
    final uid = current.select('SELECT entry_uid FROM words WHERE id=?', [id]);
    if (uid.length != 1 ||
        uid.single['entry_uid'] != binding.studyId ||
        current.select('SELECT 1 FROM word_fields WHERE word_id=? LIMIT 1', [
          id,
        ]).isNotEmpty) {
      throw StateError(
        'Rollback current word identity or field state mismatch',
      );
    }
    if (binding.legacyWordId == null) {
      // The current words row already owns its allocated ID. A new binding must
      // not impersonate any old/tombstoned ID to bypass original-value checks.
      if (id <= highWater || old.isNotEmpty || staged.isNotEmpty) {
        throw StateError(
          'New rollback identity overlaps the legacy checkpoint',
        );
      }
      _validateNewRollbackBinding(current, binding);
      continue;
    }
    if (old.length != 1 ||
        staged.length != 1 ||
        old.single['wordbook_id'] != row['wordbook_id'] ||
        staged.single['old_book_id'] != row['wordbook_id'] ||
        staged.single['study_id'] != binding.studyId ||
        staged.single['raw_sha'] !=
            archiveShadowLegacyWordV2(legacy, id, (_) {})) {
      throw StateError(
        'Original rollback identity or content lineage mismatch',
      );
    }
  }
}

void _validateAdoptedRollbackInventory(Database legacy, Database current) {
  final books = current.select(
    '''SELECT b.old_book_id,b.expected,b.processed,count(s.old_word_id) actual
    FROM v2_shadow_adoption_books b LEFT JOIN v2_shadow_content_rows s ON s.old_book_id=b.old_book_id
    WHERE b.status='adopted' GROUP BY b.old_book_id''',
  );
  for (final book in books) {
    final oldCount = legacy.select(
      'SELECT count(*) n FROM words WHERE wordbook_id=?',
      [book['old_book_id']],
    ).single['n'];
    if (book['expected'] != oldCount ||
        book['actual'] != oldCount ||
        book['processed'] != oldCount) {
      throw StateError('Original adopted rollback inventory is incomplete');
    }
  }
  if (current.select('''SELECT 1 FROM v2_shadow_content_rows s
    JOIN v2_shadow_adoption_books b ON b.old_book_id=s.old_book_id AND b.status='adopted'
    WHERE NOT EXISTS(SELECT 1 FROM v2_study_items i
      JOIN v2_app_word_refs r ON r.word_id=i.local_id AND r.study_id=i.study_id
      WHERE i.local_id=s.old_word_id AND i.legacy_word_id=s.old_word_id AND i.study_id=s.study_id)
    LIMIT 1''').isNotEmpty) {
    throw StateError('An originally adopted rollback identity is missing');
  }
}

void _validateNewRollbackBinding(Database db, LexiconStudyBindingV2 binding) {
  const predicate =
      "json_extract(payload,'\$.type')='study.bind' AND "
      "(json_extract(payload,'\$.binding.local_id')=? OR json_extract(payload,'\$.binding.study_id')=?)";
  final arguments = [binding.localId, binding.studyId];
  final sizes = db.select(
    'SELECT length(CAST(payload AS BLOB)) bytes FROM v2_mutations WHERE $predicate LIMIT 2',
    arguments,
  );
  if (sizes.length != 1 || (sizes.single['bytes'] as int) > 4 * 1024 * 1024) {
    throw StateError(
      'New rollback identity requires one bounded binding event',
    );
  }
  final payload = jsonDecode(
    db
            .select(
              'SELECT payload FROM v2_mutations WHERE $predicate',
              arguments,
            )
            .single['payload']
        as String,
  );
  if (payload is! Map ||
      payload.length != 2 ||
      payload['type'] != 'study.bind' ||
      payload['binding'] is! Map ||
      jsonEncode(
            LexiconStudyBindingV2.fromJson(payload['binding'] as Map).toJson(),
          ) !=
          jsonEncode(binding.toJson())) {
    throw StateError(
      'New rollback binding event does not match current identity',
    );
  }
}
