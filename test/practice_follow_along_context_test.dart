import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/follow_along_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_notebook_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/review_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/widgets/word_row.dart';

import 'test_support/practice_recovery_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PracticeRecoveryHarness h;
  final i18n = AppI18n('en');
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    h = PracticeRecoveryHarness();
    await h.setUp();
    await h.database.importWordbook(
      sourcePath: 'custom:follow-other-book',
      name: 'Other book',
      entries: const [
        WordEntryPayload(
          word: 'cursor',
          primaryGloss: 'study cursor',
          fields: [],
        ),
        WordEntryPayload(
          word: 'alpha',
          primaryGloss: 'other meaning',
          fields: [],
        ),
      ],
    );
    await h.state.init();
    await h.state.selectWordbook(
      h.state.wordbooks.firstWhere((b) => b.path == 'custom:follow-other-book'),
    );
  });
  tearDown(() => h.tearDown());

  Future<void> seedNotebook(WidgetTester tester, WordEntry word) => h.drive(
    tester,
    () => h.state.commitPracticeSessionAnswer(
      submission: PracticeSessionSubmission(
        question: const PracticeQuestionIdentity(
          sessionId: 'context',
          index: 0,
        ),
        entry: word,
        remembered: false,
        createdAt: DateTime.now(),
      ),
      title: 'Context',
      words: [word],
    ),
  );

  Future<void> openFollow(WidgetTester tester, WordEntry word) async {
    final row = find.byWidgetPredicate(
      (widget) => widget is WordRow && widget.word.sameEntryAs(word),
    );
    final follow = find.descendant(
      of: row,
      matching: find.widgetWithText(
        OutlinedButton,
        i18n.t('inline.ui.widgets.word_card.follow_9108bd'),
      ),
    );
    await h.drive(tester, () async {
      await tester.scrollUntilVisible(
        follow,
        300,
        maxScrolls: 50,
        scrollable: find.byType(Scrollable).first,
      );
    });
    await h.tap(tester, follow);
  }

  int receiptCount() {
    final initialized = h.sql
        .select(
          "SELECT name FROM sqlite_master WHERE type='table' AND name='practice_answer_receipts'",
        )
        .isNotEmpty;
    return initialized
        ? h.sql.select('SELECT * FROM practice_answer_receipts').length
        : 0;
  }

  for (final notebook in [false, true]) {
    // The notebook lists persisted-book entries; a standalone temporary entry
    // remains reachable through the preview supplied by its practice session.
    for (final source in [
      'cross-book',
      'same-book',
      if (!notebook) 'temporary',
    ]) {
      testWidgets('$source follow notebook=$notebook keeps entry and cursor', (
        tester,
      ) async {
        final target = switch (source) {
          'same-book' => h.state.words.last,
          'temporary' => const WordEntry(
            wordbookId: 0,
            word: 'alpha',
            primaryGloss: 'temporary meaning',
            entryUid: 'temporary-alpha',
          ),
          _ => h.words.first,
        };
        final cursor = h.state.currentWord!;
        final bookId = h.state.selectedWordbook!.id;
        expect(cursor.word, 'cursor');
        if (notebook) await seedNotebook(tester, target);
        final events = h.sql.select('SELECT * FROM word_memory_events').length;
        final receipts = receiptCount();
        final reviewed = h.state.practiceTotalReviewed;
        await h.mount(
          tester,
          notebook
              ? const PracticeNotebookPage()
              : ReviewSessionPage(title: 'Preview', words: [target]),
        );
        await openFollow(tester, target);
        final page = tester.widget<FollowAlongPage>(
          find.byType(FollowAlongPage),
        );
        expect(page.word.id, target.id);
        expect(page.word.wordbookId, target.wordbookId);
        expect(page.word.primaryGloss, target.primaryGloss);
        expect(h.state.currentWord!.id, cursor.id);
        expect(h.state.selectedWordbook!.id, bookId);
        await h.drive(tester, () {
          Navigator.of(tester.element(find.byType(FollowAlongPage))).pop();
        });
        expect(h.state.currentWord!.id, cursor.id);
        expect(
          h.sql.select('SELECT * FROM word_memory_events'),
          hasLength(events),
        );
        expect(receiptCount(), receipts);
        expect(h.state.practiceTotalReviewed, reviewed);
        expect(
          find.byWidgetPredicate(
            (widget) => widget is WordRow && widget.word.sameEntryAs(target),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await h.disposeUi(tester);
      });
    }
  }
}
