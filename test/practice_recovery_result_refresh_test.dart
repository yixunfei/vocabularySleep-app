import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_recovery_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';

import 'test_support/practice_recovery_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PracticeRecoveryHarness h;
  final i18n = AppI18n('en');
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    h = PracticeRecoveryHarness();
    await h.setUp();
    await h.state.init();
    h.state.updatePracticeSessionPreferences(showAnswerFeedbackDialog: false);
  });
  tearDown(() => h.tearDown());

  Future<void> openSaved(WidgetTester tester, {int answered = 2}) async {
    await tester.runAsync(() => h.seed(answered: answered));
    await h.mount(tester, const PracticeRecoveryPage());
    await h.tap(
      tester,
      find.byKey(const ValueKey('practice-recovery-resume-saved')),
    );
  }

  Future<String> retryResult(
    WidgetTester tester, {
    bool reinforce = true,
  }) async {
    final retry = reinforce
        ? find.byKey(const ValueKey('practice-result-reinforce'))
        : find.widgetWithText(
            OutlinedButton,
            i18n.t(
              'inline.ui.pages.practice_page_sections.review_remembered_a87a77',
            ),
          );
    await h.drive(tester, () async {
      await tester.scrollUntilVisible(
        retry,
        220,
        scrollable: find.byType(Scrollable).first,
      );
    });
    await h.tap(tester, retry);
    final page = tester.widget<PracticeSessionPage>(
      find.byType(PracticeSessionPage),
    );
    expect(page.recoveredSession, isNull);
    final id = h.state.preparationIds.last;
    expect(id, isNot('saved'));
    return id;
  }

  Future<void> back(WidgetTester tester) => h.drive(tester, () {
    Navigator.of(tester.element(find.byType(PracticeSessionPage))).pop();
  });

  void expectRow(String id, int answered, int total, {bool completed = true}) {
    final row = find.byKey(ValueKey('practice-recovery-row-$id'));
    expect(row, findsOneWidget);
    expect(
      find.descendant(
        of: row,
        matching: find.text(
          i18n.t(
            'practice.recovery.progress',
            params: {'answered': answered, 'total': total},
          ),
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: row,
        matching: find.text(
          i18n.t(
            completed
                ? 'practice.recovery.results'
                : 'practice.recovery.continue',
          ),
        ),
      ),
      findsOneWidget,
    );
  }

  for (final reinforce in [true, false]) {
    testWidgets(
      'result retry reinforce=$reinforce returns committed progress',
      (tester) async {
        await openSaved(tester);
        final newId = await retryResult(tester, reinforce: reinforce);
        await h.tap(tester, find.widgetWithText(FilledButton, 'Remembered'));
        expect(
          h.sql.select(
            'SELECT status FROM practice_session_recovery WHERE session_id=?',
            [newId],
          ).single['status'],
          'completed',
        );
        expect(
          h.sql.select('SELECT * FROM practice_answer_receipts'),
          hasLength(3),
        );
        await back(tester);
        expectRow(newId, 1, 1);
        expect(tester.takeException(), isNull);
        await h.disposeUi(tester);
      },
    );
  }

  testWidgets('leaving prepared retry exposes resumable exact saved queue', (
    tester,
  ) async {
    await openSaved(tester);
    final newId = await retryResult(tester);
    await back(tester);
    expectRow(newId, 0, 1, completed: false);
    expect(
      h.sql.select(
        'SELECT status FROM practice_session_recovery WHERE session_id=?',
        [newId],
      ).single['status'],
      'paused',
    );
    expect(
      h.sql.select('SELECT * FROM practice_answer_receipts'),
      hasLength(2),
    );
    await h.tap(
      tester,
      find.byKey(ValueKey('practice-recovery-resume-$newId')),
    );
    final page = tester.widget<PracticeSessionPage>(
      find.byType(PracticeSessionPage),
    );
    expect(page.recoveredSession!.sessionId, newId);
    expect(page.recoveredSession!.cursor, 0);
    expect(page.words.map((w) => w.id), [h.words.first.id]);
    await h.tap(tester, find.widgetWithText(FilledButton, 'Remembered'));
    await back(tester);
    expectRow(newId, 1, 1);
    expect(
      h.sql.select('SELECT * FROM practice_answer_receipts'),
      hasLength(3),
    );
    expect(tester.takeException(), isNull);
    await h.disposeUi(tester);
  });

  testWidgets('hidden list defers multiple answer revisions until return', (
    tester,
  ) async {
    await openSaved(tester, answered: 0);
    for (var i = 0; i < 2; i++) {
      await h.tap(tester, find.widgetWithText(OutlinedButton, 'Not yet'));
    }
    final newId = await retryResult(tester);
    final reads = h.state.offsets.length;
    var global = 0;
    void onGlobal() => global++;
    h.state.addListener(onGlobal);
    for (var i = 0; i < 2; i++) {
      await h.tap(tester, find.widgetWithText(FilledButton, 'Remembered'));
      expect(h.state.offsets, hasLength(reads));
    }
    expect(global, 0);
    h.state.removeListener(onGlobal);
    await back(tester);
    expectRow(newId, 2, 2);
    expect(h.state.offsets.length, greaterThan(reads));
    expect(
      h.sql.select('SELECT * FROM practice_answer_receipts'),
      hasLength(4),
    );
    expect(h.sql.select('SELECT * FROM word_memory_events'), hasLength(4));
    expect(h.state.practiceSessionHistory, hasLength(2));
    expect(tester.takeException(), isNull);
    await h.disposeUi(tester);
  });

  testWidgets(
    'return refresh failure stays retryable without automatic reads or writes',
    (tester) async {
      await openSaved(tester);
      final newId = await retryResult(tester);
      await h.tap(tester, find.widgetWithText(FilledButton, 'Remembered'));
      h.state.failList = true;
      await back(tester);
      expect(
        find.text(i18n.t('practice.recovery.load_failed')),
        findsOneWidget,
      );
      final reads = h.state.offsets.length;
      await h.drive(tester, () => h.state.refreshPracticeViews());
      expect(h.state.offsets, hasLength(reads));
      await h.tap(tester, find.text(i18n.t('practice.recovery.retry')));
      expectRow(newId, 1, 1);
      expect(h.state.offsets, hasLength(reads + 1));
      expect(
        h.sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(3),
      );
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    },
  );
}
