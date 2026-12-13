import 'package:sqlite3/sqlite3.dart';

const lexiconProjectedReferenceCatalogVersion = 3;

const lexiconReferencePayloadViewSql = '''
CREATE VIEW v2_app_reference_payload AS
SELECT w.id AS word_id,json_object(
  'schema','lexicon.ref.v2','package_id',r.package_id,'study_id',s.study_id,
  'book_id',s.book_id,'book_item_id',s.book_item_id,'entry_id',s.entry_id,
  'revision',r.revision,'overlay_revision',o.revision,
  'gloss_language',b.gloss_language
) AS payload
FROM words w JOIN v2_app_word_refs r ON r.word_id=w.id
JOIN v2_study_items s ON s.local_id=w.id AND s.study_id=r.study_id
JOIN v2_app_books b ON b.wordbook_id=w.wordbook_id AND b.book_id=s.book_id
LEFT JOIN v2_overlays o ON o.study_id=s.study_id
''';

String? _referenceViewDefinition(Database db) =>
    db.select('''
      SELECT sql FROM sqlite_schema
      WHERE type='view' AND name='v2_app_reference_payload'
    ''').singleOrNull?['sql']
        as String?;

bool usesLexiconProjectedReferences(Database db) =>
    _referenceViewDefinition(db) == lexiconReferencePayloadViewSql.trim();

void verifyLexiconReferenceLayout(Database db, Object? version) {
  final view = _referenceViewDefinition(db);
  if (version == lexiconProjectedReferenceCatalogVersion
      ? view != lexiconReferencePayloadViewSql.trim()
      : view != null) {
    throw StateError('Lexicon reference layout mismatch');
  }
}

const lexiconProjectedReferenceColumn = '''
  COALESCE(source_payload_json,(
    SELECT payload FROM v2_app_reference_payload WHERE word_id=words.id
  )) AS source_payload_json
''';
