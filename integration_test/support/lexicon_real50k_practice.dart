import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/indexed_word_entries.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_performance_trace.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/app_shell.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_launch_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';

import 'learning_frame_capture.dart';
import 'learning_page_profile_support.dart';
import 'lexicon_real50k_metrics.dart';

Future<Map<String, Object?>> profileReal50kPractice(
  WidgetTester tester,
  AppState state,
  AppDatabaseService database,
  IndexedWordEntries words,
  LexiconReal50kMetrics metrics,
  Map<String, dynamic>? prior, {
  String title = 'ECDICT practice profile',
  Duration preparationTimeout = const Duration(seconds: 45),
  bool checkFullDatabaseIntegrity = true,
  String? answerTimelinePath,
  int answerCount = 1,
  bool captureEngineFrames = false,
}) async {
  final navigator = Navigator.of(tester.element(find.byType(AppShell)));
  final cursor = prior == null ? 0 : 1;
  if (prior == null) {
    await metrics.measure('launchFirstQuestion', () async {
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => PracticeSessionLaunchPage(
            title: title,
            words: words,
            wordbookId: state.selectedWordbook!.id,
          ),
        ),
      );
      await _ready(tester, words[cursor].word, preparationTimeout);
    });
  } else {
    expect(prior['cursor'], 1);
    await metrics.measure('resumeFirstQuestion', () async {
      final entry = find.byKey(const ValueKey('practice-recovery-entry'));
      await profileUntil(
        tester,
        () => entry.evaluate().isNotEmpty,
        timeout: preparationTimeout,
      );
      await _tapReachable(tester, entry);
      final resume = find.byKey(
        ValueKey('practice-recovery-resume-${prior['sessionId']}'),
      );
      await profileUntil(
        tester,
        () => resume.evaluate().isNotEmpty,
        timeout: preparationTimeout,
      );
      await _tapReachable(tester, resume);
      await _ready(tester, words[cursor].word, preparationTimeout);
    });
    final page = tester.widget<PracticeSessionPage>(
      find.byType(PracticeSessionPage),
    );
    expect(page.pinnedSession?.cursor ?? page.recoveredSession?.cursor, cursor);
  }
  final samples = <Map<String, Object>>[];
  Future<void> answerOne(int questionIndex) async {
    final clock = Stopwatch()..start();
    await _tapReachable(tester, _answerButton);
    final tapped = clock.elapsedMicroseconds;
    LearningPerformanceTrace.instant('probe.tap_returned');
    final readiness = await _ready(
      tester,
      words[questionIndex + 1].word,
      preparationTimeout,
      clock,
    );
    final interactiveMicros = clock.elapsedMicroseconds;
    LearningPerformanceTrace.instant('probe.interactive');
    await state.waitForPracticeSubmission();
    samples.add({
      'questionIndex': questionIndex,
      'interactiveMicros': interactiveMicros,
      'settledMicros': clock.elapsedMicroseconds,
      'tapReturnedMicros': tapped,
      'headwordBuiltMicros': readiness.headwordMicros,
      'viewportWorkMicros': readiness.viewportMicros,
      'answerScrollRequired': readiness.scrollRequired,
    });
  }

  Future<void> answer(int questionIndex) => answerTimelinePath == null
      ? answerOne(questionIndex)
      : LearningPerformanceTrace.async(
          'probe.answer',
          () => answerOne(questionIndex),
          arguments: {'questionIndex': questionIndex},
        );

  Future<void> answerAndWait() async {
    await metrics.measure('answerAndNextQuestion', () => answer(cursor));
    for (var offset = 1; offset < answerCount; offset++) {
      await answer(cursor + offset);
    }
  }

  if (answerTimelinePath == null) {
    await answerAndWait();
  } else if (Platform.isAndroid) {
    final frames = captureEngineFrames
        ? (LearningFrameCapture()..start())
        : null;
    late final List<Map<String, Object?>> events;
    try {
      events = await LearningPerformanceTrace.capture(answerAndWait);
      if (frames != null) {
        // Profile frame timings arrive in batches. Flush outside answer samples.
        await tester.pump(const Duration(milliseconds: 1200));
      }
    } finally {
      frames?.stop();
    }
    final capture = {
      'collector': 'dart_isolate',
      'pid': pid,
      'traceEvents': events,
      if (frames != null) 'engineFrames': frames.toJson(),
    };
    await File(answerTimelinePath).writeAsString(jsonEncode(capture));
  } else {
    final binding = tester.binding as IntegrationTestWidgetsFlutterBinding;
    final timeline = await binding.traceTimeline(
      answerAndWait,
      streams: ['Dart'],
    );
    await File(answerTimelinePath).writeAsString(jsonEncode(timeline.toJson()));
  }
  await metrics.measure('exitAndCloseWriter', () async {
    Navigator.of(tester.element(find.byType(PracticeSessionPage))).pop();
    await profileUntil(
      tester,
      () => find.byType(PracticeSessionPage).evaluate().isEmpty,
    );
    await tester.pump(const Duration(milliseconds: 400));
    await state.closePracticePersistence();
  });
  return {
    ..._verifyQueue(
      database.dbPath,
      state.supportsPinnedPracticeContent,
      words.orderedIds,
      cursor + answerCount,
      prior?['sessionId'] as String?,
      checkFullDatabaseIntegrity: checkFullDatabaseIntegrity,
    ),
    if (answerCount > 1) 'answerSamples': samples,
  };
}

Finder get _answerButton => find.widgetWithText(FilledButton, 'Remembered');

Future<void> _showInViewport(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
}

Future<void> _tapReachable(WidgetTester tester, Finder finder) async {
  final target = finder.hitTestable();
  if (target.evaluate().isEmpty) await _showInViewport(tester, finder);
  expect(target, findsOneWidget);
  await tester.tap(target);
}

Future<({int headwordMicros, int viewportMicros, bool scrollRequired})> _ready(
  WidgetTester tester,
  String headword,
  Duration timeout, [
  Stopwatch? answerClock,
]) async {
  final clock = answerClock ?? (Stopwatch()..start());
  final page = find.byType(PracticeSessionPage);
  final visibleWord = find.descendant(
    of: page,
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is Semantics &&
          widget.properties.header == true &&
          widget.properties.label == headword,
    ),
  );
  await profileUntil(
    tester,
    () => page.evaluate().length == 1 && visibleWord.evaluate().isNotEmpty,
    timeout: timeout,
  );
  final built = clock.elapsedMicroseconds;
  final button = _answerButton;
  final target = button.hitTestable();
  final scrollRequired = target.evaluate().isEmpty;
  if (scrollRequired) {
    final scrollable = find
        .descendant(of: page, matching: find.byType(Scrollable))
        .first;
    if (button.evaluate().isEmpty) {
      await tester.scrollUntilVisible(button, 220, scrollable: scrollable);
    }
    await _showInViewport(tester, button);
    if (target.evaluate().isEmpty) {
      // A ListView may build an answer before its center enters the viewport.
      await tester.drag(scrollable, const Offset(0, -180));
      await tester.pump(const Duration(milliseconds: 200));
    }
  }
  final viewportMicros = scrollRequired ? clock.elapsedMicroseconds - built : 0;
  await profileUntil(
    tester,
    () => answerEnabled(tester) && target.evaluate().length == 1,
    timeout: timeout,
  );
  return (
    headwordMicros: built,
    viewportMicros: viewportMicros,
    scrollRequired: scrollRequired,
  );
}

Map<String, Object?> _verifyQueue(
  String path,
  bool canonical,
  List<int> ids,
  int cursor,
  String? expectedSession, {
  required bool checkFullDatabaseIntegrity,
}) {
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    final row = db
        .select('SELECT session_id,total,cursor FROM practice_sessions')
        .single;
    final session = row['session_id'] as String;
    if (expectedSession != null) expect(session, expectedSession);
    expect(row['total'], ids.length);
    expect(row['cursor'], cursor);
    final queue = canonical
        ? db.select(
            'SELECT word_id FROM v2_practice_content_items ORDER BY question_index',
          )
        : db.select(
            'SELECT word_id FROM practice_session_queue WHERE session_id=? ORDER BY question_index',
            [session],
          );
    expect(queue.map((row) => row['word_id']), ids);
    expect(
      db.select('SELECT * FROM practice_answer_receipts'),
      hasLength(cursor),
    );
    expect(db.select('SELECT * FROM word_memory_events'), hasLength(cursor));
    final check = checkFullDatabaseIntegrity
        ? 'integrity_check'
        : 'quick_check';
    expect(db.select('PRAGMA $check').single.values.single, 'ok');
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
    return {
      'sessionId': session,
      'total': ids.length,
      'cursor': cursor,
      'receipts': cursor,
    };
  } finally {
    db.dispose();
  }
}
