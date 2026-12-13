import 'package:vocabulary_sleep_app/src/models/answer_quality.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';

Future<({int primaryBook, int secondBook})> seedReadingNotebook(
  AppState state,
  AppDatabaseService database,
) async {
  const primaryPath = 'custom:reading-notebook-first';
  const secondPath = 'custom:reading-notebook-second';
  await database.init();
  await database.importWordbook(
    sourcePath: primaryPath,
    name: 'First review book',
    entries: [
      for (final (word, meanings) in const [
        ('flood', ['too much water']),
        ('echo', <String>[]),
        ('delta', ['a river mouth']),
        ('cedar', ['an evergreen tree']),
        ('bravo', ['an expression of praise']),
        ('bank', ['financial institution', 'land beside a river']),
        ('alto', ['a lower singing voice']),
        ('abdomen', ['part of the body']),
      ])
        WordEntryPayload(
          word: word,
          primaryGloss: meanings.firstOrNull,
          fields: [
            if (meanings.isNotEmpty)
              WordFieldItem(key: 'meaning', label: 'meaning', value: meanings),
          ],
        ),
    ],
  );
  await database.importWordbook(
    sourcePath: secondPath,
    name: 'Second review book',
    entries: const [
      WordEntryPayload(
        word: 'bank',
        primaryGloss: 'a sloping surface',
        fields: [],
      ),
    ],
  );
  await state.init();
  state.setUiLanguage('en');
  final primary = state.wordbooks.singleWhere(
    (book) => book.path == primaryPath,
  );
  final second = state.wordbooks.singleWhere((book) => book.path == secondPath);
  final entries = [
    ...database.getWords(primary.id),
    ...database.getWords(second.id),
  ];
  final context = PracticeRecoveryContext(
    sessionId: 'reading-notebook-source',
    title: 'Notebook source round',
    words: entries,
    shuffled: false,
  );
  final view = const PracticeSessionPreferences().toJsonMap();
  await state.preparePracticeRecovery(context, view);
  for (final (index, entry) in entries.indexed) {
    await state.commitPracticeSessionAnswer(
      submission: PracticeSessionSubmission(
        question: PracticeQuestionIdentity(
          sessionId: context.sessionId,
          index: index,
        ),
        entry: entry,
        remembered: false,
        quality: AnswerQuality.again,
        objectiveCorrect: false,
        weakReasonIds: [entry.word == 'abdomen' ? 'spelling' : 'meaning'],
        addToWrongNotebook: true,
        createdAt: DateTime.now(),
        questionType: 'meaning_choice',
        recoveryView: view,
      ),
      title: context.title,
      words: entries,
      recoveryContext: context,
    );
  }
  return (primaryBook: primary.id, secondBook: second.id);
}
