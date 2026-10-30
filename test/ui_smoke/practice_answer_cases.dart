part of '../ui_smoke_test.dart';

const _answerWords = <WordEntry>[
  WordEntry(id: 31, wordbookId: 1, word: 'alpha', meaning: 'first'),
  WordEntry(id: 32, wordbookId: 1, word: 'bravo', meaning: 'second'),
];

_FakeAppState _answerState({bool feedback = true}) {
  return _FakeAppState.sample(
      uiLanguage: 'en',
      practiceTodaySessions: 0,
      practiceTodayReviewed: 0,
      practiceTodayRemembered: 0,
      practiceTotalSessions: 0,
      practiceTotalReviewed: 0,
      practiceTotalRemembered: 0,
      recentRememberedEntries: const [],
      recentWeakEntries: const [],
    )
    .._practiceSessionHistory = []
    ..updatePracticeSessionPreferences(showAnswerFeedbackDialog: feedback);
}

Future<VoidCallback> _answerAction(WidgetTester tester, String label) async {
  final finder = find.widgetWithText(FilledButton, label);
  await tester.scrollUntilVisible(
    finder,
    180,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  return tester.widget<FilledButton>(finder).onPressed!;
}

void _registerPracticeAnswerCases() {
  _registerQuestionRevisionCases();
  _registerAnswerConfirmationCases();
  _registerLegacyAnswerCases();
  _registerSpellingAnswerCases();
}

void _registerQuestionRevisionCases() {
  testWidgets('answer baseline changed question mode invalidates old action', (
    tester,
  ) async {
    final state = _answerState(feedback: false);
    await _pumpPage(
      tester,
      state: state,
      child: const PracticeSessionPage(title: 'Baseline', words: _answerWords),
    );
    final action = await _answerAction(tester, 'Remembered');
    final settings = find.byKey(
      const ValueKey<String>('practice-session-settings-toggle'),
    );
    await tester.scrollUntilVisible(
      settings,
      -180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(settings);
    await tester.pumpAndSettle();
    await tester.tap(settings);
    await tester.pumpAndSettle();
    final mode = find.widgetWithText(ChoiceChip, 'Spelling');
    await tester.ensureVisible(mode);
    await tester.tap(mode);
    await tester.pumpAndSettle();
    action();
    await tester.pumpAndSettle();
    expect(state.practiceTodayReviewed, 0);
    expect(state.practiceTodaySessions, 0);
  });

  testWidgets('answer baseline inline cancel permits a fresh answer', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      final state = _answerState();
      await _pumpPage(
        tester,
        state: state,
        child: const PracticeSessionPage(
          title: 'Baseline',
          words: _answerWords,
        ),
      );
      final action = await _answerAction(tester, 'Remembered');
      action();
      action();
      await tester.pumpAndSettle();
      expect(state.practiceTodayReviewed, 0);
      await tester.scrollUntilVisible(
        find.text('Back'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('Back'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      expect(state.practiceTodayReviewed, 0);
      (await _answerAction(tester, 'Remembered'))();
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Next word'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('Next word'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Next word'));
      await tester.pumpAndSettle();
      expect(state.practiceTodayReviewed, 1);
      expect(state.practiceTodaySessions, 1);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

void _registerAnswerConfirmationCases() {
  testWidgets('answer baseline modal reentry opens only one confirmation', (
    tester,
  ) async {
    final state = _answerState();
    await _pumpPage(
      tester,
      state: state,
      child: const PracticeSessionPage(title: 'Baseline', words: _answerWords),
    );
    final action = await _answerAction(tester, 'Remembered');
    // 同一帧排队的回调，不依赖弹窗出现后的触摸遮挡。
    action();
    action();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog, skipOffstage: false), findsOneWidget);
    expect(state.practiceTodayReviewed, 0);
    await tester.tap(find.text('Next word'));
    await tester.pumpAndSettle();
    expect(state.practiceTodayReviewed, 1);
    expect(state.practiceTodaySessions, 1);
    expect(state.practiceSessionHistory, isEmpty);
  });

  testWidgets(
    'answer baseline stale immediate callback cannot answer next item',
    (tester) async {
      final state = _answerState(feedback: false);
      await _pumpPage(
        tester,
        state: state,
        child: const PracticeSessionPage(
          title: 'Baseline',
          words: _answerWords,
        ),
      );
      final action = await _answerAction(tester, 'Remembered');
      action();
      action();
      await tester.pumpAndSettle();
      expect(state.practiceTodayReviewed, 1);
      expect(state.practiceTodayRemembered, 1);
      expect(state.practiceSessionHistory, isEmpty);
    },
  );

  testWidgets(
    'answer baseline cancel leaves counters unchanged and allows retry',
    (tester) async {
      final state = _answerState();
      await _pumpPage(
        tester,
        state: state,
        child: const PracticeSessionPage(
          title: 'Baseline',
          words: _answerWords,
        ),
      );
      (await _answerAction(tester, 'Remembered'))();
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Back'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      expect(state.practiceTodayReviewed, 0);
      expect(state.practiceTodaySessions, 0);
      (await _answerAction(tester, 'Remembered'))();
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Next word'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Next word'));
      await tester.pumpAndSettle();
      expect(state.practiceTodayReviewed, 1);
    },
  );

  testWidgets('answer baseline disabled module ignores pending confirmation', (
    tester,
  ) async {
    final state = _answerState();
    await _pumpPage(
      tester,
      state: state,
      child: const PracticeSessionPage(title: 'Baseline', words: _answerWords),
    );
    (await _answerAction(tester, 'Remembered'))();
    await tester.pumpAndSettle();
    state.setModuleEnabled(ModuleIds.practice, false);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Next word'));
    await tester.pumpAndSettle();
    expect(state.practiceTodayReviewed, 0);
    expect(state.practiceTodaySessions, 0);
  });
}

void _registerLegacyAnswerCases() {
  testWidgets('answer baseline repeated word counts each distinct queue item', (
    tester,
  ) async {
    final state = _answerState(feedback: false);
    await _pumpPage(
      tester,
      state: state,
      child: const PracticeSessionPage(
        title: 'Baseline',
        words: [_answerWordsFirst, _answerWordsFirst],
      ),
    );
    (await _answerAction(tester, 'Remembered'))();
    await tester.pumpAndSettle();
    (await _answerAction(tester, 'Remembered'))();
    await tester.pumpAndSettle();
    expect(state.practiceTodayReviewed, 2);
    expect(state.practiceTodaySessions, 1);
    expect(state.practiceSessionHistory.single.total, 2);
    expect(state.practiceSessionHistory.single.remembered, 2);
  });

  testWidgets(
    'answer baseline transient words and partial exit keep old stats',
    (tester) async {
      final state = _answerState(feedback: false);
      const words = [
        WordEntry(wordbookId: 1, word: 'local'),
        _answerWordsFirst,
      ];
      await _pumpPage(
        tester,
        state: state,
        child: const PracticeSessionPage(title: 'Baseline', words: words),
      );
      (await _answerAction(tester, 'Remembered'))();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(state.practiceTodayReviewed, 1);
      expect(state.practiceTodaySessions, 1);
      expect(state.practiceSessionHistory, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}

const _answerWordsFirst = WordEntry(
  id: 31,
  wordbookId: 1,
  word: 'alpha',
  meaning: 'first',
);

void _registerSpellingAnswerCases() {
  for (final correct in [true, false]) {
    testWidgets('answer baseline spelling correct=$correct commits once', (
      tester,
    ) async {
      final state = _answerState(feedback: false)
        ..updatePracticeSessionPreferences(
          defaultQuestionType: PracticeQuestionType.spelling,
        );
      await _pumpPage(
        tester,
        state: state,
        child: const PracticeSessionPage(
          title: 'Baseline',
          words: _answerWords,
        ),
      );
      final input = find.byType(TextField);
      await tester.ensureVisible(input);
      await tester.enterText(input, correct ? 'alpha' : 'wrong');
      (await _answerAction(tester, 'Submit'))();
      await tester.pumpAndSettle();
      expect(state.practiceTodayReviewed, 0);
      final continueLabel = correct ? 'Continue' : 'Continue as weak';
      final action = await _answerAction(tester, continueLabel);
      action();
      action();
      await tester.pumpAndSettle();
      expect(state.practiceTodayReviewed, 1);
      expect(state.practiceTodayRemembered, correct ? 1 : 0);
      expect(state.practiceSessionHistory, isEmpty);
      if (!correct) {
        expect(state.practiceWeakReasonsForWord(_answerWords.first), [
          'spelling',
        ]);
      }
    });
  }
}
