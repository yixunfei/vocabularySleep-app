import 'dart:developer' as developer;
import 'package:flutter/material.dart' show FilledButton, TextField;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'learning_frame_capture.dart';
import 'learning_page_profile_support.dart';
import 'objective_repeat_capture.dart';

const mixedTypes = ['flashcard', 'meaning_choice', 'spelling'];
Finder mixedControl(Row row, int index) => switch (index % 3) {
  0 => find.widgetWithText(FilledButton, 'Remembered'),
  1 => meaningButton(row),
  _ => spellingInput(),
};
bool mixedReady(WidgetTester tester, Row row, int index) => switch (index % 3) {
  0 =>
    answerEnabled(tester) &&
        find.text(row['word'] as String).evaluate().isNotEmpty,
  1 => meaningReady(tester, row),
  _ => spellingReady(tester, row),
};

Future<void> captureMixedFeedback(
  WidgetTester tester,
  Row row,
  int index,
  LearningFrameCapture capture,
  Map<String, Object?> sample,
) async {
  final spelling = index % 3 == 2;
  if (spelling) {
    await tester.ensureVisible(spellingInput());
    await tester.enterText(spellingInput(), row['word'] as String);
    expect(
      tester.widget<TextField>(spellingInput()).controller!.text,
      row['word'],
    );
  }
  final choice = spelling
      ? find.widgetWithText(FilledButton, 'Submit')
      : meaningButton(row);
  await tester.ensureVisible(choice);
  expect(choice.hitTestable(), findsOneWidget);
  final next = find.widgetWithText(FilledButton, 'Continue');
  await capture.stage('feedback-$index', () async {
    final watch = Stopwatch()..start();
    sample['feedbackStartMicros'] = developer.Timeline.now;
    await tester.tap(choice);
    await profileUntil(tester, () => enabled(tester, next));
    sample['feedbackRenderedMicros'] = watch.elapsedMicroseconds;
    await tester.ensureVisible(next);
    expect(next.hitTestable(), findsOneWidget);
    sample['feedbackReadyMicros'] = watch.elapsedMicroseconds;
  });
}

Future<void> captureRepeatedMixed({
  required WidgetTester tester,
  required AppState state,
  required Database sql,
  required LearningFrameCapture capture,
  required List<Row> targets,
  required List<Map<String, Object?>> samples,
}) async {
  // This fixture supports all three types; missing-content fallback is a separate test.
  expect(
    targets.every(
      (r) =>
          (r['word'] as String).trim().isNotEmpty &&
          targetMeaning(r).isNotEmpty,
    ),
    isTrue,
  );
  expect(targets.map(targetMeaning).toSet().length, greaterThanOrEqualTo(3));
  for (var index = 0; index < targets.length - 1; index++) {
    expect(mixedReady(tester, targets[index], index), isTrue);
    final sample = <String, Object?>{
      'index': index,
      'wordId': targets[index]['id'],
      'nextWordId': targets[index + 1]['id'],
      'resolvedQuestionType': mixedTypes[index % 3],
      'nextQuestionType': mixedTypes[(index + 1) % 3],
    };
    if (index % 3 != 0) {
      await captureMixedFeedback(
        tester,
        targets[index],
        index,
        capture,
        sample,
      );
    }
    expect(
      sql.select('SELECT cursor FROM practice_sessions').single['cursor'],
      index,
    );
    expect(
      sql.select('SELECT count(*) n FROM practice_answer_receipts').single['n'],
      index,
    );
    final next = find.widgetWithText(
      FilledButton,
      index % 3 == 0 ? 'Remembered' : 'Continue',
    );
    await tester.ensureVisible(next);
    expect(next.hitTestable(), findsOneWidget);
    await capture.stage('answer-$index', () async {
      final watch = Stopwatch()..start();
      sample['startMicros'] = developer.Timeline.now;
      await tester.tap(next);
      sample['tapReturnedMicros'] = watch.elapsedMicroseconds;
      await profileUntil(
        tester,
        () => mixedReady(tester, targets[index + 1], index + 1),
      );
      sample['renderedMicros'] = watch.elapsedMicroseconds;
      final target = mixedControl(targets[index + 1], index + 1);
      await tester.ensureVisible(target);
      expect(target.hitTestable(), findsOneWidget);
      sample['readyMicros'] = watch.elapsedMicroseconds;
      await state.waitForPracticeSubmission();
      sample['submissionWaitReturnedMicros'] = watch.elapsedMicroseconds;
    });
    final row = sql
        .select('SELECT session_id,cursor,total FROM practice_sessions')
        .single;
    final count = sql
        .select('SELECT count(*) n FROM practice_answer_receipts')
        .single['n'];
    expect(row['cursor'], index + 1);
    expect(row['total'], 50000);
    expect(count, index + 1);
    sample.addAll({
      'observedCursor': row['cursor'],
      'observedReceipts': count,
      'sessionId': row['session_id'],
    });
    samples.add(sample);
  }
}
