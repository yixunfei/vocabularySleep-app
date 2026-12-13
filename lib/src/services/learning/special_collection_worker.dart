import 'dart:isolate';
import 'package:sqlite3/sqlite3.dart';
import '../../models/word_collection_reference.dart';
import '../database_service_native.dart';
import '../settings_string_set_codec.dart';
import '../wordbook_scope_query.dart';
import 'learning_performance_trace.dart';

/// Complete membership of special books, not a projection onto a loaded scope.
class SpecialCollectionKeys {
  SpecialCollectionKeys({
    required Set<String> favorites,
    required Set<String> tasks,
  }) : favorites = Set.unmodifiable(favorites),
       tasks = Set.unmodifiable(tasks),
       favoriteSetting = null,
       taskSetting = null;

  SpecialCollectionKeys._prepared(this.favorites, this.tasks)
    : favoriteSetting = PreparedStringSet.fromValues(favorites),
      taskSetting = PreparedStringSet.fromValues(tasks);

  factory SpecialCollectionKeys.prepared({
    required Set<String> favorites,
    required Set<String> tasks,
  }) => SpecialCollectionKeys._prepared(
    Set<String>.unmodifiable(favorites),
    Set<String>.unmodifiable(tasks),
  );

  final Set<String> favorites;
  final Set<String> tasks;
  final PreparedStringSet? favoriteSetting;
  final PreparedStringSet? taskSetting;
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
    final favorites = _readKeys(sql, database, favoriteBookId);
    final tasks = _readKeys(sql, database, taskBookId);
    final result = LearningPerformanceTrace.sync(
      'collections.prepare_settings',
      () => SpecialCollectionKeys.prepared(favorites: favorites, tasks: tasks),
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
    'SELECT id,entry_uid FROM words WHERE ${wordbookReadScope(sql, bookId)} ORDER BY id LIMIT ?',
  );
  PreparedStatement? next;
  try {
    next = sql.prepare(
      'SELECT id,entry_uid FROM words WHERE ${wordbookReadScope(sql, bookId)} AND id>? '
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
