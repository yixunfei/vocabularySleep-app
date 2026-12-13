import 'package:sqlite3/sqlite3.dart';

import 'wordbook_search_query.dart';

const lexiconWordbookScopeViewSql = '''
  DROP VIEW IF EXISTS v2_wordbook_scope;
  CREATE VIEW v2_wordbook_scope AS
    SELECT wordbook_id,id AS word_id FROM words
    WHERE id NOT IN (SELECT word_id FROM v2_app_retired_words) UNION ALL
    SELECT collection_wordbook_id,word_id FROM v2_collection_members;
''';

/// A collection is a query scope; returned words keep their source identities.
/// Ordinary databases and ordinary books keep the existing indexed predicate.
bool usesReferencedWordbookScope(Database db, int wordbookId) {
  if (wordbookReferenceStorage(db) == null) return false;
  final special = db.select(
    'SELECT 1 FROM wordbooks WHERE id=? '
    "AND path IN ('builtin:task','builtin:favorites')",
    [wordbookId],
  );
  if (special.isEmpty) return false;
  final marker = db.select(
    'SELECT singleton,version FROM lexicon_isolation_meta',
  );
  if (marker.length != 1 ||
      marker.single['singleton'] != 1 ||
      marker.single['version'] != 1) {
    throw StateError('Reference collections require isolated application');
  }
  return true;
}

String wordbookReadScope(
  Database db,
  int wordbookId, {
  String tableAlias = '',
}) {
  final prefix = tableAlias.isEmpty ? '' : '$tableAlias.';
  if (usesReferencedWordbookScope(db, wordbookId)) {
    return '$prefix$referencedWordbookScope';
  }
  final catalog = db.select(
    "SELECT 1 FROM sqlite_master WHERE type='table' "
    "AND name='lexicon_rollback_retired_words'",
  );
  final retired = catalog.isNotEmpty
      ? 'lexicon_rollback_retired_words'
      : db
            .select(
              "SELECT 1 FROM sqlite_master WHERE type='table' AND name='v2_app_retired_words'",
            )
            .isNotEmpty
      ? 'v2_app_retired_words'
      : null;
  return retired == null
      ? '${prefix}wordbook_id = ?'
      : '${prefix}wordbook_id = ? AND ${prefix}id NOT IN (SELECT word_id FROM $retired)';
}

/// Two explicit isolated storage modes share identity-based collection actions.
/// The rollback mode contains ordinary fields, with no canonical content store.
class WordbookReferenceStorage {
  const WordbookReferenceStorage(this.members, this.identities);
  final String members, identities;
}

WordbookReferenceStorage? wordbookReferenceStorage(Database db) {
  final names = db.select(
    "SELECT name FROM sqlite_master WHERE type='table' AND name IN ('v2_collection_members','lexicon_rollback_collection_members')",
  );
  if (names.isEmpty) return null;
  if (names.length != 1) {
    throw StateError('Conflicting reference collection storage');
  }
  if (names.single['name'] == 'v2_collection_members') {
    return const WordbookReferenceStorage(
      'v2_collection_members',
      'v2_app_word_refs',
    );
  }
  final meta = db.select('SELECT version FROM lexicon_rollback_scope_meta');
  if (meta.length != 1 || meta.single['version'] != 1) {
    throw StateError('Unsupported legacy rollback relations');
  }
  return const WordbookReferenceStorage(
    'lexicon_rollback_collection_members',
    'lexicon_rollback_study_items',
  );
}
