import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/review_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/widgets/word_row.dart';
import 'test_support/practice_recovery_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PracticeRecoveryHarness h;
  late List<WordEntry> words;
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    h = PracticeRecoveryHarness();
    await h.setUp();
    await h.database.importWordbook(
      sourcePath: 'custom:review-large',
      name: 'Review source',
      entries: List.generate(
        101,
        (i) => WordEntryPayload(
          word: 'word $i',
          primaryGloss: 'meaning $i',
          rawContent: 'full $i',
          fields: const [],
        ),
      ),
    );
    final book = h.database
        .getWordbooks()
        .singleWhere((b) => b.path == 'custom:review-large')
        .id;
    words = h.database.getWords(book, limit: -1);
    await h.state.init();
    await h.state.selectWordbook(
      h.database.getWordbooks().singleWhere((b) => b.id == book),
    );
    h.state.updatePracticeSessionPreferences(showAnswerFeedbackDialog: false);
  });
  tearDown(() => h.tearDown());
  testWidgets(
    'large async preview refreshes committed revision and launches all entries',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1000, 1200);
      addTearDown(tester.view.reset);
      Future<void> ready() async {
        for (var i = 0; i < 500; i++) {
          await tester.pump(Duration.zero);
          if (find
                  .byKey(const ValueKey('review-preparation-ready'))
                  .evaluate()
                  .length ==
              1) {
            return;
          }
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
        }
        fail('Review did not become ready');
      }

      final i18n = AppI18n('en');
      await h.mount(
        tester,
        ReviewSessionPage(title: 'Large preview', words: words),
      );
      await ready();
      await h.tap(
        tester,
        find.widgetWithText(
          ChoiceChip,
          i18n.t('inline.ui.pages.practice_notebook_page.due_first_f4f1fa'),
        ),
      );
      await ready();
      var global = 0;
      void listener() => global++;
      h.state.addListener(listener);
      await h.drive(
        tester,
        () => h.state.commitPracticeSessionAnswer(
          submission: PracticeSessionSubmission(
            question: const PracticeQuestionIdentity(
              sessionId: 'large-refresh',
              index: 0,
            ),
            entry: words.first,
            remembered: true,
            createdAt: DateTime.now(),
          ),
          title: 'Large refresh',
          words: [words.first],
        ),
      );
      expect(global, 0);
      h.state.removeListener(listener);
      await ready();
      expect(
        tester.widgetList<WordRow>(find.byType(WordRow)).first.word.id,
        words[1].id,
      );
      await h.tap(
        tester,
        find.widgetWithText(
          FilledButton,
          i18n.t('inline.ui.pages.practice_notebook_page.start_review_36dd6d'),
        ),
      );
      final page = tester.widget<PracticeSessionPage>(
        find.byType(PracticeSessionPage),
      );
      expect(page.words.map((w) => w.id), [
        ...words.skip(1).map((w) => w.id),
        words.first.id,
      ]);
      expect(page.words.last.rawContent, 'full 0');
      await h.disposeUi(tester);
    },
  );
}
