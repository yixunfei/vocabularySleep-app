import '../../models/practice_collection_request.dart';
import 'practice_collection_worker.dart';

typedef PracticeCollectionTask =
    Future<PracticeCollectionIds> Function(PracticeCollectionRequest request);

/// The owner must check scope, loaded owner, collection revisions and lifecycle.
Future<PracticeCollectionIds?> preparePracticeCollections(
  PracticeCollectionRequest request, {
  required bool Function() isCurrent,
  PracticeCollectionTask run = runPracticeCollectionsInBackground,
}) async {
  if (!isCurrent()) return null;
  try {
    final result = await run(request);
    return isCurrent() ? result : null;
  } catch (_) {
    if (!isCurrent()) return null;
    rethrow;
  }
}
