import '../../models/practice_question_type.dart';
import '../../models/word_entry.dart';
import 'practice_content_policy.dart';

/// One fully prepared question, independent of the candidate index lifetime.
class PinnedPracticeQuestion {
  PinnedPracticeQuestion({
    required this.snapshotId,
    required this.position,
    required this.word,
    required this.requested,
    required PracticeContentPolicy policy,
  }) : gap = policy.gap(word, requested) {
    final supported = policy.supported(word);
    resolved = requested == PracticeQuestionType.mixed
        ? supported[position % supported.length]
        : supported.contains(requested)
        ? requested
        : PracticeQuestionType.flashcard;
    mixedReduced =
        requested == PracticeQuestionType.mixed && supported.length < 3;
    options = List.unmodifiable(
      resolved == PracticeQuestionType.meaningChoice
          ? policy.meaningOptions(word)
          : const <String>[],
    );
  }
  final String snapshotId;
  final int position;
  final WordEntry word;
  final PracticeQuestionType requested;
  final PracticeContentGap? gap;
  late final PracticeQuestionType resolved;
  late final bool mixedReduced;
  late final List<String> options;
}
