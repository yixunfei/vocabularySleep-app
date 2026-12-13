import 'package:sqlite3/sqlite3.dart';

/// The initial package keeps its own ordinal, while the adopted application
/// orders reviewed bindings by their legacy positions. Adoption writes a pair
/// of ordered events per word, processing whole books by ascending legacy ID.
bool matchesInitialAdoptedOrdinalV2(
  Database db, {
  required String studyId,
  required int legacyWordId,
  required String packageId,
  required int ordinal,
}) {
  if (db.select('''SELECT 1 FROM sqlite_schema
    WHERE type='table' AND name='v2_shadow_adoption_books' ''').isEmpty) {
    return false;
  }
  return db
          .select(
            '''
    SELECT 1 FROM words w
    JOIN v2_shadow_adoption_books b ON b.old_book_id=w.wordbook_id
    JOIN v2_mutations m ON m.event_id='shadow-bind:' || ?
    WHERE w.id=? AND b.status='adopted' AND b.package_id=?
      AND ? BETWEEN 1 AND b.expected
      AND m.sequence=2*(? + (
        SELECT coalesce(sum(p.expected),0) FROM v2_shadow_adoption_books p
        WHERE p.status='adopted' AND p.old_book_id<b.old_book_id
      ))-1
  ''',
            [studyId, legacyWordId, packageId, ordinal, ordinal],
          )
          .length ==
      1;
}
