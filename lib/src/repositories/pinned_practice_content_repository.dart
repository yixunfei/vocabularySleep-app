import '../models/lexicon_practice_content_snapshot_v2.dart';
import '../models/word_entry.dart';
import '../models/practice_question_type.dart';
import '../services/learning/pinned_practice_question.dart';

/// Historical reads also apply to explicitly isolated rollback repositories.
abstract interface class PinnedPracticeContentReader {
  Future<PinnedPracticeQuestion> preparePracticeQuestion(
    String snapshotId,
    int position,
    PracticeQuestionType requested,
  );

  Future<List<WordEntry>> readPracticeContent(
    String snapshotId, {
    required int offset,
    required int limit,
  });
  Future<List<WordEntry>> readPracticeContentPositions(
    String snapshotId,
    List<int> positions,
  );
}

/// New capture is a separate capability; reading history does not imply it.
abstract interface class PinnedPracticeContentRepository
    implements PinnedPracticeContentReader {
  /// A caller-supplied UUID makes retries retain the first committed content.
  /// explicitQueue uses wordbookId as launch context, allowing source books to
  /// differ; wordbook mode checks every ID against that book/collection scope.
  Future<LexiconPracticeContentSnapshotV2> capturePracticeContent({
    required int wordbookId,
    required List<int> orderedIds,
    String? requestId,
    PracticeContentScopeV2 scope = PracticeContentScopeV2.wordbook,
  });
}
