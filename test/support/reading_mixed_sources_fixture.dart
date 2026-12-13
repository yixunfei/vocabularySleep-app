import 'package:vocabulary_sleep_app/src/models/answer_quality.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_practice_content_snapshot_v2.dart';
import 'package:vocabulary_sleep_app/src/models/practice_pinned_recovery_checkpoint.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/reading_material.dart';
import 'package:vocabulary_sleep_app/src/models/reading_progress.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/study_sense_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';

const mixedOriginalTitle = 'Original reading round';
const mixedFirstSession = 'reading-source-first';
const mixedSecondSession = 'reading-source-second';
const mixedReadingTitle = 'Reading across practice sources';

typedef MixedReadingSources = ({
  ReadingMaterial material,
  PracticePinnedRecoveryCheckpoint first,
  PracticePinnedRecoveryCheckpoint second,
});

Future<MixedReadingSources> seedMixedReadingSources(
  AppState state,
  List<WordEntry> words,
) async {
  final fixedWords = [words[0], words[2], words[1]];
  final first = await _saveOriginal(
    state,
    fixedWords,
    session: mixedFirstSession,
    position: 0,
    feedback: false,
  );
  final current = await state.wordDetailsForEntry(words[1]);
  final second = await _saveOriginal(
    state,
    fixedWords,
    session: mixedSecondSession,
    position: 1,
    feedback: true,
  );
  final targets = [
    first.sense,
    state.studySensesForEntry(current).single,
    second.sense,
    const StudySenseSnapshot(
      wordbookId: 0,
      identity: 'retired-reading-entry',
      senseIndex: 0,
      word: 'outdated',
      meaning: 'removed meaning',
      language: 'en',
    ),
  ];
  final material = ReadingMaterial(
    id: '1a28afd7-4079-4221-bd09-e9daceec00b0',
    createdAt: DateTime.utc(2026, 12, 2),
    source: ReadingMaterialSource.template,
    title: mixedReadingTitle,
    language: 'en',
    targets: targets,
    paragraphs: [
      for (final (index, target) in targets.indexed)
        ReadingParagraph([
          const ReadingSpan('The note referred to '),
          ReadingSpan(target.word, target: index),
          const ReadingSpan('.'),
        ]),
    ],
  );
  state.readingLibrary.save(
    material,
    progress: ReadingProgress(unfamiliar: [0, 1, 2, 3]),
  );
  return (
    material: material,
    first: first.checkpoint,
    second: second.checkpoint,
  );
}

Future<
  ({PracticePinnedRecoveryCheckpoint checkpoint, StudySenseSnapshot sense})
>
_saveOriginal(
  AppState state,
  List<WordEntry> words, {
  required String session,
  required int position,
  required bool feedback,
}) async {
  final snapshot = await state.capturePinnedPracticeContent(
    wordbookId: words.first.wordbookId,
    orderedIds: [for (final word in words) word.id!],
    scope: PracticeContentScopeV2.explicitQueue,
  );
  final view = PracticeSessionPreferences(
    showAnswerFeedbackDialog: feedback,
  ).toJsonMap();
  final controller = await state.startPinnedPracticeSession(
    context: PracticeRecoveryContext.pinned(
      sessionId: session,
      title: mixedOriginalTitle,
      contentSnapshot: snapshot,
    ),
    view: view,
  );
  late StudySenseSnapshot sense;
  try {
    await controller.prepare();
    for (var index = 0; index < 2; index++) {
      final entry = controller.currentWord!;
      if (index == position) {
        sense = state
            .studySensesForEntry(entry)
            .single
            .withPinned(session, snapshot.id, index);
      }
      await controller.submit(
        PracticeSessionSubmission(
          question: controller.question!,
          entry: entry,
          remembered: true,
          quality: AnswerQuality.good,
          addToWrongNotebook: false,
          createdAt: DateTime.utc(2026, 12, 2),
          recoveryView: view,
          questionType: 'flashcard',
          contentSnapshotId: snapshot.id,
        ),
      );
    }
  } finally {
    await controller.close();
  }
  await state.setPracticeRecoveryStatus(session, 'paused');
  return (
    checkpoint: await state.readPinnedPracticeRecovery(session),
    sense: sense,
  );
}
