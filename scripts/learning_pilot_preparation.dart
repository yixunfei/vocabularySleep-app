import 'package:flutter/widgets.dart';
import 'package:vocabulary_sleep_app/src/app/app_dependencies.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/word_detail_page.dart';

import 'learning_pilot_cases.dart';

typedef LearningPilotStart = ({
  Widget page,
  List<WordEntry> words,
  String? sessionId,
});

Future<LearningPilotStart> prepareLearningPilotCase(
  AppDependencies dependencies,
  int number,
) async {
  final task = learningPilotCases[number]!;
  final words = await prepareLearningPilotWords(dependencies, '$number', task);
  final state = dependencies.appState;
  final type = task.questionType;
  if (type == null) {
    return (
      page: WordDetailPage(initialWord: words.single, lockToInitialEntry: true),
      words: words,
      sessionId: null,
    );
  }
  state.updatePracticeSessionPreferences(
    showAnswerFeedbackDialog: true,
    defaultQuestionType: type,
  );
  final title = AppI18n(
    state.uiLanguage,
  ).t('inline.ui.pages.practice_page_sections.practice_session_562029');
  if (task.qualities.isEmpty) {
    return (
      page: PracticeSessionPage(title: title, words: words),
      words: words,
      sessionId: null,
    );
  }
  final sessionId = 'learning-pilot-$number';
  final page = await _prepareResults(state, sessionId, title, task, words);
  return (page: page, words: words, sessionId: sessionId);
}

Future<List<WordEntry>> prepareLearningPilotWords(
  AppDependencies dependencies,
  String fixtureId,
  LearningPilotCase task,
) async {
  await dependencies.maintenanceRepository.init();
  final words = await _importWords(dependencies.database, fixtureId, task);
  dependencies.settings
    ..saveFirstRunSetupCompleted(true)
    ..saveUiLanguage('zh')
    ..saveRemoteResourcePrewarmCompleted(true)
    ..saveWeatherEnabled(false);
  final state = dependencies.appState;
  await state.init();
  if (!state.initialized) {
    throw StateError('The pilot application did not initialize.');
  }
  state.setStartupTodoPromptEnabled(false);
  return words;
}

Future<List<WordEntry>> _importWords(
  AppDatabaseService database,
  String fixtureId,
  LearningPilotCase task,
) async {
  final books = <String, Map<String, LearningPilotWord>>{};
  for (final word in task.words) {
    books.putIfAbsent(task.bookOf(word), () => {})[word.word] = word;
  }
  final imported = <(String, String), WordEntry>{};
  for (final (index, book) in books.entries.indexed) {
    final source = 'custom:learning-pilot-$fixtureId-$index';
    await database.importWordbook(
      sourcePath: source,
      name: book.key,
      entries: book.value.values.map(_payload).toList(),
      replaceExisting: false,
    );
    final saved = database.getWordbooks().singleWhere(
      (entry) => entry.path == source,
    );
    for (final word in database.getWords(saved.id)) {
      imported[(book.key, word.word)] = word;
    }
  }
  return [
    for (final word in task.words) imported[(task.bookOf(word), word.word)]!,
  ];
}

WordEntryPayload _payload(LearningPilotWord word) => WordEntryPayload(
  word: word.word,
  primaryGloss: word.meanings.first,
  fields: [
    WordFieldItem(key: 'meaning', label: 'meaning', value: word.meanings),
    if (word.example case final example?)
      WordFieldItem(key: 'examples', label: 'examples', value: [example]),
  ],
);

Future<PracticeSessionPage> _prepareResults(
  AppState state,
  String sessionId,
  String title,
  LearningPilotCase task,
  List<WordEntry> words,
) async {
  final view = const PracticeSessionPreferences().toJsonMap();
  final context = PracticeRecoveryContext(
    sessionId: sessionId,
    title: title,
    words: words,
    shuffled: false,
  );
  await state.preparePracticeRecovery(context, view);
  for (final (index, quality) in task.qualities.indexed) {
    await state.commitPracticeSessionAnswer(
      submission: PracticeSessionSubmission(
        question: PracticeQuestionIdentity(sessionId: sessionId, index: index),
        entry: words[index],
        remembered: quality.isRemembered,
        quality: quality,
        addToWrongNotebook: false,
        recoveryView: view,
        createdAt: DateTime.now(),
        questionType: 'flashcard',
      ),
      title: title,
      words: words,
      recoveryContext: context,
    );
  }
  return PracticeSessionPage.recovered(
    await state.readPracticeRecovery(sessionId),
  );
}
