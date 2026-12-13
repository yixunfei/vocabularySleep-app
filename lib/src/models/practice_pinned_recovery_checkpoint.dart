import 'practice_recovery_context.dart';
import 'lexicon_practice_content_snapshot_v2.dart';

/// Bounded metadata; content and receipts are fetched separately by position.
class PracticePinnedRecoveryCheckpoint {
  PracticePinnedRecoveryCheckpoint({
    required String definition,
    required Map view,
    required this.status,
    required this.cursor,
    required this.remembered,
  }) : context = PracticeRecoveryContext.fromDefinition(definition),
       view = PracticeRecoveryContext.validateView(view) {
    if (context.contentSnapshot == null ||
        !['active', 'paused', 'completed', 'abandoned'].contains(status) ||
        cursor < 0 ||
        cursor > contentSnapshot.length ||
        remembered < 0 ||
        remembered > cursor ||
        (status == 'completed') != (cursor == contentSnapshot.length)) {
      throw const FormatException('Invalid pinned recovery checkpoint');
    }
  }
  final PracticeRecoveryContext context;
  final Map<String, Object?> view;
  final String status;
  final int cursor;
  final int remembered;
  String get sessionId => context.sessionId;
  LexiconPracticeContentSnapshotV2 get contentSnapshot =>
      context.contentSnapshot!;
}
