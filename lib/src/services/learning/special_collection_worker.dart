import 'dart:isolate';
import 'package:sqlite3/sqlite3.dart';
import '../../models/word_collection_reference.dart';
import '../database_service_native.dart';

/// Complete membership of special books, not a projection onto a loaded scope.
class SpecialCollectionKeys {
  SpecialCollectionKeys({
    required Set<String> favorites,
    required Set<String> tasks,
  }) : favorites = Set.unmodifiable(favorites),
       tasks = Set.unmodifiable(tasks);

  final Set<String> favorites;
  final Set<String> tasks;
}

/// Both books share one read snapshot. Null means no book; a missing ID fails.
/// Callers must validate that the snapshot is still current before publishing.
Future<SpecialCollectionKeys> readSpecialCollectionsInBackground({
  required String databasePath,
  required int? favoriteBookId,
  required int? taskBookId,
}) => Isolate.run(() {
  final sql = sqlite3.open(databasePath, mode: OpenMode.readOnly);
  try {
    sql.execute('PRAGMA query_only=ON');
    sql.execute('PRAGMA busy_timeout=5000');
    sql.execute('BEGIN');
    final database = AppDatabaseService.forPracticeWriter(sql, databasePath);
    final result = SpecialCollectionKeys(
      favorites: _readKeys(sql, database, favoriteBookId),
      tasks: _readKeys(sql, database, taskBookId),
    );
    sql.execute('COMMIT');
    return result;
  } finally {
    sql.dispose();
  }
});

Set<String> _readKeys(Database sql, AppDatabaseService database, int? bookId) {
  if (bookId == null) return {};
  if (sql.select('SELECT id FROM wordbooks WHERE id=?', [bookId]).isEmpty) {
    throw StateError('Special collection book no longer exists: $bookId');
  }
  const pageSize = 100;
  final keys = <String>{};
  // A nullable first cursor includes even manually imported nonpositive IDs.
  int? cursor;
  final first = sql.prepare(
    'SELECT id,entry_uid FROM words WHERE wordbook_id=? ORDER BY id LIMIT ?',
  );
  PreparedStatement? next;
  try {
    next = sql.prepare(
      'SELECT id,entry_uid FROM words WHERE wordbook_id=? AND id>? '
      'ORDER BY id LIMIT ?',
    );
    while (true) {
      final rows = cursor == null
          ? first.select([bookId, pageSize])
          : next.select([bookId, cursor, pageSize]);
      final fallbackIds = <int>[];
      for (final row in rows) {
        final key = entryUidCollectionReference(row['entry_uid'] as String?);
        if (key != null) {
          keys.add(key);
        } else {
          fallbackIds.add(row['id'] as int);
        }
      }
      final full = database.getCollectionKeysByIds(bookId, fallbackIds);
      for (final id in fallbackIds) {
        final key = full[id];
        if (key == null) {
          throw StateError('Special collection member missing: $id');
        }
        keys.add(key);
      }
      if (rows.length < pageSize) return keys;
      cursor = rows.last['id'] as int;
    }
  } finally {
    next?.dispose();
    first.dispose();
  }
}
