import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/practice_question_type.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_content_policy.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'learning_page_profile_support.dart';

// A new client replaces Flutter's intentional _lastConnection cache. This
// client has no widget/context references; unexpected callbacks still fail.
void handOffProfileTextInput(int viewId) {
  TextInput.attach(
    _HeapProbeTextInputClient(),
    TextInputConfiguration(viewId: viewId),
  ).close();
}

class _HeapProbeTextInputClient implements TextInputClient {
  @override
  TextEditingValue get currentTextEditingValue => TextEditingValue.empty;
  @override
  AutofillScope? get currentAutofillScope => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

PracticeQuestionType profileQuestionType({bool allowMixed = false}) {
  final raw = Platform.environment['PROFILE_QUESTION_TYPE'] ?? 'flashcard';
  return PracticeQuestionType.values.firstWhere(
    (type) =>
        type.storageValue == raw &&
        (allowMixed || type != PracticeQuestionType.mixed),
    orElse: () => throw StateError('Unsupported profile question type: $raw'),
  );
}

bool objectiveReady(
  WidgetTester tester,
  WordEntry word,
  PracticeQuestionType type,
) {
  if (type == PracticeQuestionType.meaningChoice) {
    final button = find.widgetWithText(
      FilledButton,
      word.displayMeaning.trim(),
    );
    return find.text(word.word).evaluate().isNotEmpty &&
        button.evaluate().length == 1 &&
        tester.widget<FilledButton>(button).onPressed != null;
  }
  final field = find.byKey(const ValueKey('practice-spelling-input'));
  return field.evaluate().length == 1 &&
      tester.widget<TextField>(field).enabled == true &&
      find.text(word.displayMeaning.trim()).evaluate().isNotEmpty;
}

Future<void> profileTap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pump(const Duration(milliseconds: 16));
  await tester.tap(target);
}

Future<int> judgeObjective(
  WidgetTester tester,
  WordEntry word,
  PracticeQuestionType type,
) async {
  final Finder target;
  if (type == PracticeQuestionType.spelling) {
    final field = find.byKey(const ValueKey('practice-spelling-input'));
    await tester.ensureVisible(field);
    await tester.enterText(field, word.word);
    expect(tester.widget<TextField>(field).controller!.text, word.word);
    target = find.widgetWithText(FilledButton, 'Submit');
  } else {
    target = find.widgetWithText(FilledButton, word.displayMeaning.trim());
  }
  await tester.ensureVisible(target);
  await tester.pump(const Duration(milliseconds: 16));
  final watch = Stopwatch()..start();
  await tester.tap(target);
  await profileUntil(
    tester,
    () => find.widgetWithText(FilledButton, 'Continue').evaluate().isNotEmpty,
  );
  return watch.elapsedMicroseconds;
}

// Separate stack frame prevents cached Finders contaminating post-route GC.
Future<(int, int, int, int)> runObjectiveProfileRound(
  WidgetTester tester,
  AppState state,
  int round,
  PracticeQuestionType type,
) async {
  final words = <WordEntry>[];
  final meanings = <String>{};
  for (final word in state.words.skip(1600 + round * 4)) {
    final meaning = normalizePracticeText(word.displayMeaning);
    if (meaning.isNotEmpty &&
        normalizePracticeText(word.word).isNotEmpty &&
        meanings.add(meaning)) {
      words.add(word);
    }
    if (words.length == 3) break;
  }
  expect(words, hasLength(3));
  expect(
    words.every((word) => PracticeContentPolicy(words).gap(word, type) == null),
    isTrue,
  );
  final nav = Navigator.of(
    tester.element(find.byKey(const ValueKey('practice-free-entry'))),
  );
  final enter = Stopwatch()..start();
  nav.push(
    MaterialPageRoute<void>(
      builder: (_) => PracticeSessionPage(title: 'Profile', words: words),
    ),
  );
  await profileUntil(tester, () => objectiveReady(tester, words.first, type));
  await state.waitForPracticeSubmission();
  await tester.pump(const Duration(milliseconds: 16));
  final enterMicros = enter.elapsedMicroseconds;
  final judgeMicros = await judgeObjective(tester, words.first, type);
  final button = find.widgetWithText(FilledButton, 'Continue');
  await tester.ensureVisible(button);
  await tester.pump(const Duration(milliseconds: 16));
  final answer = Stopwatch()..start();
  await tester.tap(button);
  await profileUntil(tester, () => objectiveReady(tester, words[1], type));
  await tester.pump(const Duration(milliseconds: 16));
  final answerMicros = answer.elapsedMicroseconds;
  for (final word in words.skip(1)) {
    await judgeObjective(tester, word, type);
    await profileTap(tester, find.widgetWithText(FilledButton, 'Continue'));
    if (word != words.last) {
      await profileUntil(
        tester,
        () => objectiveReady(tester, words.last, type),
      );
    }
  }
  await profileUntil(
    tester,
    () => find
        .byKey(const ValueKey('practice-session-result'))
        .evaluate()
        .isNotEmpty,
  );
  expect(state.practiceSessionHistory.length, round + 1);
  final exit = Stopwatch()..start();
  nav.pop();
  await profileUntil(
    tester,
    () => find.byType(PracticeSessionPage).evaluate().isEmpty,
  );
  await tester.pump(const Duration(milliseconds: 400));
  if (type == PracticeQuestionType.spelling) {
    // enterText/showKeyboard retains its last EditableTextState in the test
    // binding after disposal. Clear only that proven unmounted test reference.
    expect(tester.binding.focusedEditable?.mounted ?? false, isFalse);
    tester.binding.focusedEditable = null;
  }
  return (enterMicros, answerMicros, exit.elapsedMicroseconds, judgeMicros);
}
