import 'dart:developer' as developer;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'learning_frame_capture.dart';
import 'learning_page_profile_support.dart';

Finder homeControl(String key) => find.byKey(ValueKey(key));
bool homeButtonReady(WidgetTester tester, String key) {
  final button = homeControl(key);
  return button.evaluate().length == 1 &&
      tester.widget<FilledButton>(button).onPressed != null &&
      button.hitTestable().evaluate().length == 1;
}

bool practiceHomeReady(WidgetTester tester, String summary) =>
    homeButtonReady(tester, 'practice-today-start') &&
    find.byKey(const ValueKey('practice-today-summary')).evaluate().length ==
        1 &&
    tester.widget<Text>(homeControl('practice-today-summary')).data == summary;
bool studyHomeReady(WidgetTester tester, String summary) =>
    homeButtonReady(tester, 'study-practice-plan') &&
    find.text(summary).hitTestable().evaluate().isNotEmpty;

Future<Map<String, Object?>> captureHomeTransition({
  required WidgetTester tester,
  required AppState state,
  required LearningFrameCapture capture,
  required String name,
  required Finder trigger,
  required bool Function() ready,
}) async {
  expect(trigger.hitTestable(), findsOneWidget);
  final words = state.words;
  final version = state.wordsVersion;
  final bookId = state.selectedWordbook!.id;
  expect(state.busy || state.wordbookImportActive, isFalse);
  final result = <String, Object?>{
    'name': name,
    'bookId': bookId,
    'wordsVersion': version,
  };
  await capture.stage(name, () async {
    final watch = Stopwatch()..start();
    result['startMicros'] = developer.Timeline.now;
    await tester.tap(trigger);
    result['tapReturnedMicros'] = watch.elapsedMicroseconds;
    await profileUntil(tester, ready);
    result['readyMicros'] = watch.elapsedMicroseconds;
  });
  expect(identical(state.words, words), isTrue);
  expect(state.wordsVersion, version);
  expect(state.selectedWordbook!.id, bookId);
  expect(state.selectedWordbookLoaded, isTrue);
  expect(state.busy || state.wordbookImportActive, isFalse);
  result['sameLoadedScope'] = true;
  return result;
}

Future<void> captureHomeRound({
  required WidgetTester tester,
  required AppState state,
  required LearningFrameCapture capture,
  required String prefix,
  required String summary,
  required List<Map<String, Object?>> samples,
}) async {
  final study = find.widgetWithIcon(
    NavigationDestination,
    Icons.auto_stories_outlined,
  );
  samples.add(
    await captureHomeTransition(
      tester: tester,
      state: state,
      capture: capture,
      name: '$prefix-study',
      trigger: study,
      ready: () => studyHomeReady(tester, summary),
    ),
  );
  samples.add(
    await captureHomeTransition(
      tester: tester,
      state: state,
      capture: capture,
      name: '$prefix-practice',
      trigger: homeControl('study-practice-plan'),
      ready: () => practiceHomeReady(tester, summary),
    ),
  );
}
