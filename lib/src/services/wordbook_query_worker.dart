import 'dart:async';
import 'dart:isolate';

import 'package:sqlite3/sqlite3.dart';

import '../models/word_entry.dart';
import '../models/word_entry_lite_decoder.dart';
import 'wordbook_search_query.dart';
import 'wordbook_scope_query.dart';
import 'wordbook_search_scan.dart';
import 'learning/learning_performance_trace.dart';

const String _wordEntryLiteSelectColumns = '''
  id,
  wordbook_id,
  word,
  meaning,
  entry_uid,
  primary_gloss,
  schema_version,
  sort_index
''';

class WordbookSearchResult {
  const WordbookSearchResult({
    required this.entries,
    required this.totalCount,
    this.orderedIds,
  });

  final List<WordEntry> entries;
  final int totalCount;
  final List<int>? orderedIds;
}

/// Captures session content in one read transaction, with bounded SQL batches.
/// The returned full scope is intentionally retained by the playback session.
Future<List<WordEntry>> loadWordbookSnapshotInBackground({
  required String databasePath,
  required int wordbookId,
  required List<int> orderedIds,
}) {
  final ids = List<int>.unmodifiable(orderedIds);
  return Isolate.run(() {
    final database = sqlite3.open(databasePath, mode: OpenMode.readOnly);
    try {
      database.execute('PRAGMA query_only = ON;');
      database.execute('PRAGMA busy_timeout = 5000;');
      database.execute('BEGIN');
      final entries = <WordEntry>[];
      for (var start = 0; start < ids.length; start += 100) {
        final page = ids.sublist(start, (start + 100).clamp(0, ids.length));
        final rows = database.select(
          'SELECT $_wordEntryLiteSelectColumns FROM words '
          'WHERE ${wordbookReadScope(database, wordbookId)} AND id IN (${List.filled(page.length, '?').join(',')})',
          <Object?>[wordbookId, ...page],
        );
        final byId = {
          for (final row in rows)
            row['id'] as int: wordEntryFromLiteRow(
              Map<String, Object?>.from(row),
            ),
        };
        for (final id in page) {
          final entry = byId[id];
          if (entry == null) {
            throw StateError('Word scope changed before snapshot');
          }
          entries.add(entry);
        }
      }
      database.execute('COMMIT');
      return entries;
    } finally {
      database.dispose();
    }
  });
}

/// Projects a requested ordered range without materializing all word rows.
/// A negative [limit] explicitly requests the complete wordbook identity set.
Future<WordbookSearchResult> loadWordbookLiteIndexInBackground({
  required String databasePath,
  required int wordbookId,
  required int limit,
  int offset = 0,
}) => Isolate.run(
  () => _searchWordbookLite(
    databasePath: databasePath,
    wordbookId: wordbookId,
    query: '',
    mode: 'word',
    limit: 60,
    membershipLimit: limit,
    offset: offset,
  ),
);

/// Reads summary rows on a worker isolate so a large wordbook does not block
/// Flutter's raster/UI isolate while SQLite scans and materializes rows.
Future<List<Map<String, Object?>>> loadWordbookLiteRowsInBackground({
  required String databasePath,
  required int wordbookId,
  required int limit,
  int offset = 0,
}) {
  return Isolate.run(
    () => _readWordbookLiteRows(
      databasePath: databasePath,
      wordbookId: wordbookId,
      limit: limit,
      offset: offset,
    ),
  );
}

/// Reads and decodes summary entries on the worker isolate.
///
/// Returning the final model graph through [Isolate.run] avoids a second
/// large Map traversal on Flutter's UI isolate after SQLite finishes.
Future<List<WordEntry>> loadWordbookLiteEntriesInBackground({
  required String databasePath,
  required int wordbookId,
  required int limit,
  int offset = 0,
}) {
  return Isolate.run(
    () => _readWordbookLiteEntries(
      databasePath: databasePath,
      wordbookId: wordbookId,
      limit: limit,
      offset: offset,
    ),
  );
}

/// Returns complete ordered membership and at most 100 initial lite rows from
/// one read transaction. Remaining rows are fetched in bounded ID pages.
Future<WordbookSearchResult> searchWordbookLiteInBackground({
  required String databasePath,
  required int wordbookId,
  required String query,
  required String mode,
  int limit = 100,
}) {
  return Isolate.run(
    () => _searchWordbookLite(
      databasePath: databasePath,
      wordbookId: wordbookId,
      query: query,
      mode: mode,
      limit: limit,
    ),
  );
}

WordbookSearchResult _searchWordbookLite({
  required String databasePath,
  required int wordbookId,
  required String query,
  required String mode,
  required int limit,
  int membershipLimit = -1,
  int offset = 0,
}) {
  final database = sqlite3.open(databasePath, mode: OpenMode.readOnly);
  try {
    database.execute('PRAGMA query_only = ON;');
    database.execute('PRAGMA busy_timeout = 5000;');
    final plan = buildWordbookSearchSqlPlan(
      readScope: wordbookReadScope(database, wordbookId),
      wordbookId: wordbookId,
      query: query,
      mode: mode,
    );
    final safeLimit = limit.clamp(0, 100);
    database.execute('BEGIN');
    final where = orderedWordbookSearchWhere(database, plan, limit: -1);
    final ids = database
        .select(
          'SELECT id FROM words WHERE $where ORDER BY sort_index ASC, id ASC LIMIT ? OFFSET ?',
          [...plan.parameters, membershipLimit, offset],
        )
        .map((row) => row['id'] as int)
        .toList(growable: false);
    final firstIds = ids.take(safeLimit).toList(growable: false);
    final Iterable<Map<String, Object?>> rows = firstIds.isEmpty
        ? const []
        : database.select(
            'SELECT $_wordEntryLiteSelectColumns FROM words '
            'WHERE ${wordbookReadScope(database, wordbookId)} AND id IN (${List.filled(firstIds.length, '?').join(',')}) '
            'ORDER BY sort_index ASC, id ASC',
            <Object?>[wordbookId, ...firstIds],
          );
    final entries = rows
        .map((row) => wordEntryFromLiteRow(Map<String, Object?>.from(row)))
        .toList(growable: false);
    database.execute('COMMIT');
    return WordbookSearchResult(
      entries: entries,
      totalCount: ids.length,
      orderedIds: ids,
    );
  } finally {
    database.dispose();
  }
}

List<WordEntry> _readWordbookLiteEntries({
  required String databasePath,
  required int wordbookId,
  required int limit,
  required int offset,
}) {
  return _queryWordbookLiteRows(
    databasePath: databasePath,
    wordbookId: wordbookId,
    limit: limit,
    offset: offset,
    decode: (rows) => rows
        .map((row) => wordEntryFromLiteRow(Map<String, Object?>.from(row)))
        .toList(growable: false),
  );
}

List<Map<String, Object?>> _readWordbookLiteRows({
  required String databasePath,
  required int wordbookId,
  required int limit,
  required int offset,
}) {
  return _queryWordbookLiteRows(
    databasePath: databasePath,
    wordbookId: wordbookId,
    limit: limit,
    offset: offset,
    decode: (rows) => rows
        .map((row) => Map<String, Object?>.from(row))
        .toList(growable: false),
  );
}

T _queryWordbookLiteRows<T>({
  required String databasePath,
  required int wordbookId,
  required int limit,
  required int offset,
  required T Function(ResultSet rows) decode,
}) {
  final database = sqlite3.open(databasePath, mode: OpenMode.readOnly);
  try {
    database.execute('PRAGMA query_only = ON;');
    database.execute('PRAGMA busy_timeout = 5000;');
    final rows = LearningPerformanceTrace.sync(
      'wordbook.sql',
      () => database.select(
        '''
      SELECT
        $_wordEntryLiteSelectColumns
      FROM words
      WHERE ${wordbookReadScope(database, wordbookId)}
      ORDER BY sort_index ASC, id ASC
      LIMIT ? OFFSET ?
      ''',
        <Object?>[wordbookId, limit, offset],
      ),
    );
    return LearningPerformanceTrace.sync('wordbook.decode', () => decode(rows));
  } finally {
    database.dispose();
  }
}
