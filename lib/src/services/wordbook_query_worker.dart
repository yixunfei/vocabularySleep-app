import 'dart:async';
import 'dart:isolate';

import 'package:sqlite3/sqlite3.dart';

import '../models/word_entry.dart';
import '../models/word_entry_lite_decoder.dart';
import 'wordbook_search_query.dart';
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

/// Reads summary rows on a worker isolate so a large wordbook does not block
/// Flutter's raster/UI isolate while SQLite scans and materializes rows.
Future<List<Map<String, Object?>>> loadWordbookLiteRowsInBackground({
  required String databasePath,
  required int wordbookId,
  int limit = 100000,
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
  int limit = 100000,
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
}) {
  final database = sqlite3.open(databasePath, mode: OpenMode.readOnly);
  try {
    database.execute('PRAGMA query_only = ON;');
    database.execute('PRAGMA busy_timeout = 5000;');
    final plan = buildWordbookSearchSqlPlan(
      wordbookId: wordbookId,
      query: query,
      mode: mode,
    );
    final safeLimit = limit.clamp(0, 100);
    database.execute('BEGIN');
    final where = orderedWordbookSearchWhere(database, plan, limit: -1);
    final ids = database
        .select(
          'SELECT id FROM words WHERE $where ORDER BY sort_index ASC, id ASC',
          plan.parameters,
        )
        .map((row) => row['id'] as int)
        .toList(growable: false);
    final firstIds = ids.take(safeLimit).toList(growable: false);
    final Iterable<Map<String, Object?>> rows = firstIds.isEmpty
        ? const []
        : database.select(
            'SELECT $_wordEntryLiteSelectColumns FROM words '
            'WHERE wordbook_id = ? AND id IN (${List.filled(firstIds.length, '?').join(',')}) '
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
      WHERE wordbook_id = ?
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
