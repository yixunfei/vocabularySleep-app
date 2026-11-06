import 'dart:isolate';
import 'package:sqlite3/sqlite3.dart';
import '../../models/practice_collection_request.dart';
import '../database_service_native.dart';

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
