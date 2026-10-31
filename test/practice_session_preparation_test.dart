import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/core/module_system/module_id.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'test_support/practice_recovery_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PracticeRecoveryHarness h;
  setUp(() async {
    h = PracticeRecoveryHarness();
    await h.setUp();
  });
  tearDown(() async => h.tearDown());

  testWidgets(
    'initial save failure blocks answers until the same session retries',
    (tester) async {
      h.state.prepareError = StateError('injected initial save failure');
      h.state.updatePracticeSessionPreferences(showAnswerFeedbackDialog: false);
      await h.mount(
        tester,
        PracticeSessionPage(title: 'Preparation', words: h.words),
      );
      expect(
        find.byKey(const ValueKey('practice-preparation-failed')),
        findsOneWidget,
      );
      expect(find.widgetWithText(FilledButton, 'Remembered'), findsNothing);
      expect(
        h.sql.select(
          "SELECT name FROM sqlite_master WHERE name='practice_answer_receipts'",
        ),
        isEmpty,
      );
      await h.tap(
        tester,
        find.byKey(const ValueKey('practice-preparation-retry')),
      );
      expect(h.state.preparationIds.length, 2);
      expect(h.state.preparationIds.toSet(), hasLength(1));
      expect(h.sql.select('SELECT * FROM practice_sessions'), hasLength(1));
      await h.tap(tester, find.widgetWithText(FilledButton, 'Remembered'));
      expect(
        h.sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(1),
      );
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    },
  );

  testWidgets('pending preparation exposes loading instead of answer actions', (
    tester,
  ) async {
    final gate = Completer<void>();
    h.state.prepareGate = gate;
    await h.mount(
      tester,
      PracticeSessionPage(title: 'Preparation', words: h.words),
      settle: false,
    );
    expect(
      find.byKey(const ValueKey('practice-preparation-loading')),
      findsOneWidget,
    );
    expect(find.widgetWithText(FilledButton, 'Remembered'), findsNothing);
    expect(
      h.sql.select(
        "SELECT name FROM sqlite_master WHERE name='practice_answer_receipts'",
      ),
      isEmpty,
    );
    gate.complete();
    await h.drive(tester, () {});
    expect(
      find.byKey(const ValueKey('practice-preparation-loading')),
      findsNothing,
    );
    await h.disposeUi(tester);
  });
  testWidgets(
    'unsupported preparation offers return without an endless retry',
    (tester) async {
      h.state.prepareError = UnsupportedError('test storage');
      await h.mount(tester, const Scaffold(body: Text('Home')));
      await h.drive(tester, () {
        unawaited(
          Navigator.of(tester.element(find.text('Home'))).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  PracticeSessionPage(title: 'Unsupported', words: h.words),
            ),
          ),
        );
      });
      expect(
        find.byKey(const ValueKey('practice-preparation-unsupported')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('practice-preparation-retry')),
        findsNothing,
      );
      expect(find.widgetWithText(FilledButton, 'Remembered'), findsNothing);
      await h.tap(
        tester,
        find.byKey(const ValueKey('practice-preparation-back')),
      );
      expect(find.text('Home'), findsOneWidget);
      expect(h.state.preparationIds, hasLength(1));
      await h.disposeUi(tester);
    },
  );

  testWidgets('repeated retry callbacks share one preparation attempt', (
    tester,
  ) async {
    h.state.prepareError = StateError('first attempt');
    await h.mount(tester, PracticeSessionPage(title: 'Retry', words: h.words));
    final retry = tester
        .widget<FilledButton>(
          find.byKey(const ValueKey('practice-preparation-retry')),
        )
        .onPressed!;
    final gate = Completer<void>();
    h.state.prepareGate = gate;
    await h.drive(tester, () {
      retry();
      retry();
    }, settle: false);
    expect(h.state.preparationIds, hasLength(2));
    gate.complete();
    await h.drive(tester, () {});
    expect(h.state.preparationIds.toSet(), hasLength(1));
    expect(h.sql.select('SELECT * FROM practice_sessions'), hasLength(1));
    expect(h.sql.select('SELECT * FROM practice_answer_receipts'), isEmpty);
    await h.disposeUi(tester);
  });

  testWidgets(
    'leaving during preparation pauses only after the snapshot exists',
    (tester) async {
      final gate = Completer<void>();
      h.state.prepareGate = gate;
      await h.mount(tester, const Scaffold(body: Text('Home')));
      await h.drive(tester, () {
        unawaited(
          Navigator.of(tester.element(find.text('Home'))).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  PracticeSessionPage(title: 'Leave', words: h.words),
            ),
          ),
        );
      }, settle: false);
      await h.tap(
        tester,
        find.byKey(const ValueKey('practice-preparation-back')),
      );
      expect(find.text('Home'), findsOneWidget);
      gate.complete();
      await h.drive(tester, () {});
      expect(find.byType(PracticeSessionPage), findsNothing);
      expect(tester.takeException(), isNull);
      expect(h.sql.select('SELECT * FROM practice_answer_receipts'), isEmpty);
      expect(
        h.sql
            .select('SELECT status FROM practice_session_recovery')
            .single['status'],
        'paused',
      );
      await h.disposeUi(tester);
    },
  );

  testWidgets('a restarted round prepares a fresh session before answering', (
    tester,
  ) async {
    h.state.updatePracticeSessionPreferences(showAnswerFeedbackDialog: false);
    await h.mount(
      tester,
      PracticeSessionPage(title: 'Restart', words: [h.words.first]),
    );
    await h.tap(tester, find.widgetWithText(FilledButton, 'Remembered'));
    expect(
      find.byKey(const ValueKey('practice-session-result')),
      findsOneWidget,
    );
    h.state.prepareError = StateError('new round unavailable');
    await h.tap(tester, find.widgetWithText(OutlinedButton, 'Restart'));
    expect(
      find.byKey(const ValueKey('practice-preparation-failed')),
      findsOneWidget,
    );
    expect(h.state.preparationIds.toSet(), hasLength(2));
    expect(
      h.sql.select('SELECT * FROM practice_answer_receipts'),
      hasLength(1),
    );
    await h.tap(
      tester,
      find.byKey(const ValueKey('practice-preparation-retry')),
    );
    expect(h.state.preparationIds.toSet(), hasLength(2));
    await h.tap(tester, find.widgetWithText(FilledButton, 'Remembered'));
    expect(
      h.sql.select('SELECT * FROM practice_answer_receipts'),
      hasLength(2),
    );
    expect(h.state.practiceSessionHistory, hasLength(2));
    await h.disposeUi(tester);
  });

  testWidgets('persisted completed results do not require new preparation', (
    tester,
  ) async {
    await tester.runAsync(() => h.seed(queue: [h.words.first], answered: 1));
    final saved = await tester.runAsync(
      () => h.state.readPracticeRecovery('saved'),
    );
    final attempts = h.state.preparationIds.length;
    h.state.prepareError = StateError('must not prepare completed result');
    await h.mount(tester, PracticeSessionPage.recovered(saved!));
    expect(
      find.byKey(const ValueKey('practice-session-result')),
      findsOneWidget,
    );
    expect(h.state.preparationIds, hasLength(attempts));
    expect(
      h.sql.select('SELECT * FROM practice_answer_receipts'),
      hasLength(1),
    );
    await h.disposeUi(tester);
  });
  testWidgets('re-enabling a mounted practice route starts preparation', (
    tester,
  ) async {
    h.state.setModuleEnabled(ModuleIds.practice, false);
    await h.mount(tester, PracticeSessionPage(title: 'Enable', words: h.words));
    expect(h.state.preparationIds, isEmpty);
    await h.drive(
      tester,
      () => h.state.setModuleEnabled(ModuleIds.practice, true),
    );
    expect(h.state.preparationIds, hasLength(1));
    expect(
      find.byKey(const ValueKey('practice-preparation-loading')),
      findsNothing,
    );
    expect(h.sql.select('SELECT * FROM practice_sessions'), hasLength(1));
    await h.disposeUi(tester);
  });

  testWidgets(
    'disabling during preparation defers input and audio until enabled',
    (tester) async {
      final gate = Completer<void>();
      h.state.prepareGate = gate;
      h.state.updatePracticeSessionPreferences(autoPlayPronunciation: true);
      await h.mount(
        tester,
        PracticeSessionPage(title: 'Disable pending', words: h.words),
        settle: false,
      );
      await h.drive(
        tester,
        () => h.state.setModuleEnabled(ModuleIds.practice, false),
      );
      gate.complete();
      await h.drive(tester, () {});
      expect(h.state.pronunciationRequests, 0);
      await h.drive(
        tester,
        () => h.state.setModuleEnabled(ModuleIds.practice, true),
      );
      expect(
        find.byKey(const ValueKey('practice-preparation-loading')),
        findsNothing,
      );
      expect(h.state.pronunciationRequests, 1);
      expect(h.state.preparationIds, hasLength(1));
      await h.disposeUi(tester);
    },
  );

  for (final language in ['zh', 'en', 'ja', 'de', 'fr', 'es', 'ru']) {
    testWidgets(
      '$language preparation error remains readable and retryable with large text and keyboard',
      (tester) async {
        tester.view.physicalSize = const Size(375, 400);
        tester.view.devicePixelRatio = 1;
        tester.view.viewInsets = const FakeViewPadding(bottom: 160);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetViewInsets);
        h.state.setUiLanguage(language);
        h.state.prepareError = StateError('test preparation failure');
        final semantics = tester.ensureSemantics();
        try {
          await h.mount(
            tester,
            PracticeSessionPage(title: 'Preparation', words: h.words),
            textScale: 2,
          );
          expect(tester.takeException(), isNull);
          expect(
            find.text(
              AppI18n(language).t('practice.session.prepare.retry_hint'),
            ),
            findsOneWidget,
          );
          expect(
            tester.getSemantics(
              find.byKey(const ValueKey('practice-preparation-failed')),
            ),
            isSemantics(isLiveRegion: true),
          );
          final retry = find.byKey(
            const ValueKey('practice-preparation-retry'),
          );
          await tester.ensureVisible(retry);
          await tester.pumpAndSettle();
          expect(tester.getSize(retry).height, greaterThanOrEqualTo(48));
          await h.tap(tester, retry);
          expect(
            find.byKey(const ValueKey('practice-preparation-failed')),
            findsNothing,
          );
          expect(h.sql.select('SELECT * FROM practice_sessions'), hasLength(1));
          expect(tester.takeException(), isNull);
          await h.disposeUi(tester);
        } finally {
          semantics.dispose();
        }
      },
    );
  }
}
