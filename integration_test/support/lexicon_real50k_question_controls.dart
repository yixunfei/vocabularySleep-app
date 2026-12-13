import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/practice_question_type.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_support.dart';

import 'learning_page_profile_support.dart';

final _page = find.byType(PracticeSessionPage);
final _spelling = find.byKey(const ValueKey('practice-spelling-input'));

PracticeQuestionType _resolved(PracticeQuestionType requested, int index) =>
    requested == PracticeQuestionType.mixed
    ? const [
        PracticeQuestionType.flashcard,
        PracticeQuestionType.meaningChoice,
        PracticeQuestionType.spelling,
      ][index % 3]
    : requested;

Finder _button(String caption) => find.widgetWithText(FilledButton, caption);

Future<bool> readyReal50kQuestion(
  WidgetTester tester,
  WordEntry word,
  PracticeQuestionType requested,
  int index,
  int total,
) async {
  final type = _resolved(requested, index);
  final indicator = find.descendant(
    of: _page,
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is LinearProgressIndicator && widget.value == index / total,
    ),
  );
  await profileUntil(tester, () => indicator.evaluate().isNotEmpty);
  final control = switch (type) {
    PracticeQuestionType.flashcard => _button('Remembered'),
    PracticeQuestionType.meaningChoice => _button(practiceMeaningText(word)),
    PracticeQuestionType.spelling => _spelling,
    PracticeQuestionType.mixed => throw StateError('Unresolved fixture type'),
  };
  final scrolled = await _reveal(
    tester,
    control,
    failureContext:
        '${requested.storageValue} item ${index + 1} (${word.word})',
  );
  if (type == PracticeQuestionType.spelling) {
    final input = tester.widget<TextField>(control);
    expect(input.enabled, isTrue);
    expect(input.controller!.text, isEmpty);
    expect(find.text(practiceMeaningText(word)), findsWidgets);
  } else {
    expect(tester.widget<FilledButton>(control).onPressed, isNotNull);
    expect(find.text(word.word), findsWidgets);
  }
  return scrolled;
}

Future<Map<String, Object?>> answerReal50kQuestion(
  WidgetTester tester,
  AppState state, {
  required WordEntry current,
  required WordEntry next,
  required PracticeQuestionType requested,
  required int index,
  required int total,
  required bool remembered,
}) async {
  final resolved = _resolved(requested, index);
  int? evaluationMicros;
  final Finder commit;
  if (resolved == PracticeQuestionType.flashcard) {
    commit = remembered
        ? _button('Remembered')
        : find.widgetWithText(OutlinedButton, 'Not yet');
  } else {
    final Finder submit;
    if (resolved == PracticeQuestionType.spelling) {
      await tester.enterText(
        _spelling,
        remembered ? current.word : 'miss-$index',
      );
      submit = _button('Submit');
    } else {
      submit = _meaningOption(tester, current, remembered);
    }
    await _reveal(tester, submit);
    final evaluation = Stopwatch()..start();
    await tester.tap(submit.hitTestable());
    await profileUntil(tester, () {
      if (resolved == PracticeQuestionType.spelling) {
        return tester.widget<TextField>(_spelling).enabled == false;
      }
      return tester.widget<FilledButton>(submit).onPressed == null;
    });
    commit = _button(remembered ? 'Continue' : 'Continue as weak');
    evaluationMicros = evaluation.elapsedMicroseconds;
  }
  await _reveal(tester, commit);
  final advance = Stopwatch()..start();
  await tester.tap(commit.hitTestable());
  final scrolled = await readyReal50kQuestion(
    tester,
    next,
    requested,
    index + 1,
    total,
  );
  final interactiveMicros = advance.elapsedMicroseconds;
  await state.waitForPracticeSubmission();
  return {
    'index': index,
    'wordId': current.id,
    'resolvedType': resolved.storageValue,
    'nextType': _resolved(requested, index + 1).storageValue,
    'remembered': remembered,
    'evaluationMicros': evaluationMicros,
    'interactiveMicros': interactiveMicros,
    'settledMicros': advance.elapsedMicroseconds,
    'nextScrolled': scrolled,
  };
}

Finder _meaningOption(WidgetTester tester, WordEntry word, bool correct) {
  final description = practiceMeaningText(word);
  final options = tester
      .widgetList<FilledButton>(
        find.descendant(of: _page, matching: find.byType(FilledButton)),
      )
      .map((button) => button.child)
      .whereType<Align>()
      .map((child) => child.child)
      .whereType<Text>()
      .map((label) => label.data!)
      .toList();
  expect(options.toSet(), hasLength(4));
  expect(options, contains(description));
  return _button(
    correct ? description : options.firstWhere((v) => v != description),
  );
}

Future<void> tapReal50kControl(
  WidgetTester tester,
  Finder finder, {
  Finder? within,
}) async {
  await _reveal(tester, finder, within: within);
  await tester.tap(finder.hitTestable());
}

Future<bool> _reveal(
  WidgetTester tester,
  Finder finder, {
  Finder? within,
  String? failureContext,
}) async {
  if (finder.hitTestable().evaluate().length == 1) return false;
  if (finder.evaluate().isEmpty) {
    final scrollable = find.descendant(
      of: within ?? _page,
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(finder, 180, scrollable: scrollable.first);
  } else {
    await tester.ensureVisible(finder);
  }
  await tester.pump();
  final scrollable = find.descendant(
    of: within ?? _page,
    matching: find.byType(Scrollable),
  );
  bool outsideVerticalExtent() => tester
      .stateList<ScrollableState>(scrollable)
      .any(
        (state) =>
            state.position.axis == Axis.vertical && state.position.outOfRange,
      );

  if (finder.hitTestable().evaluate().isEmpty && outsideVerticalExtent()) {
    // On a question change, EditableText's reveal can run before the list's
    // new extents are applied. Count the correction in the measured wait.
    debugPrint('Waiting for scroll extents on $failureContext.');
    await profileUntil(
      tester,
      () => !outsideVerticalExtent(),
      timeout: const Duration(seconds: 1),
    );
    if (finder.hitTestable().evaluate().isEmpty) {
      await tester.ensureVisible(finder);
      await tester.pump();
    }
  }
  if (finder.hitTestable().evaluate().length != 1 && failureContext != null) {
    final page = tester.element(_page);
    final positions = [
      for (final state in tester.stateList<ScrollableState>(scrollable))
        (
          offset: state.position.pixels,
          max: state.position.maxScrollExtent,
          height: state.position.viewportDimension,
        ),
    ];
    debugPrint(
      'Unreachable $failureContext. '
      'Control: ${finder.evaluate().length == 1 ? tester.getRect(finder) : null}. '
      'Scroll: $positions. Insets: ${MediaQuery.viewInsetsOf(page)}. '
      'Text at 16: ${MediaQuery.textScalerOf(page).scale(16)}.',
    );
  }
  expect(finder.hitTestable(), findsOneWidget);
  return true;
}
