import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/models/practice_question_type.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/app_shell.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_launch_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/ui_copy.dart';

import 'learning_page_profile_support.dart';

const _imeTimeout = Duration(minutes: 3);
final _spelling = find.byKey(const ValueKey('practice-spelling-input'));
final _practice = find.byType(PracticeSessionPage);

Map<String, dynamic>? readNativeImeInstall(String root) {
  if (!Platform.isAndroid) throw StateError('Android native IME required');
  final path = File(p.join(root, 'native-ime-install.json'));
  if (!path.existsSync()) return null;
  return jsonDecode(path.readAsStringSync()) as Map<String, dynamic>;
}

Future<void> runLexiconNativeImeProbe(
  WidgetTester tester,
  String root,
  AppState state,
  Map<String, dynamic>? prior,
) async {
  expect(tester.testTextInput.isRegistered, isFalse);
  expect(state.words, hasLength(47));
  expect(state.words.take(2).map((entry) => entry.word), [
    'vacation',
    'travel',
  ]);
  if (prior == null) {
    await _installAndAnswer(tester, root, state);
  } else {
    await _reopen(tester, root, state, prior);
  }
}

Future<void> _installAndAnswer(
  WidgetTester tester,
  String root,
  AppState state,
) async {
  state.updatePracticeSessionPreferences(
    defaultQuestionType: PracticeQuestionType.spelling,
    autoPlayPronunciation: false,
    showAnswerFeedbackDialog: false,
  );
  Navigator.of(tester.element(find.byType(AppShell))).push(
    MaterialPageRoute<void>(
      builder: (_) => PracticeSessionLaunchPage(
        title: state.selectedWordbook!.name,
        words: state.words,
        wordbookId: state.selectedWordbook!.id,
      ),
    ),
  );
  await profileUntil(tester, () => _spelling.evaluate().length == 1);
  await _tapImeStage(tester, _spelling);
  final field = tester.widget<TextField>(_spelling);
  final controller = field.controller!;
  final checkpoint = tester
      .widget<PracticeSessionPage>(_practice)
      .pinnedSession!;
  expect(checkpoint.cursor, 0);
  expect(field.focusNode!.hasFocus, isTrue);
  expect(controller.text, isEmpty);

  final observed = <String>[];
  void observe() {
    if (observed.isEmpty || observed.last != controller.text) {
      observed.add(controller.text);
    }
  }

  final i18n = AppI18n(state.uiLanguage);
  final correct = find.text(
    i18n.t('inline.ui.pages.practice_session_page.correct_spelling_80e1f8'),
  );
  controller.addListener(observe);
  try {
    await _writeImeEvidence(root, 'ready', {
      'sessionId': checkpoint.sessionId,
      'keyboardAction': field.textInputAction!.name,
      'mockTextInputRegistered': tester.testTextInput.isRegistered,
    });
    await profileUntil(
      tester,
      () => correct.evaluate().length == 1,
      timeout: _imeTimeout,
    );
    expect(
      observed.map((value) => value.toLowerCase()),
      containsAllInOrder(['vacatiox', 'vacatio', 'vacation']),
    );
    expect(controller.text.toLowerCase(), 'vacation');
  } finally {
    controller.removeListener(observe);
  }

  final next = find.text(i18n.t('toolbox.breathing.continue_select'));
  if (next.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      next,
      180,
      scrollable: find
          .descendant(of: _practice, matching: find.byType(Scrollable))
          .first,
    );
  }
  await _tapImeStage(tester, next);
  await profileUntil(
    tester,
    () =>
        correct.evaluate().isEmpty &&
        _spelling.evaluate().length == 1 &&
        tester.widget<TextField>(_spelling).controller!.text.isEmpty,
  );
  await state.waitForPracticeSubmission();
  final saved = await state.readPinnedPracticeRecovery(checkpoint.sessionId);
  expect(saved.cursor, 1);
  expect(saved.remembered, 1);
  await _pauseImeSession(tester, state);
  await _writeImeEvidence(root, 'install', {
    'sessionId': checkpoint.sessionId,
    'texts': observed,
    'correctFeedback': true,
    'cursor': saved.cursor,
    'remembered': saved.remembered,
  });
}

Future<void> _reopen(
  WidgetTester tester,
  String root,
  AppState state,
  Map<String, dynamic> prior,
) async {
  final id = prior['sessionId'] as String;
  expect(prior['pid'], isNot(pid));
  expect(prior['cursor'], 1);
  await _openPracticeTab(tester, state);
  final recovery = find.byKey(const ValueKey('practice-recovery-entry'));
  await profileUntil(tester, () => recovery.evaluate().isNotEmpty);
  await _tapImeStage(tester, recovery);
  final resume = find.byKey(ValueKey('practice-recovery-resume-$id'));
  await profileUntil(tester, () => resume.evaluate().isNotEmpty);
  await _tapImeStage(tester, resume);
  await profileUntil(tester, () => _spelling.evaluate().length == 1);
  final saved = tester.widget<PracticeSessionPage>(_practice).pinnedSession!;
  expect(saved.sessionId, id);
  expect(saved.cursor, 1);
  expect(saved.remembered, 1);
  expect(tester.widget<TextField>(_spelling).controller!.text, isEmpty);
  await _pauseImeSession(tester, state);
  await _writeImeEvidence(root, 'reopen', {
    'sessionId': id,
    'cursor': saved.cursor,
    'remembered': saved.remembered,
    'spellingFieldEmpty': true,
  });
}

Future<void> _openPracticeTab(WidgetTester tester, AppState state) async {
  final label = pageLabelPractice(AppI18n(state.uiLanguage));
  final tab = find.byWidgetPredicate(
    (widget) => widget is NavigationDestination && widget.label == label,
  );
  final close = find.byKey(const ValueKey('startup-todo-prompt-close'));
  await tester.pump(const Duration(milliseconds: 300));
  await profileUntil(
    tester,
    () =>
        close.hitTestable().evaluate().isNotEmpty ||
        tab.hitTestable().evaluate().isNotEmpty,
  );
  if (close.hitTestable().evaluate().isNotEmpty) {
    await _tapImeStage(tester, close);
  }
  await profileUntil(tester, () => tab.hitTestable().evaluate().isNotEmpty);
  await _tapImeStage(tester, tab);
}

Future<void> _pauseImeSession(WidgetTester tester, AppState state) async {
  Navigator.of(tester.element(_practice)).pop();
  await profileUntil(tester, () => _practice.evaluate().isEmpty);
  await state.closePracticePersistence();
}

Future<void> _tapImeStage(WidgetTester tester, Finder finder) async {
  if (finder.hitTestable().evaluate().isEmpty) {
    await tester.ensureVisible(finder);
    await tester.pump(const Duration(milliseconds: 200));
  }
  expect(finder.hitTestable(), findsOneWidget);
  await tester.tap(finder.hitTestable());
  await tester.pump(const Duration(milliseconds: 200));
}

Future<void> _writeImeEvidence(
  String root,
  String phase,
  Map<String, Object?> values,
) async {
  final path = p.join(root, 'native-ime-$phase.json');
  final pending = File('$path.tmp');
  await pending.writeAsString(jsonEncode({'pid': pid, ...values}), flush: true);
  await pending.rename(path);
}
