import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:vocabulary_sleep_app/src/models/answer_quality.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';

import '../../test/support/lexicon_package_fixture.dart';
import 'lexicon_runtime_session.dart';
import 'practice_process_sandbox.dart';

const readingRoundBanks = [
  (source: 'Nature list', word: 'bank', gloss: 'river edge'),
  (source: 'Finance list', word: 'bank', gloss: 'financial institution'),
  (source: 'Weather list', word: 'flood', gloss: 'overflowing water'),
];
const readingRoundId = 'initial-round';
const _title = 'A round with two kinds of bank';
const _qualities = [
  AnswerQuality.again,
  AnswerQuality.good,
  AnswerQuality.good,
  AnswerQuality.hard,
];

Future<List<WordEntry>> importReadingRound(
  AppDatabaseService database,
  PracticeProcessSandbox sandbox,
  LexiconRuntimeSession? runtime,
) async {
  final entries = <WordEntry>[];
  for (final (index, bench) in readingRoundBanks.indexed) {
    if (runtime == null) {
      final source = 'custom:reading-round-$index';
      await database.importWordbook(
        sourcePath: source,
        name: bench.source,
        entries: [
          WordEntryPayload(
            word: bench.word,
            primaryGloss: bench.gloss,
            fields: [],
          ),
        ],
      );
      final book = database.getWordbooks().singleWhere(
        (book) => book.path == source,
      );
      entries.add(database.getWords(book.id).single);
    } else {
      final source = await LexiconPackageFixture.create(
        p.join(sandbox.root.path, 'fixture-$index'),
        sourceBookId: 'e9ac1514-dd44-4dd5-8904-00000000000$index',
        lemma: bench.word,
        gloss: bench.gloss,
      );
      final book = await runtime.catalog.installNewBook(
        source.root.path,
        name: bench.source,
        glossLanguage: 'zh',
      );
      entries.add(database.getWordsLite(book).single);
    }
  }
  return [entries.first, ...entries];
}

Future<Widget> finishReadingRound(
  AppState state,
  AppDatabaseService database,
  List<WordEntry> words,
) async {
  final view = const PracticeSessionPreferences(
    showAnswerFeedbackDialog: false,
  ).toJsonMap();
  if (state.supportsPinnedPracticeContent) {
    final task = database.getSpecialWordbook('task')!.id;
    for (final word in words.toSet()) {
      database.upsertWord(task, word.toPayload());
    }
    final snapshot = await state.capturePinnedPracticeContent(
      wordbookId: task,
      orderedIds: [for (final word in words) word.id!],
    );
    final controller = await state.startPinnedPracticeSession(
      context: PracticeRecoveryContext.pinned(
        sessionId: readingRoundId,
        title: _title,
        contentSnapshot: snapshot,
        shuffled: false,
      ),
      view: view,
    );
    try {
      await controller.prepare();
      for (final quality in _qualities) {
        await controller.submit(
          PracticeSessionSubmission(
            question: controller.question!,
            entry: controller.currentWord!,
            remembered: quality.isRemembered,
            quality: quality,
            addToWrongNotebook: false,
            recoveryView: view,
            createdAt: DateTime.now(),
            questionType: 'flashcard',
            contentSnapshotId: snapshot.id,
          ),
        );
      }
      return PracticeSessionPage.pinned(controller.checkpoint);
    } finally {
      await controller.close();
    }
  }

  final context = PracticeRecoveryContext(
    sessionId: readingRoundId,
    title: _title,
    words: words,
    shuffled: false,
  );
  await state.preparePracticeRecovery(context, view);
  for (final (index, quality) in _qualities.indexed) {
    await state.commitPracticeSessionAnswer(
      submission: PracticeSessionSubmission(
        question: PracticeQuestionIdentity(
          sessionId: readingRoundId,
          index: index,
        ),
        entry: words[index],
        remembered: quality.isRemembered,
        quality: quality,
        addToWrongNotebook: false,
        recoveryView: view,
        createdAt: DateTime.now(),
        questionType: 'flashcard',
      ),
      title: _title,
      words: words,
      recoveryContext: context,
    );
  }
  return PracticeSessionPage.recovered(
    await state.readPracticeRecovery(readingRoundId),
  );
}
