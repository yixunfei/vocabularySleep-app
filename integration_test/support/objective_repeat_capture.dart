import 'dart:developer' as developer;
import 'package:flutter/material.dart' show FilledButton, TextField, ValueKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'learning_frame_capture.dart';
import 'learning_page_profile_support.dart';

String targetMeaning(Row row) =>
    (row['primary_gloss'] as String? ?? '').trim().isNotEmpty
    ? (row['primary_gloss'] as String).trim()
    : (row['meaning'] as String).trim();
Finder meaningButton(Row row) =>
    find.widgetWithText(FilledButton, targetMeaning(row));
bool enabled(WidgetTester tester, Finder button) =>
    button.evaluate().length == 1 &&
    tester.widget<FilledButton>(button).onPressed != null;
bool meaningReady(WidgetTester tester, Row row) =>
    find.text(row['word'] as String).evaluate().isNotEmpty &&
    enabled(tester, meaningButton(row));

Finder spellingInput() => find.byKey(const ValueKey('practice-spelling-input'));
bool spellingReady(WidgetTester tester, Row row) {
  final field = spellingInput();
  return field.evaluate().length == 1 &&
      tester.widget<TextField>(field).enabled == true &&
      tester.widget<TextField>(field).controller!.text.isEmpty &&
      find.text(targetMeaning(row)).evaluate().isNotEmpty &&
      enabled(tester, find.widgetWithText(FilledButton, 'Submit'));
}

Future<void> captureRepeatedObjectives({
  required WidgetTester tester,
  required AppState state,
  required Database sql,
  required LearningFrameCapture capture,
  required List<Row> targets,
  required List<Map<String, Object?>> samples,
  bool spelling = false,
}) async {
  final next = find.widgetWithText(FilledButton, 'Continue');
  bool ready(Row row) =>
      spelling ? spellingReady(tester, row) : meaningReady(tester, row);
  for (var index = 0; index < targets.length - 1; index++) {
    expect(ready(targets[index]), isTrue);
    if (spelling) {
      await tester.ensureVisible(spellingInput());
      await tester.enterText(spellingInput(), targets[index]['word'] as String);
      expect(
        tester.widget<TextField>(spellingInput()).controller!.text,
        targets[index]['word'],
      );
    }
    final choice = spelling
        ? find.widgetWithText(FilledButton, 'Submit')
        : meaningButton(targets[index]);
    await tester.ensureVisible(choice);
    expect(choice.hitTestable(), findsOneWidget);
    final sample = <String, Object?>{
      'index': index,
      'wordId': targets[index]['id'],
      'nextWordId': targets[index + 1]['id'],
    };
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
    // Judging alone must not advance or persist the answer.
    expect(
      sql.select('SELECT cursor FROM practice_sessions').single['cursor'],
      index,
    );
    expect(
      sql.select('SELECT count(*) n FROM practice_answer_receipts').single['n'],
      index,
    );
    await capture.stage('answer-$index', () async {
      final watch = Stopwatch()..start();
      sample['startMicros'] = developer.Timeline.now;
      await tester.tap(next);
      sample['tapReturnedMicros'] = watch.elapsedMicroseconds;
      await profileUntil(tester, () => ready(targets[index + 1]));
      sample['renderedMicros'] = watch.elapsedMicroseconds;
      final target = spelling
          ? spellingInput()
          : meaningButton(targets[index + 1]);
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
