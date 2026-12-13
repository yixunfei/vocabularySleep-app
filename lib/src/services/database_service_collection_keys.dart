part of 'database_service_native.dart';

extension AppDatabaseServiceCollectionKeys on AppDatabaseService {
  /// Keep the settings storage class TEXT while binding already encoded bytes.
  /// Compare inside this statement: only identical TEXT may avoid the write.
  void setSettingUtf8(String key, Uint8List value) {
    _db.execute(
      'INSERT OR REPLACE INTO settings (key,value) '
      'SELECT ?1,CAST(?2 AS TEXT) WHERE NOT EXISTS ('
      'SELECT 1 FROM settings WHERE key=?1 AND typeof(value)=\'text\' '
      'AND CAST(value AS BLOB)=?2)',
      <Object?>[key, value],
    );
  }

  Object get collectionReadVersion => (
    _db,
    _db.select('PRAGMA data_version').single.values.single,
    _db.select('SELECT total_changes()').single.values.single,
  );

  /// Bound inline work using actual rows, never potentially stale word_count.
  Map<int, Set<String>>? readSmallSpecialCollectionKeys(List<int> bookIds) {
    final pages = <int, List<int>>{};
    var count = 0;
    for (final bookId in bookIds.toSet()) {
      if (_db.select('SELECT id FROM wordbooks WHERE id=?', [bookId]).isEmpty) {
        throw StateError('Special collection book no longer exists: $bookId');
      }
      final ids = _db
          .select(
            'SELECT id FROM words WHERE ${wordbookReadScope(_db, bookId)} ORDER BY id LIMIT 101',
            [bookId],
          )
          .map((row) => row['id'] as int)
          .toList();
      count += ids.length;
      if (count > 100) return null;
      pages[bookId] = ids;
    }
    return {
      for (final page in pages.entries)
        page.key: getCollectionKeysByIds(page.key, page.value).values.toSet(),
    };
  }

  /// Match getWords' child-field precedence for special-book restoration.
  /// Full-session hydration uses the same stored-field precedence.
  Map<int, String> getCollectionKeysByIds(int wordbookId, List<int> ids) {
    if (ids.length > 100) throw ArgumentError.value(ids.length, 'ids.length');
    if (ids.isEmpty) return const {};
    final rows = _selectMaps(
      'SELECT ${_wordEntryFullSelectColumns(this)} FROM words WHERE ${wordbookReadScope(_db, wordbookId)} '
      'AND id IN (${List.filled(ids.length, '?').join(',')})',
      <Object?>[wordbookId, ...ids],
    );
    final fields = _getWordFieldsByWordIds(ids.where((id) => id > 0));
    return {
      for (final row in rows)
        row['id'] as int: _collectionKeyWithFields(row, fields[row['id']]),
    };
  }

  String _collectionKeyWithFields(
    Map<String, Object?> row,
    List<WordFieldItem>? fields,
  ) {
    final entry = WordEntry.fromMap(row);
    return (fields == null || fields.isEmpty
            ? entry
            : entry.copyWith(fields: fields))
        .collectionReferenceKey;
  }
}
