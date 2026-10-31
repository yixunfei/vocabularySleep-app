import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/core/module_system/module_id.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/models/practice_question_type.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_recovery_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'test_support/practice_recovery_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PracticeRecoveryHarness h;
  final i18n = AppI18n('en');
  setUp(() async {
    h = PracticeRecoveryHarness();
    await h.setUp();
  });
  tearDown(() async => h.tearDown());
  Finder resume(String id) =>
      find.byKey(ValueKey('practice-recovery-resume-$id'));
  Finder end(String id) => find.byKey(ValueKey('practice-recovery-end-$id'));
  Future<void> back(WidgetTester tester) => h.drive(tester, () {
    Navigator.of(tester.element(find.byType(PracticeSessionPage))).pop();
  });

  testWidgets(
    'home entry works without a selected book and resumes exact queue after page exit',
    (tester) async {
      const temporary = WordEntry(
        wordbookId: 0,
        word: 'temporary',
        meaning: 'local',
      );
      final queue = [h.words.last, h.words.first, h.words.last, temporary];
      await tester.runAsync(() => h.seed(queue: queue));
      h.state.updatePracticeSessionPreferences(
        defaultQuestionType: PracticeQuestionType.spelling,
        showAnswerFeedbackDialog: true,
      );
      await h.mount(tester, const Scaffold(body: PracticePage()));
      expect(h.state.selectedWordbook, isNull);
      await h.tap(
        tester,
        find.byKey(const ValueKey('practice-recovery-entry')),
      );
      await h.tap(tester, resume('saved'));
      var page = tester.widget<PracticeSessionPage>(
        find.byType(PracticeSessionPage),
      );
      expect(page.recoveredSession!.cursor, 1);
      expect(page.words.map((w) => w.word), queue.map((w) => w.word));
      expect(page.recoveredSession!.view['showAnswerFeedbackDialog'], false);
      expect(
        h.state.practiceDefaultQuestionType,
        PracticeQuestionType.spelling,
      );
      final remembered = find.widgetWithText(FilledButton, 'Remembered');
      await tester.scrollUntilVisible(
        remembered,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await h.tap(tester, remembered);
      expect(
        h.sql.select('SELECT cursor FROM practice_sessions').single['cursor'],
        2,
      );
      expect(h.state.practiceTodayReviewed, 2);
      expect(h.state.practiceTodaySessions, 1);
      await back(tester);
      await h.tap(tester, resume('saved'));
      page = tester.widget<PracticeSessionPage>(
        find.byType(PracticeSessionPage),
      );
      expect(page.recoveredSession!.cursor, 2);
      expect(page.words[2].word, h.words.last.word);
      expect(
        h.sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(2),
      );
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'completed storage restores result directly and new round gets a new identity',
    (tester) async {
      await tester.runAsync(() => h.seed(queue: [h.words.first], answered: 1));
      await h.mount(tester, const PracticeRecoveryPage());
      await h.tap(tester, resume('saved'));
      expect(
        find.byKey(const ValueKey('practice-session-result')),
        findsOneWidget,
      );
      expect(h.state.practiceSessionHistory, hasLength(1));
      expect(h.state.practiceTodaySessions, 1);
      final newRound = find.byKey(const ValueKey('practice-result-repeat'));
      expect(find.widgetWithText(OutlinedButton, 'New round'), findsOneWidget);
      await tester.scrollUntilVisible(
        newRound,
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await h.tap(tester, newRound);
      expect(h.sql.select('SELECT * FROM practice_sessions'), hasLength(2));
      expect(h.state.practiceTodaySessions, 1);
      expect(
        h.sql
            .select(
              "SELECT cursor FROM practice_sessions WHERE session_id='saved'",
            )
            .single['cursor'],
        1,
      );
      expect(
        find.byKey(const ValueKey('practice-session-result')),
        findsNothing,
      );
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'AppState reconstruction and changed current book still restore the original session',
    (tester) async {
      await tester.runAsync(() => h.seed());
      await tester.runAsync(() => h.rebuildState());
      await tester.runAsync(() async {
        await h.state.init();
        final other = h.database.getWordbooks().firstWhere(
          (b) => b.path == 'builtin:task',
        );
        await h.state.selectWordbook(other);
      });
      await h.mount(tester, const PracticeRecoveryPage());
      await h.tap(tester, resume('saved'));
      final page = tester.widget<PracticeSessionPage>(
        find.byType(PracticeSessionPage),
      );
      expect(page.recoveredSession!.cursor, 1);
      expect(page.words.map((w) => w.id), h.words.map((w) => w.id));
      expect(h.state.practiceTodayReviewed, 1);
      expect(h.state.practiceTodaySessions, 1);
      expect(h.sql.select('SELECT * FROM word_memory_events'), hasLength(1));
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'deleted source displays recoverable error and end can be cancelled or confirmed',
    (tester) async {
      await tester.runAsync(() => h.seed());
      h.sql.execute('DELETE FROM words WHERE id=?', [h.words.last.id]);
      await h.mount(tester, const PracticeRecoveryPage());
      await h.tap(tester, resume('saved'));
      expect(find.byType(PracticeSessionPage), findsNothing);
      expect(
        find.text(i18n.t('practice.recovery.resume_failed')),
        findsOneWidget,
      );
      await tester.ensureVisible(end('saved'));
      await h.tap(tester, end('saved'));
      await h.tap(tester, find.text('Cancel'));
      expect(
        h.sql
            .select('SELECT status FROM practice_session_recovery')
            .single['status'],
        'paused',
      );
      h.sql.execute(
        "CREATE TRIGGER fail_end BEFORE UPDATE ON practice_session_recovery BEGIN SELECT RAISE(ABORT,'end failure'); END",
      );
      await h.tap(tester, end('saved'));
      await h.tap(
        tester,
        find.byKey(const ValueKey('practice-recovery-confirm-end')),
      );
      expect(
        find.text(i18n.t('practice.recovery.load_failed')),
        findsOneWidget,
      );
      h.sql.execute('DROP TRIGGER fail_end');
      await h.tap(tester, find.text('Retry'));
      expect(find.byType(PracticeSessionPage), findsNothing);
      expect(
        find.text(i18n.t('practice.recovery.resume_failed')),
        findsNothing,
      );
      await h.tap(tester, end('saved'));
      await h.tap(
        tester,
        find.byKey(const ValueKey('practice-recovery-confirm-end')),
      );
      expect(
        h.sql
            .select('SELECT status FROM practice_session_recovery')
            .single['status'],
        'abandoned',
      );
      expect(
        h.sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(1),
      );
      expect(h.sql.select('SELECT * FROM word_memory_events'), hasLength(1));
      expect(resume('saved'), findsNothing);
      h.state.updatePracticeSessionPreferences(showAnswerFeedbackDialog: false);
      await h.drive(tester, () {
        Navigator.of(tester.element(find.byType(PracticeRecoveryPage))).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                PracticeSessionPage(title: 'Fresh', words: [h.words.first]),
          ),
        );
      });
      expect(h.sql.select('SELECT * FROM practice_sessions'), hasLength(2));
      final remember = find.widgetWithText(FilledButton, 'Remembered');
      await tester.scrollUntilVisible(
        remember,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await h.tap(tester, remember);
      expect(h.state.practiceTodaySessions, 2);
      expect(
        h.sql
            .select(
              "SELECT status FROM practice_session_recovery WHERE session_id='saved'",
            )
            .single['status'],
        'abandoned',
      );
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'cancel while loading a saved session never opens a page or changes answers',
    (tester) async {
      await tester.runAsync(() => h.seed());
      await h.mount(tester, const Scaffold(body: PracticePage()));
      await h.tap(
        tester,
        find.byKey(const ValueKey('practice-recovery-entry')),
      );
      final gate = Completer<void>();
      h.state.readGate = gate;
      await h.tap(tester, resume('saved'), settle: false);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      await h.drive(tester, () {
        Navigator.of(tester.element(find.byType(PracticeRecoveryPage))).pop();
      }, settle: false);
      await h.drive(tester, () {
        gate.complete();
        h.state.readGate = null;
      });
      expect(find.byType(PracticeSessionPage), findsNothing);
      expect(
        h.sql.select('SELECT cursor FROM practice_sessions').single['cursor'],
        1,
      );
      expect(
        h.sql
            .select('SELECT status FROM practice_session_recovery')
            .single['status'],
        'paused',
      );
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'module disabled during restore blocks navigation and preserves committed progress',
    (tester) async {
      await tester.runAsync(() => h.seed());
      h.state.setModuleEnabled(ModuleIds.practice, false);
      await h.mount(tester, const PracticeRecoveryPage());
      expect(resume('saved'), findsNothing);
      await h.drive(tester, () {
        h.state.setModuleEnabled(ModuleIds.practice, true);
      });
      expect(resume('saved'), findsOneWidget);
      final gate = Completer<void>();
      h.state.readGate = gate;
      await h.tap(tester, resume('saved'), settle: false);
      await h.drive(tester, () {
        h.state.setModuleEnabled(ModuleIds.practice, false);
        gate.complete();
        h.state.readGate = null;
      });
      expect(find.byType(PracticeSessionPage), findsNothing);
      expect(resume('saved'), findsNothing);
      expect(
        h.sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(1),
      );
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'list failure has independent retry and multiple sessions remain selectable',
    (tester) async {
      await tester.runAsync(() async {
        await h.seed(id: 'older');
        await h.seed(id: 'newer', answered: 0);
      });
      h.state.failList = true;
      await h.mount(tester, const PracticeRecoveryPage());
      expect(
        find.text(i18n.t('practice.recovery.load_failed')),
        findsOneWidget,
      );
      await h.tap(tester, find.text('Retry'));
      expect(resume('older'), findsOneWidget);
      expect(resume('newer'), findsOneWidget);
      await h.tap(tester, resume('older'));
      final page = tester.widget<PracticeSessionPage>(
        find.byType(PracticeSessionPage),
      );
      expect(page.recoveredSession!.sessionId, 'older');
      expect(
        h.sql
            .select(
              "SELECT cursor FROM practice_sessions WHERE session_id='newer'",
            )
            .single['cursor'],
        0,
      );
      await back(tester);
      await h.drive(tester, () {
        h.state.unsupported = true;
        Navigator.of(tester.element(find.byType(PracticeRecoveryPage))).push(
          MaterialPageRoute<void>(builder: (_) => const PracticeRecoveryPage()),
        );
      });
      expect(
        find.text(i18n.t('practice.recovery.unsupported')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextButton>(
              find.widgetWithText(
                TextButton,
                i18n.t('practice.recovery.retry'),
              ),
            )
            .onPressed,
        isNull,
      );
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    '375dp, enlarged text and keyboard retain readable actions and original spelling preference',
    (tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      await tester.runAsync(() => h.seed(answered: 0));
      await tester.runAsync(
        () => h.state.updatePracticeRecoveryView('saved', 0, {
          ...PracticeRecoveryHarness.preferences.toJsonMap(),
          'defaultQuestionType': 'spelling',
        }),
      );
      await h.mount(tester, const PracticeRecoveryPage(), textScale: 1.5);
      await h.tap(tester, resume('saved'));
      final input = find.byKey(const ValueKey('practice-spelling-input'));
      await tester.scrollUntilVisible(
        input,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      expect(input, findsOneWidget);
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    },
  );
  testWidgets(
    'unfinished sessions stay ahead of more than one page of completed sessions',
    (tester) async {
      await tester.runAsync(() async {
        await h.seed(id: 'open', answered: 0);
        for (var i = 0; i < 51; i++) {
          await h.seed(id: 'done-$i', queue: [h.words.first], answered: 1);
        }
      });
      await h.mount(tester, const PracticeRecoveryPage());
      expect(resume('open'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Load more'),
        500,
        maxScrolls: 100,
        scrollable: find.byType(Scrollable).first,
      );
      await h.tap(tester, find.text('Load more'));
      expect(h.state.offsets, [0, 50]);
      await tester.scrollUntilVisible(
        resume('done-0'),
        500,
        maxScrolls: 100,
        scrollable: find.byType(Scrollable).first,
      );
      expect(resume('done-0'), findsOneWidget);
      expect(find.text('Load more'), findsNothing);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'legacy context missing is explicit and never offered as a resumable queue',
    (tester) async {
      await h.mount(tester, const PracticeRecoveryPage());
      expect(find.text(i18n.t('practice.recovery.empty')), findsOneWidget);
      expect(h.state.practiceTodaySessions, 0);
      await h.drive(tester, () async {
        await h.seed();
        h.sql.execute('DELETE FROM practice_session_recovery');
        Navigator.of(tester.element(find.byType(PracticeRecoveryPage))).push(
          MaterialPageRoute<void>(builder: (_) => const PracticeRecoveryPage()),
        );
      });
      expect(
        find.text(i18n.t('practice.recovery.unavailable')),
        findsOneWidget,
      );
      expect(resume('saved'), findsNothing);
      expect(
        h.sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(1),
      );
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'deleted original book cannot be replaced by the currently selected task book',
    (tester) async {
      await tester.runAsync(() async {
        await h.seed();
        await h.state.init();
        final tasks = h.database.getWordbooks().firstWhere(
          (b) => b.path == 'builtin:task',
        );
        await h.state.selectWordbook(tasks);
      });
      h.sql.execute('PRAGMA foreign_keys=ON');
      h.sql.execute('DELETE FROM wordbooks WHERE id=?', [
        h.words.first.wordbookId,
      ]);
      await h.mount(tester, const PracticeRecoveryPage());
      await h.tap(tester, resume('saved'));
      expect(find.byType(PracticeSessionPage), findsNothing);
      expect(
        find.text(i18n.t('practice.recovery.resume_failed')),
        findsOneWidget,
      );
      expect(
        h.sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(1),
      );
      await h.disposeUi(tester);
    },
  );

  for (final locale in AppI18n.supportedLanguages) {
    testWidgets(
      'saved session actions fit 375dp with enlarged text in $locale',
      (tester) async {
        tester.view.physicalSize = const Size(375, 812);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        h.state.setUiLanguage(locale);
        if (locale == 'en') await tester.runAsync(h.loadPreviewFont);
        await tester.runAsync(() => h.seed(answered: 0));
        await h.mount(tester, const PracticeRecoveryPage(), textScale: 1.5);
        await tester.ensureVisible(resume('saved'));
        expect(
          tester.getSize(resume('saved')).height,
          greaterThanOrEqualTo(48),
        );
        expect(tester.getSize(end('saved')).height, greaterThanOrEqualTo(48));
        expect(
          find.text(
            AppI18n(locale).t(
              'practice.recovery.progress',
              params: {'answered': 0, 'total': 2},
            ),
          ),
          findsOneWidget,
        );
        await tester.pumpAndSettle();
        if (locale == 'en') {
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(const ValueKey('practice-recovery-capture')),
          );
          await tester.runAsync(() async {
            final image = await boundary.toImage(pixelRatio: 1);
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            await File(
              'build/learning-492-recovery-375.png',
            ).writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }
        expect(tester.takeException(), isNull);
        await h.disposeUi(tester);
      },
    );
  }
}
