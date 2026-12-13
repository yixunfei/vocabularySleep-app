import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/practice_question_type.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/word_detail_page.dart';
import 'package:vocabulary_sleep_app/src/ui/theme/app_theme.dart';
import 'package:vocabulary_sleep_app/src/ui/widgets/word_detail_sections.dart';

import '../scripts/learning_pilot_cases.dart';
import '../scripts/learning_pilot_preparation.dart';
import 'support/windows_learning_pilot_harness.dart';

const _zh = Locale('zh');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  if (!Platform.isWindows) return;
  late WindowsLearningPilotHarness harness;
  setUpAll(() async => harness = await WindowsLearningPilotHarness.open());
  setUp(WindowsLearningPilotHarness.isolateAudioChannels);
  for (final MapEntry(key: number, value: task) in learningPilotCases.entries) {
    testWidgets('pilot task $number', (tester) async {
      await harness.run(tester, '$number', (app, databasePath) async {
        final start = await prepareLearningPilotCase(app, number);
        await tester.pumpWidget(
          ProviderScope(
            overrides: app.riverpodOverrides,
            child: app.wrapWithProviders(
              MaterialApp(
                theme: buildAppTheme(app.appState.config.appearance),
                locale: _zh,
                supportedLocales: const [_zh],
                localizationsDelegates: GlobalMaterialLocalizations.delegates,
                home: start.page,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (task.questionType == null) {
          await _checkDetail(tester, task);
        } else if (task.qualities.isEmpty) {
          await _checkWrongAnswer(tester, task);
        } else {
          await _checkResult(tester, task, start, databasePath);
        }
      });
    });
  }
}

Future<void> _checkDetail(WidgetTester tester, LearningPilotCase task) async {
  final detail = tester.widget<WordDetailPage>(find.byType(WordDetailPage));
  final expected = task.words.single;
  expect(detail.lockToInitialEntry, isTrue);
  expect(detail.initialWord.word, expected.word);
  expect(detail.initialWord.displayMeaning.split('\n'), expected.meanings);
  expect(detail.initialWord.displayExamples, [?expected.example]);
  for (final meaning in expected.meanings) {
    expect(find.textContaining(meaning, findRichText: true), findsWidgets);
  }
  if (expected.example case final example?) {
    final usage = find.byWidgetPredicate(
      (widget) =>
          widget is WordFieldGroupCard && widget.group.groupKey == 'usage',
    );
    final section = find.descendant(
      of: usage,
      matching: find.byType(ExpansionTile),
    );
    await tester.scrollUntilVisible(
      section,
      180,
      scrollable: find.byType(Scrollable).first,
    );
    final title = tester.widget<ExpansionTile>(section).title;
    await tapPilotControl(tester, find.byWidget(title));
    expect(find.textContaining(example, findRichText: true), findsWidgets);
  }
}

Future<void> _checkWrongAnswer(
  WidgetTester tester,
  LearningPilotCase task,
) async {
  final expected = task.words.first;
  if (task.questionType == PracticeQuestionType.meaningChoice) {
    for (final option in task.words) {
      expect(find.text(option.meanings.single), findsOneWidget);
    }
    await tapPilotControl(tester, find.text(task.facilitatorAnswer!));
  } else {
    expect(find.text(expected.word), findsNothing);
    final input = find.byType(TextField);
    await tester.enterText(input, task.facilitatorAnswer!);
    await tester.testTextInput.receiveAction(TextInputAction.done);
  }
  await tester.pumpAndSettle();
  final correction = task.questionType == PracticeQuestionType.meaningChoice
      ? '不完全正确。正确答案：${expected.meanings.single}'
      : '不完全正确。正确拼写：${expected.word}';
  expect(find.text(correction), findsOneWidget);
  await tapPilotControl(tester, find.text('继续作为薄弱项'));
  final feedback = find.byKey(const ValueKey('practice-answer-feedback-card'));
  expect(feedback, findsOneWidget);
  expect(
    find.descendant(of: feedback, matching: find.text(expected.word)),
    findsWidgets,
  );
}

Future<void> _checkResult(
  WidgetTester tester,
  LearningPilotCase task,
  LearningPilotStart start,
  String path,
) async {
  final result = start.page as PracticeSessionPage;
  final recovered = result.recoveredSession!;
  expect(recovered.status, 'completed');
  expect(recovered.cursor, 4);
  expect(recovered.answers.map((answer) => answer.index), [0, 1, 2, 3]);
  expect(
    recovered.answers.map((answer) => answer.wordId),
    start.words.map((w) => w.id),
  );
  expect(
    recovered.words.map((word) => word.word),
    task.words.map((word) => word.word),
  );
  expect(
    recovered.answers.map((answer) => answer.quality),
    task.qualities.map((quality) => quality.toSm2Quality()),
  );
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    final rows = db.select('''
      SELECT event.word_id, event.quality, book.name
      FROM word_memory_events event
      JOIN words word ON event.word_id = word.id
      JOIN wordbooks book ON word.wordbook_id = book.id
      ORDER BY event.id
    ''');
    expect(rows.map((row) => row['name']), task.words.map(task.bookOf));
    expect(
      rows.map((row) => row['word_id']),
      start.words.map((word) => word.id),
    );
    expect(
      rows.map((row) => row['quality']),
      task.qualities.map((quality) => quality.toSm2Quality()),
    );
  } finally {
    db.dispose();
  }
  expect(find.byKey(const ValueKey('practice-session-result')), findsOneWidget);
  final retry = find.byKey(const ValueKey('practice-result-reinforce'));
  await tapPilotControl(tester, retry);
  final replay = tester.widget<PracticeSessionPage>(
    find.byType(PracticeSessionPage),
  );
  expect(replay.recoveredSession, isNull);
  expect(replay.words, hasLength(1));
  expect(replay.words.single.id, start.words[1].id);
  expect(replay.words.single.wordbookId, start.words[1].wordbookId);
  expect(replay.words.single.displayMeaning, task.words[1].meanings.single);
}
