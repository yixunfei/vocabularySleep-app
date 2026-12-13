import 'package:flutter/widgets.dart';
import 'package:vocabulary_sleep_app/src/app/app_dependencies.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/models/reading_material.dart';
import 'package:vocabulary_sleep_app/src/models/study_sense_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_reader_page.dart';

import 'learning_pilot_cases.dart';
import 'learning_pilot_preparation.dart';
import 'reading_crossover_pilot_pages.dart';

enum ReadingCrossoverCase {
  xReading('X-reading', reads: true),
  xReview('X-review', reads: false),
  yReading('Y-reading', reads: true),
  yReview('Y-review', reads: false);

  const ReadingCrossoverCase(this.code, {required this.reads});

  final String code;
  final bool reads;

  _CrossoverStimulus get _stimulus => switch (this) {
    xReading || xReview => _x,
    yReading || yReview => _y,
  };
}

Future<LearningPilotStart> prepareReadingCrossoverCase(
  AppDependencies app,
  ReadingCrossoverCase task,
) async {
  final stimulus = task._stimulus;
  final words = await prepareLearningPilotWords(
    app,
    stimulus.group,
    stimulus.lexicon,
  );
  final state = app.appState;
  final i18n = AppI18n(state.uiLanguage);
  return (
    page: ReadingCrossoverSelectionPage(
      words: words,
      i18n: i18n,
      openContent: () => task.reads
          ? _openReading(state, stimulus, words)
          : ReadingCrossoverReviewPage(words: words, i18n: i18n),
    ),
    words: words,
    sessionId: null,
  );
}

Widget _openReading(
  AppState state,
  _CrossoverStimulus stimulus,
  List<WordEntry> words,
) {
  final material = ReadingMaterial(
    id: stimulus.materialId,
    createdAt: DateTime.now(),
    source: ReadingMaterialSource.template,
    title: stimulus.title,
    language: 'en',
    genre: ReadingGenre.practical,
    targets: [
      for (final word in words)
        StudySenseSnapshot.fromEntry(
          word,
          language: 'en',
          sourceName: state.readingSourceName(word),
        ).single,
    ],
    paragraphs: stimulus.paragraphs.map(ReadingParagraph.new),
    questions: [stimulus.question],
  );
  final library = state.readingLibrary;
  return ReadingReaderPage(reading: library.load(library.save(material))!);
}

class _CrossoverStimulus {
  const _CrossoverStimulus({
    required this.group,
    required this.materialId,
    required this.title,
    required this.lexicon,
    required this.paragraphs,
    required this.question,
  });

  final String group;
  final String materialId;
  final String title;
  final LearningPilotCase lexicon;
  final List<List<ReadingSpan>> paragraphs;
  final ReadingQuestion question;
}

// Fixed material and target senses from AI_LEARNING_PILOT_PROTOCOL.md.
final _x = _CrossoverStimulus(
  group: 'X',
  materialId: '700687db-4877-4a4a-8ca0-56b48851a9de',
  title: '站台通知',
  lexicon: const LearningPilotCase([
    LearningPilotWord('platform', ['站台'], book: 'X'),
    LearningPilotWord('delay', ['延误'], book: 'X'),
    LearningPilotWord('announce', ['宣布'], book: 'X'),
  ]),
  paragraphs: const [
    [
      ReadingSpan('There is a '),
      ReadingSpan('delay', target: 1),
      ReadingSpan(' to the 9:10 train.'),
    ],
    [
      ReadingSpan('Staff will '),
      ReadingSpan('announce', target: 2),
      ReadingSpan(' the new departure time at 9:25.'),
    ],
    [
      ReadingSpan('Please wait on '),
      ReadingSpan('platform', target: 0),
      ReadingSpan(' four for the update.'),
    ],
  ],
  question: ReadingQuestion.withAdditionalEvidence(
    '旅客应去哪个站台，几点有更新？从文中找证据。',
    '四号站台，9:25 有更新。',
    1,
    const [2],
  ),
);

const _y = _CrossoverStimulus(
  group: 'Y',
  materialId: '39e1ec38-ba46-459c-950f-aa6776649038',
  title: '退款说明',
  lexicon: LearningPilotCase([
    LearningPilotWord('counter', ['服务柜台'], book: 'Y'),
    LearningPilotWord('receipt', ['收据'], book: 'Y'),
    LearningPilotWord('refund', ['退款'], book: 'Y'),
  ]),
  paragraphs: [
    [
      ReadingSpan('You can get a '),
      ReadingSpan('refund', target: 2),
      ReadingSpan(' if your coach is cancelled.'),
    ],
    [
      ReadingSpan('Show your '),
      ReadingSpan('receipt', target: 1),
      ReadingSpan(' at the service '),
      ReadingSpan('counter', target: 0),
      ReadingSpan(' by the main doors.'),
    ],
    [ReadingSpan('Keep your ticket until the clerk has checked it.')],
  ],
  question: ReadingQuestion('旅客要在哪里出示什么才能退款？从文中找证据。', '在大门旁的服务柜台出示收据。', 1),
);
