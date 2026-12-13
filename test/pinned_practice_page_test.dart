import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/models/practice_question_type.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_support.dart';
import 'package:vocabulary_sleep_app/src/models/practice_pinned_recovery_checkpoint.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_recovery_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/widgets/word_card.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'test_support/pinned_practice_ui_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PinnedPracticeUiHarness h;
  setUp(() async {
    h = PinnedPracticeUiHarness();
    await h.setUp();
  });
  tearDown(() => h.tearDown());
  Future<void> tap(WidgetTester tester, Finder finder) async {
    await h.tap(tester, finder, settle: false);
    await h.settlePinned(tester);
  }

  Future<void> push(WidgetTester tester, Widget page) async {
    await h.mount(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => FilledButton(
            onPressed: () => Navigator.of(
              context,
            ).push(MaterialPageRoute<void>(builder: (_) => page)),
            child: const Text('Open pinned'),
          ),
        ),
      ),
    );
    await h.tap(tester, find.text('Open pinned'), settle: false);
  }

  Future<void> mount(
    WidgetTester tester, {
    PracticeQuestionType mode = PracticeQuestionType.flashcard,
    List<int>? ids,
  }) async {
    final saved = (await tester.runAsync(() => h.pin(mode: mode, ids: ids)))!;
    await push(tester, PracticeSessionPage.pinned(saved));
    await h.settlePinned(tester);
  }

  Finder remember() => find.widgetWithText(FilledButton, 'Remembered');

  testWidgets(
    'committed pinned answers keep the question page mounted while the next read waits',
    (tester) async {
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await mount(tester);
      final list = find
          .descendant(
            of: find.byType(PracticeSessionPage),
            matching: find.byType(ListView),
          )
          .first;
      final original = tester.element(list);
      final gate = Completer<void>();
      h.repository.questionGate = gate;
      try {
        await h.drive(tester, () => tester.tap(remember()), settle: false);
        await tester.runAsync(() async {
          final end = DateTime.now().add(const Duration(seconds: 5));
          while (h.repository.requested.length < 2 &&
              DateTime.now().isBefore(end)) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
            await tester.pump();
          }
        });
        await tester.pump();
        expect(h.repository.requested, hasLength(2));
        expect(
          h.sql
              .select('SELECT question_index FROM practice_answer_receipts')
              .single['question_index'],
          0,
        );
        expect(list, findsOneWidget);
        expect(tester.element(list), same(original));
        expect(find.text('alpha'), findsWidgets);
        expect(tester.widget<FilledButton>(remember()).onPressed, isNull);
      } finally {
        gate.complete();
      }
      await h.settlePinned(tester);
      expect(tester.element(list), same(original));
      expect(find.text('beta'), findsWidgets);
      expect(tester.widget<FilledButton>(remember()).onPressed, isNotNull);
      expect(
        h.sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(1),
      );
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'compact flashcard actions stay reachable with expanded settings',
    (tester) async {
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await mount(tester);
      await tap(
        tester,
        find.byKey(const ValueKey('practice-session-settings-toggle')),
      );
      final notYet = find.widgetWithText(OutlinedButton, 'Not yet');
      expect(remember(), findsOneWidget);
      expect(remember().hitTestable(), findsOneWidget);
      expect(notYet.hitTestable(), findsOneWidget);
      expect(tester.getSize(remember()).height, greaterThanOrEqualTo(48));
      expect(tester.getSize(notYet).height, greaterThanOrEqualTo(48));

      // Tap directly, so the regression cannot be masked by ensureVisible.
      await h.drive(tester, () => tester.tap(remember()), settle: false);
      await h.settlePinned(tester);
      expect(remember().hitTestable(), findsOneWidget);
      expect(
        h.sql
            .select('SELECT question_index FROM practice_answer_receipts')
            .single['question_index'],
        0,
      );
      final checkpoint = (await tester.runAsync(
        () => h.state.readPinnedPracticeRecovery('pinned'),
      ))!;
      expect(checkpoint.cursor, 1);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'compact localized actions stay reachable after revealing a long gloss',
    (tester) async {
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      h.state.setUiLanguage('fr');
      final gloss = List.filled(
        32,
        'Une définition avec plusieurs exemples.',
      ).join(' ');
      h.edit(0, 'alpha', gloss, 1);
      await mount(tester);
      final i18n = AppI18n('fr');
      await tap(
        tester,
        find.text(
          i18n.t('inline.ui.pages.practice_session_page.reveal_answer_1acf1b'),
        ),
      );
      final card = tester.widget<WordCard>(find.byType(WordCard));
      expect(card.revealPracticeAnswer, isTrue);
      expect(card.word.displayMeaning, gloss);
      final notYet = find.widgetWithText(
        OutlinedButton,
        i18n.t('inline.ui.pages.practice_session_page.not_yet_b8d1a5'),
      );
      expect(notYet.hitTestable(), findsOneWidget);
      await h.drive(tester, () => tester.tap(notYet), settle: false);
      await h.settlePinned(tester);
      expect(
        h.sql
            .select(
              r"SELECT json_extract(payload,'$.remembered') AS remembered FROM practice_answer_receipts",
            )
            .single['remembered'],
        0,
      );
      expect(notYet.hitTestable(), findsOneWidget);
      await h.disposeUi(tester);
    },
  );

  testWidgets('compact inline feedback starts in view and commits once', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      tester.view.physicalSize = const Size(320, 667);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await mount(tester);
      await tap(
        tester,
        find.byKey(const ValueKey('practice-session-settings-toggle')),
      );
      await tap(
        tester,
        find.byKey(const ValueKey('practice-answer-feedback-switch')),
      );
      await h.drive(tester, () => tester.tap(remember()), settle: false);
      await h.settlePinned(tester);
      final i18n = AppI18n('en');
      expect(
        find
            .text(
              i18n.t('inline.ui.pages.practice_session_page.nice_work_02e5d7'),
            )
            .hitTestable(),
        findsOneWidget,
      );
      expect(remember(), findsNothing);
      expect(h.sql.select('SELECT * FROM practice_answer_receipts'), isEmpty);
      await tap(
        tester,
        find.widgetWithText(
          FilledButton,
          i18n.t('inline.ui.pages.practice_session_page.next_word_21fddc'),
        ),
      );
      expect(
        h.sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(1),
      );
      expect(remember().hitTestable(), findsOneWidget);
      await h.disposeUi(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
    'mixed rotates all modes across background and resumes without duplicate answers',
    (tester) async {
      await mount(tester, mode: PracticeQuestionType.mixed);
      await tap(tester, remember());
      await h.drive(tester, () {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      });
      await h.drive(tester, () {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      });
      expect(
        h.sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(1),
      );
      await tap(tester, find.widgetWithText(FilledButton, 'second'));
      await tap(
        tester,
        find.widgetWithText(
          FilledButton,
          AppI18n('en').t('toolbox.breathing.continue_select'),
        ),
      );
      await h.drive(
        tester,
        () => tester.enterText(
          find.byKey(const ValueKey('practice-spelling-input')),
          'GAMMA',
        ),
      );
      await tap(
        tester,
        find.widgetWithText(
          FilledButton,
          AppI18n(
            'en',
          ).t('inline.ui.pages.practice_session_page.submit_4bdd5b'),
        ),
      );
      await tap(
        tester,
        find.widgetWithText(
          FilledButton,
          AppI18n('en').t('toolbox.breathing.continue_select'),
        ),
      );
      final checkpoint = (await tester.runAsync(
        () => h.state.readPinnedPracticeRecovery('pinned'),
      ))!;
      expect(checkpoint.cursor, 3);
      expect(checkpoint.status, 'completed');
      final outcome = (await tester.runAsync(
        () => h.state.readPinnedPracticeOutcome(checkpoint),
      ))!;
      expect(outcome.objectiveCorrect, 2);
      expect(
        h.sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(3),
      );
      expect(h.repository.requested.toSet(), {PracticeQuestionType.mixed});
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'mode change persists at same cursor and restores fixed spelling after exit',
    (tester) async {
      await mount(tester);
      await tap(
        tester,
        find.byKey(const ValueKey('practice-session-settings-toggle')),
      );
      await tap(
        tester,
        find.widgetWithText(
          ChoiceChip,
          practiceQuestionTypeLabel(
            AppI18n('en'),
            PracticeQuestionType.spelling,
          ),
        ),
      );
      final changed = (await tester.runAsync(
        () => h.state.readPinnedPracticeRecovery('pinned'),
      ))!;
      expect(changed.cursor, 0);
      expect(
        PracticeSessionPreferences.fromJsonValue(
          changed.view,
        ).defaultQuestionType,
        PracticeQuestionType.spelling,
      );
      expect(h.sql.select('SELECT * FROM practice_answer_receipts'), isEmpty);
      await h.drive(tester, () => tester.pageBack());
      h.edit(0, 'changed', 'current text differs', 1);
      final saved = (await tester.runAsync(
        () => h.state.readPinnedPracticeRecovery('pinned'),
      ))!;
      expect(saved.status, 'paused');
      await h.drive(tester, () {
        Navigator.of(tester.element(find.text('Open pinned'))).push(
          MaterialPageRoute<void>(
            builder: (_) => PracticeSessionPage.pinned(saved),
          ),
        );
      }, settle: false);
      await h.settlePinned(tester);
      expect(
        find.byKey(const ValueKey('practice-spelling-input')),
        findsOneWidget,
      );
      await h.drive(
        tester,
        () => tester.enterText(
          find.byKey(const ValueKey('practice-spelling-input')),
          'ALPHA',
        ),
      );
      await tap(
        tester,
        find.widgetWithText(
          FilledButton,
          AppI18n(
            'en',
          ).t('inline.ui.pages.practice_session_page.submit_4bdd5b'),
        ),
      );
      await tap(
        tester,
        find.widgetWithText(
          FilledButton,
          AppI18n('en').t('toolbox.breathing.continue_select'),
        ),
      );
      final after = (await tester.runAsync(
        () => h.state.readPinnedPracticeRecovery('pinned'),
      ))!;
      expect(after.cursor, 1);
      expect(after.contentSnapshot.id, saved.contentSnapshot.id);
      final outcome = (await tester.runAsync(
        () => h.state.readPinnedPracticeOutcome(after),
      ))!;
      expect(outcome.objectiveCorrect, 1);
      expect(
        h.sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(1),
      );
      await h.disposeUi(tester);
    },
  );

  Future<PracticePinnedRecoveryCheckpoint> completed(
    WidgetTester tester, {
    List<int>? ids,
  }) async => (await tester.runAsync(() async {
    final saved = await h.pin(ids: ids);
    final controller = await h.state.openPinnedPracticeSession(saved.sessionId);
    try {
      await controller.prepare();
      while (controller.question != null) {
        await controller.submit(
          PracticeSessionSubmission(
            question: controller.question!,
            entry: controller.currentWord!,
            remembered: controller.checkpoint.cursor != 0,
            recoveryView: saved.view,
            createdAt: DateTime.now(),
            questionType: 'flashcard',
            contentSnapshotId: saved.contentSnapshot.id,
          ),
        );
      }
      return controller.checkpoint;
    } finally {
      await controller.close();
    }
  }))!;

  testWidgets(
    'recovery opens pinned content, finishes, and retries historical weak subset',
    (tester) async {
      await tester.runAsync(() => h.pin());
      await h.mount(tester, const PracticeRecoveryPage());
      await tap(
        tester,
        find.byKey(const ValueKey('practice-recovery-resume-pinned')),
      );
      expect(find.text('alpha'), findsWidgets);
      await tap(
        tester,
        find.widgetWithText(
          OutlinedButton,
          AppI18n(
            'en',
          ).t('inline.ui.pages.practice_session_page.not_yet_b8d1a5'),
        ),
      );
      await tap(tester, remember());
      await tap(tester, remember());
      expect(
        find.byKey(const ValueKey('practice-session-result')),
        findsOneWidget,
      );
      expect(
        find.text('3 answers · 3 entries · 1 to strengthen'),
        findsOneWidget,
      );
      h.edit(0, 'changed', 'changed meaning', 1);
      await tap(
        tester,
        find.byKey(const ValueKey('practice-result-reinforce')),
      );
      final page = tester.widget<PracticeSessionPage>(
        find.byType(PracticeSessionPage),
      );
      expect(page.words, isEmpty);
      expect(page.pinnedSession!.contentSnapshot.length, 1);
      expect(find.text('alpha'), findsWidgets);
      await tap(tester, remember());
      expect(
        h.sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(4),
      );
      expect(
        h.sql.select('SELECT * FROM v2_practice_content_forks'),
        hasLength(1),
      );
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'save retry preserves one receipt; subsequent question failure retries only reads',
    (tester) async {
      await mount(tester, ids: h.words.take(2).map((w) => w.id!).toList());
      h.sql.execute(
        "CREATE TRIGGER fail_pinned_answer BEFORE INSERT ON practice_answer_receipts BEGIN SELECT RAISE(ABORT,'injected UI save failure'); END",
      );
      await tap(tester, remember());
      final i18n = AppI18n('en');
      expect(find.text(i18n.t('practice.session.save.failed')), findsOneWidget);
      expect(h.sql.select('SELECT * FROM practice_answer_receipts'), isEmpty);
      h.sql.execute('DROP TRIGGER fail_pinned_answer');
      h.repository.failQuestion = true;
      await tap(
        tester,
        find.widgetWithText(TextButton, i18n.t('practice.session.save.retry')),
      );
      expect(
        find.byKey(const ValueKey('practice-preparation-failed')),
        findsOneWidget,
      );
      expect(
        h.sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(1),
      );
      h.repository.failQuestion = false;
      await tap(
        tester,
        find.byKey(const ValueKey('practice-preparation-retry')),
      );
      expect(find.text('beta'), findsWidgets);
      expect(
        h.sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(1),
      );
      await tap(tester, remember());
      expect(h.sql.select('SELECT * FROM word_memory_events'), hasLength(2));
      await h.disposeUi(tester);
    },
  );

  testWidgets('choice answers use fixed meaning and durable objective totals', (
    tester,
  ) async {
    await mount(tester, mode: PracticeQuestionType.meaningChoice);
    h.edit(0, 'changed', 'wrong current meaning', 1);
    await tap(tester, find.widgetWithText(FilledButton, 'first'));
    await tap(
      tester,
      find.widgetWithText(
        FilledButton,
        AppI18n('en').t('toolbox.breathing.continue_select'),
      ),
    );
    final checkpoint = (await tester.runAsync(
      () => h.state.readPinnedPracticeRecovery('pinned'),
    ))!;
    expect(checkpoint.cursor, 1);
    final outcome = (await tester.runAsync(
      () => h.state.readPinnedPracticeOutcome(checkpoint),
    ))!;
    expect(outcome.objectiveCorrect, 1);
    await h.drive(tester, () => tester.pageBack());
    final paused = (await tester.runAsync(
      () => h.state.readPinnedPracticeRecovery('pinned'),
    ))!;
    expect(paused.status, 'paused');
    await h.disposeUi(tester);
  });

  testWidgets(
    'language change during preparation discards stale question; disposal pauses',
    (tester) async {
      final saved = (await tester.runAsync(() => h.pin()))!;
      final gate = Completer<void>();
      h.repository.questionGate = gate;
      await push(tester, PracticeSessionPage.pinned(saved));
      await tester.runAsync(() async {
        while (h.repository.requested.isEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        h.state.setUiLanguage('ja');
        gate.complete();
      });
      await h.settlePinned(tester);
      expect(h.repository.requested, hasLength(2));
      await h.drive(tester, () => tester.pageBack());
      final paused = (await tester.runAsync(
        () => h.state.readPinnedPracticeRecovery('pinned'),
      ))!;
      expect(paused.status, 'paused');
      expect(paused.cursor, 0);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'retry after fork registration failure reuses one cloned queue and session',
    (tester) async {
      final saved = await completed(
        tester,
        ids: [h.words[0].id!, h.words[0].id!, h.words[1].id!],
      );
      await push(tester, PracticeSessionPage.pinned(saved));
      await h.settlePinned(tester);
      h.state.prepareError = StateError(
        'injected registration failure after clone',
      );
      await h.drive(
        tester,
        () => tester.scrollUntilVisible(
          find.byKey(const ValueKey('practice-result-repeat')),
          220,
          scrollable: find.byType(Scrollable).first,
        ),
      );
      await tap(tester, find.byKey(const ValueKey('practice-result-repeat')));
      expect(
        find.byKey(const ValueKey('practice-preparation-failed')),
        findsOneWidget,
      );
      final first = h.sql
          .select('SELECT * FROM v2_practice_content_forks')
          .single;
      await tap(
        tester,
        find.byKey(const ValueKey('practice-preparation-retry')),
      );
      expect(
        h.sql.select('SELECT * FROM v2_practice_content_forks'),
        hasLength(1),
      );
      final page = tester.widget<PracticeSessionPage>(
        find.byType(PracticeSessionPage),
      );
      expect(page.pinnedSession!.sessionId, first['request_id']);
      expect(page.pinnedSession!.contentSnapshot.id, first['snapshot_id']);
      expect(page.pinnedSession!.contentSnapshot.length, 3);
      expect(h.sql.select('SELECT * FROM practice_sessions'), hasLength(2));
      await h.disposeUi(tester);
    },
  );

  testWidgets('spelling mode evaluates the pinned lemma after current edits', (
    tester,
  ) async {
    await mount(
      tester,
      mode: PracticeQuestionType.spelling,
      ids: [h.words.first.id!],
    );
    h.edit(0, 'changed', 'different meaning', 1);
    await h.drive(
      tester,
      () => tester.enterText(
        find.byKey(const ValueKey('practice-spelling-input')),
        'ALPHA',
      ),
    );
    await tap(
      tester,
      find.widgetWithText(
        FilledButton,
        AppI18n('en').t('inline.ui.pages.practice_session_page.submit_4bdd5b'),
      ),
    );
    await tap(
      tester,
      find.widgetWithText(
        FilledButton,
        AppI18n('en').t('toolbox.breathing.continue_select'),
      ),
    );
    expect(
      find.byKey(const ValueKey('practice-session-result')),
      findsOneWidget,
    );
    final checkpoint = (await tester.runAsync(
      () => h.state.readPinnedPracticeRecovery('pinned'),
    ))!;
    final outcome = (await tester.runAsync(
      () => h.state.readPinnedPracticeOutcome(checkpoint),
    ))!;
    expect(outcome.objectiveCorrect, 1);
    await h.disposeUi(tester);
  });

  testWidgets(
    'leaving while the prepared question waits cannot publish a disposed page',
    (tester) async {
      final saved = (await tester.runAsync(() => h.pin()))!;
      final gate = Completer<void>();
      h.repository.questionGate = gate;
      await push(tester, PracticeSessionPage.pinned(saved));
      await h.drive(tester, () => tester.pageBack());
      await tester.runAsync(() async {
        gate.complete();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await h.state.waitForPracticeSubmission();
      });
      await tester.pump();
      expect(find.byType(PracticeSessionPage), findsNothing);
      expect(tester.takeException(), isNull);
      final checkpoint = (await tester.runAsync(
        () => h.state.readPinnedPracticeRecovery('pinned'),
      ))!;
      expect(checkpoint.status, 'paused');
      expect(checkpoint.cursor, 0);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'completed result read failure stays on explicit retry without a read loop',
    (tester) async {
      final saved = await completed(tester);
      h.repository.failPreview = true;
      await push(tester, PracticeSessionPage.pinned(saved));
      await h.settlePinned(tester);
      expect(
        find.byKey(const ValueKey('practice-preparation-failed')),
        findsOneWidget,
      );
      expect(h.repository.previewReads, 1);
      await h.drive(tester, () => tester.pump(const Duration(seconds: 1)));
      expect(h.repository.previewReads, 1);
      h.repository.failPreview = false;
      await tap(
        tester,
        find.byKey(const ValueKey('practice-preparation-retry')),
      );
      expect(
        find.byKey(const ValueKey('practice-session-result')),
        findsOneWidget,
      );
      expect(
        h.sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(3),
      );
      await h.disposeUi(tester);
    },
  );

  for (final locale in ['zh', 'en', 'ja', 'de', 'fr', 'es', 'ru']) {
    testWidgets(
      '$locale pinned results fit 375dp with enlarged text and exact counts',
      (tester) async {
        tester.view.physicalSize = const Size(375, 812);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final saved = await completed(tester);
        h.state.setUiLanguage(locale);
        if (locale == 'en' || locale == 'de') {
          await tester.runAsync(h.loadPreviewFont);
        }
        await h.mount(
          tester,
          PracticeSessionPage.pinned(saved),
          textScale: 1.4,
          settle: false,
        );
        await h.settlePinned(tester);
        final countLabel = AppI18n(locale).t(
          'practice.result.counts',
          params: {'attempts': 3, 'unique': 3, 'reinforce': 1},
        );
        expect(find.text(countLabel), findsOneWidget);
        final action = find.byKey(const ValueKey('practice-result-reinforce'));
        await h.drive(
          tester,
          () => tester.scrollUntilVisible(
            action,
            180,
            scrollable: find.byType(Scrollable).first,
          ),
        );
        expect(tester.getSize(action).height, greaterThanOrEqualTo(48));
        expect(tester.takeException(), isNull);
        if (locale == 'en' || locale == 'de') {
          await tester.runAsync(() async {
            final boundary = tester.renderObject<RenderRepaintBoundary>(
              find.byKey(const ValueKey('practice-recovery-capture')),
            );
            final picture = await boundary.toImage(pixelRatio: 1.5);
            try {
              final bytes = await picture.toByteData(
                format: ui.ImageByteFormat.png,
              );
              await File(
                'build/pinned-page-$locale.png',
              ).writeAsBytes(bytes!.buffer.asUint8List());
            } finally {
              picture.dispose();
            }
          });
        }
        await h.disposeUi(tester);
      },
    );
  }
}
