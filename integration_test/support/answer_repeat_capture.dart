import 'dart:developer' as developer;
import 'package:flutter/material.dart' show FilledButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'learning_frame_capture.dart';
import 'learning_page_profile_support.dart';

Future<void> captureRepeatedAnswers({
  required WidgetTester tester,
  required AppState state,
  required Database sql,
  required LearningFrameCapture capture,
  required List<Row> targets,
  required List<Map<String, Object?>> samples,
}) async {
  final button = find.widgetWithText(FilledButton, 'Remembered');
  for (var index = 0; index < targets.length - 1; index++) {
    expect(answerEnabled(tester), isTrue);
    expect(
      find.text(targets[index]['word'] as String).hitTestable(),
      findsWidgets,
    );
    await tester.ensureVisible(button);
    expect(button.hitTestable(), findsOneWidget);
    final sample = <String, Object?>{
      'index': index,
      'wordId': targets[index]['id'],
      'nextWordId': targets[index + 1]['id'],
    };
    await capture.stage('answer-$index', () async {
      final watch = Stopwatch()..start();
      sample['startMicros'] = developer.Timeline.now;
      await tester.tap(button);
      sample['tapReturnedMicros'] = watch.elapsedMicroseconds;
      await profileUntil(
        tester,
        () =>
            answerEnabled(tester) &&
            button.hitTestable().evaluate().length == 1 &&
            find
                .text(targets[index + 1]['word'] as String)
                .hitTestable()
                .evaluate()
                .isNotEmpty,
      );
      sample['readyMicros'] = watch.elapsedMicroseconds;
      await state.waitForPracticeSubmission();
      sample['submissionWaitReturnedMicros'] = watch.elapsedMicroseconds;
    });
    // Database verification never belongs to the measured UI interval.
    final row = sql
        .select('SELECT session_id,cursor,total FROM practice_sessions')
        .single;
    expect(row['cursor'], index + 1);
    expect(row['total'], 50000);
    final receipts = sql
        .select('SELECT count(*) n FROM practice_answer_receipts')
        .single['n'];
    expect(receipts, index + 1);
    sample['observedCursor'] = row['cursor'];
    sample['observedReceipts'] = receipts;
    sample['sessionId'] = row['session_id'];
    samples.add(sample);
  }
}
