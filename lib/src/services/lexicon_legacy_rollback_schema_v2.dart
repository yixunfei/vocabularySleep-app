part of 'lexicon_legacy_rollback_v2.dart';

// Only these explicitly owned runtime objects are removed. Unknown tables are
// preserved, including those whose names happen to start with v2_.
const _rollbackTables = {
  'v2_content_meta',
  'v2_content_packages',
  'v2_active_content',
  'v2_user_meta',
  'v2_study_items',
  'v2_overlays',
  'v2_mutations',
  'v2_app_catalog_meta',
  'v2_app_books',
  'v2_app_word_refs',
  'v2_app_import_jobs',
  'v2_app_import_rows',
  'v2_app_retired_words',
  'v2_app_updates',
  'v2_collection_meta',
  'v2_collection_members',
  'v2_shadow_content_meta',
  'v2_shadow_content_rows',
  'v2_shadow_adoption_meta',
  'v2_shadow_adoption_books',
  'v2_frozen_media',
  'v2_local_media',
  'v2_practice_content_items',
};
const _rollbackTriggers = {
  'v2_app_guard_words_update',
  'v2_app_guard_words_delete',
  'v2_app_guard_fields_insert',
};
const _rollbackFields = {
  'word_fields',
  'word_field_styles',
  'word_field_tags',
  'word_field_media',
};
String _rq(String name) => '"${name.replaceAll('"', '""')}"';

List<Row> _rollbackPreflight(Database legacy, Database current) {
  assertCompletedLexiconAdoption(current);
  final names = current
      .select("SELECT name FROM sqlite_master WHERE type='table'")
      .map((r) => r['name'])
      .toSet();
  if (!names.containsAll({
        'v2_shadow_adoption_meta',
        'v2_shadow_content_rows',
        'v2_app_books',
        'v2_app_word_refs',
        'v2_study_items',
        'v2_content_meta',
      }) ||
      names.contains('lexicon_rollback_meta')) {
    throw StateError(
      'Rollback requires a completed canonical adoption checkpoint',
    );
  }
  if (names.contains('practice_task_outbox')) {
    PracticeTaskOutboxReader(current).validateAll();
  }
  if ((names.contains('practice_session_recovery') &&
          current
              .select(
                "SELECT 1 FROM practice_session_recovery WHERE status IN ('active','paused') AND format_version NOT IN (2,3) LIMIT 1",
              )
              .isNotEmpty) ||
      (names.contains('practice_sessions') &&
          current.select(
            '''SELECT 1 FROM practice_sessions s WHERE cursor<total
        AND NOT EXISTS(SELECT 1 FROM practice_session_recovery r WHERE r.session_id=s.session_id
          AND (r.format_version IN (2,3) OR r.status IN ('completed','abandoned'))) LIMIT 1''',
          ).isNotEmpty) ||
      current
          .select(
            "SELECT 1 FROM v2_app_import_jobs WHERE status!='complete' LIMIT 1",
          )
          .isNotEmpty) {
    throw StateError('Unresolved session or import blocks rollback');
  }
  _checkRollbackSchemaDependencies(current);
  for (final table in _rollbackFields) {
    if (jsonEncode(
          legacy
              .select('PRAGMA table_xinfo(${_rq(table)})')
              .map((r) => r.values.toList())
              .toList(),
        ) !=
        jsonEncode(
          current
              .select('PRAGMA table_xinfo(${_rq(table)})')
              .map((r) => r.values.toList())
              .toList(),
        )) {
      throw StateError('Legacy field schema changed: $table');
    }
  }
  final rows = current.select(
    '''SELECT s.*,r.package_id,r.revision,w.wordbook_id,w.sort_index,b.gloss_language
    FROM v2_study_items s JOIN v2_app_word_refs r ON r.word_id=s.local_id AND r.study_id=s.study_id
    JOIN words w ON w.id=s.local_id JOIN v2_app_books b ON b.book_id=s.book_id AND b.wordbook_id=w.wordbook_id
    ORDER BY s.local_id''',
  );
  if (rows.length !=
          current.select('SELECT count(*) n FROM v2_study_items').single['n'] ||
      rows.length !=
          current
              .select('SELECT count(*) n FROM v2_app_word_refs')
              .single['n']) {
    throw StateError('Incomplete rollback binding inventory');
  }
  _validateRollbackLineage(legacy, current, rows);
  _validateRollbackSourceRelations(current);
  _validateRollbackPracticeSchema(current);
  _validateRollbackPracticeSessions(current);
  return rows;
}

void _checkRollbackSchemaDependencies(Database db) {
  final removed = {
    ..._rollbackTables,
    ..._rollbackTriggers,
    'v2_wordbook_scope',
  };
  for (final row in db.select(
    'SELECT type,name,tbl_name,sql FROM sqlite_master',
  )) {
    if (removed.contains(row['name']) ||
        _rollbackTables.contains(row['tbl_name'])) {
      continue;
    }
    final sql = row['sql'] as String? ?? '';
    // Conservative token matching also rejects references in quoted identifiers
    // and unknown trigger/view bodies. False positives are explicit refusals.
    if (removed.any(
      (name) => RegExp(
        '(?<![A-Za-z0-9_])${RegExp.escape(name)}(?![A-Za-z0-9_])',
        caseSensitive: false,
      ).hasMatch(sql),
    )) {
      throw StateError(
        'Unknown schema dependency on canonical state: ${row['name']}',
      );
    }
  }
}
