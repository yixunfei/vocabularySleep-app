import 'dart:isolate';
import 'package:sqlite3/sqlite3.dart';
import '../../models/practice_collection_request.dart';
import '../../models/word_entry.dart';
import '../database_service_native.dart';
import 'learning_performance_trace.dart';

/// Native file DB only. Both collections see the same read transaction.
Future<PracticeCollectionIds> runPracticeCollectionsInBackground(
  PracticeCollectionRequest request,
) => Isolate.run(() {
  final sql = sqlite3.open(request.databasePath, mode: OpenMode.readOnly);
  try {
    sql.execute('PRAGMA query_only=ON');
    sql.execute('PRAGMA busy_timeout=5000');
    sql.execute('BEGIN');
    final database = AppDatabaseService.forPracticeWriter(
      sql,
      request.databasePath,
    );
    final result = PracticeCollectionIds(
      taskIds: database.findWordIdsByCollectionKeys(
        request.wordbookId,
        request.orderedIds,
        request.taskKeys,
      ),
      favoriteIds: database.findWordIdsByCollectionKeys(
        request.wordbookId,
        request.orderedIds,
        request.favoriteKeys,
      ),
    );
    sql.execute('COMMIT');
    return result;
  } finally {
    sql.dispose();
  }
});

/// Capture full session content, including raw text and custom field fallback.
Future<List<WordEntry>> loadPracticeCollectionSnapshot({
  required String databasePath,
  required int wordbookId,
  required List<int> orderedIds,
}) {
  final ids = List<int>.unmodifiable(orderedIds);
  return Isolate.run(
    () => LearningPerformanceTrace.sync('collection.snapshot_worker', () {
      final sql = sqlite3.open(databasePath, mode: OpenMode.readOnly);
      try {
        sql.execute('PRAGMA query_only=ON');
        sql.execute('PRAGMA busy_timeout=5000');
        sql.execute('BEGIN');
        final database = AppDatabaseService.forPracticeWriter(
          sql,
          databasePath,
        );
        final entries = <WordEntry>[];
        for (var start = 0; start < ids.length; start += 100) {
          final page = ids.sublist(start, (start + 100).clamp(0, ids.length));
          final membership = database
              .getWordsLiteByIds(wordbookId, page)
              .map((entry) => entry.id)
              .toSet();
          final words = LearningPerformanceTrace.sync(
            'collection.snapshot_batch',
            () => database.getFullWordsByIds(page),
          );
          for (final id in page) {
            final entry = words[id];
            if (entry == null || !membership.contains(id)) {
              throw StateError('Collection scope changed before full snapshot');
            }
            if (entry.schemaVersion == 'pipeline.v2.0') {
              throw UnsupportedError(
                'Lexical content requires a pinned practice snapshot',
              );
            }
            entries.add(entry);
          }
        }
        sql.execute('COMMIT');
        return entries;
      } finally {
        sql.dispose();
      }
    }),
  );
}
