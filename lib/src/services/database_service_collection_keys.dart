part of 'database_service_native.dart';

extension AppDatabaseServiceCollectionKeys on AppDatabaseService {
  /// Match getWords' child-field precedence for special-book restoration.
  /// Full-session hydration has a different inline-first contract.
  Map<int, String> getCollectionKeysByIds(int wordbookId, List<int> ids) {
    if (ids.length > 100) throw ArgumentError.value(ids.length, 'ids.length');
    if (ids.isEmpty) return const {};
    final rows = _selectMaps(
      'SELECT $_wordEntryFullSelectColumns FROM words WHERE wordbook_id=? '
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
