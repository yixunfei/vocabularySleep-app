import 'dart:isolate';

import '../models/lexicon_practice_content_snapshot_v2.dart';
import '../models/practice_session_limits.dart';
import '../repositories/rollback_practice_content_store_v2.dart';

/// Explicit native rollback capture; does not yet advertise writer capability.
Future<LexiconPracticeContentSnapshotV2> captureRollbackPracticeContentV2({
  required String applicationPath,
  required int wordbookId,
  required List<int> orderedIds,
  String? requestId,
  PracticeContentScopeV2 scope = PracticeContentScopeV2.wordbook,
}) {
  if (wordbookId < 1 ||
      orderedIds.isEmpty ||
      orderedIds.length > maxPracticeSessionWords) {
    return Future.error(ArgumentError('Invalid rollback capture queue'));
  }
  final ids = List<int>.unmodifiable(orderedIds);
  return Isolate.run(
    () => RollbackPracticeContentStoreV2.captureInWorker(
      applicationPath,
      wordbookId,
      ids,
      requestId: requestId,
      scope: scope,
    ),
  );
}
