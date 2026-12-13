import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/models/indexed_word_entries.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/review_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/review_session_preparation.dart';
import 'package:vocabulary_sleep_app/src/ui/widgets/word_row.dart';
import 'test_support/pinned_practice_ui_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PinnedPracticeUiHarness h;
  final i18n = AppI18n('en');
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    h = PinnedPracticeUiHarness(itemCount: 1501);
    await h.setUp();
    await h.state.init();
    await h.state.selectWordbook(
      h.database.getWordbooks().firstWhere(
        (book) => book.id == h.words.first.wordbookId,
      ),
    );
    await h.state.loadSelectedWordbook();
    await h.state.listPracticeRecovery();
  });
  tearDown(() => h.tearDown());

  void size(WidgetTester tester) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 1400);
    addTearDown(tester.view.reset);
  }

  Future<void> ready(WidgetTester tester, {bool failed = false}) async {
    await tester.runAsync(() async {
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (true) {
        await tester.pump(const Duration(milliseconds: 100));
        final shown = failed
            ? find.byKey(const ValueKey('review-preparation-error'))
            : find.byType(WordRow);
        if (shown.evaluate().isNotEmpty) break;
        if (DateTime.now().isAfter(deadline)) fail('Review did not settle');
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    expect(tester.takeException(), isNull);
  }

  Future<void> start(WidgetTester tester) async {
    await h.tap(
      tester,
      find.widgetWithText(
        FilledButton,
        i18n.t('inline.ui.pages.practice_notebook_page.start_review_36dd6d'),
      ),
      settle: false,
    );
    await h.settlePinned(tester);
  }

  for (final task in [true, false]) {
    testWidgets(
      'actual ${task ? 'task' : 'favorite'} review skips legacy snapshot',
      (tester) async {
        size(tester);
        await tester.runAsync(() async {
          for (final word in h.state.words.take(3).toList()) {
            if (task) {
              await h.state.toggleTaskWord(word);
            } else {
              await h.state.toggleFavorite(word);
            }
          }
        });
        h.state.updatePracticeRoundSettings(collapsed: false);
        await h.mount(
          tester,
          const PracticePage(section: PracticeHubSection.freePractice),
        );
        final title = i18n.t(
          task
              ? 'inline.ui.pages.practice_page.task_word_review_b855a4'
              : 'inline.ui.pages.practice_page.favorite_word_review_23c057',
        );
        await h.drive(
          tester,
          () => tester.scrollUntilVisible(find.text(title), 300),
        );
        await h.tap(tester, find.text(title), settle: false);
        await ready(tester);
        final page = tester.widget<ReviewSessionPage>(
          find.byType(ReviewSessionPage),
        );
        expect(page.words, isA<IndexedWordEntries>());
        expect(page.sourceIsCurrent!(), isTrue);
        // The hub may already have displayed these three collection rows.
        expect(
          (page.words as IndexedWordEntries).retainedWordCount,
          lessThanOrEqualTo(60),
        );
        await start(tester);
        expect(find.byType(PracticeSessionPage), findsOneWidget);
        expect(
          h.repository.captureRequests.single.$2,
          h.state.words.take(3).map((w) => w.id),
        );
        expect(
          h.sql.select('SELECT * FROM v2_practice_launches'),
          hasLength(1),
        );
        await h.disposeUi(tester);
      },
    );
  }

  testWidgets(
    'large indexed preview sorts scalars and launches every duplicate ID',
    (tester) async {
      size(tester);
      final book = h.words.first.wordbookId;
      final ids = List.generate(2001, (i) => h.words[2 - i % 3].id!);
      var rowReads = 0, headwordReads = 0;
      final source = IndexedWordEntries(
        orderedIds: ids,
        initialEntries: const [],
        loadIds: (page) {
          rowReads += page.length;
          expect(page.length, lessThanOrEqualTo(60));
          return h.repository.getWordsLiteByIds(book, page);
        },
        loadHeadwords: (page) {
          headwordReads += page.length;
          return h.repository.getWordHeadwordsByIds(book, page);
        },
        snapshotLoader: () => throw StateError('full snapshot forbidden'),
      );
      await h.mount(
        tester,
        ReviewSessionPage(title: 'Indexed', words: source),
        settle: false,
      );
      await ready(tester);
      expect(rowReads, 60);
      expect(headwordReads, 0);
      await h.tap(
        tester,
        find.widgetWithText(
          ChoiceChip,
          i18n.t('inline.ui.pages.practice_notebook_page.a_z_db02f0'),
        ),
        settle: false,
      );
      await ready(tester);
      expect(headwordReads, 2001);
      expect(rowReads, 120);
      expect(
        tester.widgetList<WordRow>(find.byType(WordRow)).first.word.word,
        'gift',
      );
      // This fixture's installed summary is shared by all three study items.
      // The future editing slice must publish overlay changes to that summary.
      final summaries = {
        for (final word in h.repository.getWordsLite(book)) word.id!: word,
      };
      final expected = prepareReview(
        words: [for (final id in ids) summaries[id]!],
        order: ReviewOrder.alphabetical,
        now: DateTime.now(),
        progressFor: (_) => null,
      ).words.map((w) => w.id).toList();
      await start(tester);
      expect(find.byType(PracticeSessionPage), findsOneWidget);
      expect(h.repository.captureRequests.single.$2, expected);
      expect(source.retainedWordCount, 0);
      expect(rowReads, 120);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'summary load failure remains retryable inside preparation gate',
    (tester) async {
      size(tester);
      var failRows = true;
      final source = IndexedWordEntries(
        orderedIds: h.words.map((w) => w.id!).toList(),
        initialEntries: const [],
        loadIds: (page) {
          if (failRows) throw StateError('injected summary fault');
          return h.repository.getWordsLiteByIds(h.words.first.wordbookId, page);
        },
      );
      await h.mount(
        tester,
        ReviewSessionPage(title: 'Retry', words: source),
        settle: false,
      );
      await ready(tester, failed: true);
      expect(find.byType(WordRow), findsNothing);
      failRows = false;
      await h.tap(
        tester,
        find.widgetWithText(FilledButton, i18n.t('practice.recovery.retry')),
        settle: false,
      );
      await ready(tester);
      await start(tester);
      expect(find.byType(PracticeSessionPage), findsOneWidget);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'source invalidated after preview cannot launch stale membership',
    (tester) async {
      size(tester);
      var valid = true;
      await h.mount(
        tester,
        ReviewSessionPage(
          title: 'Source',
          words: h.state.words,
          sourceIsCurrent: () => valid,
        ),
        settle: false,
      );
      await ready(tester);
      valid = false;
      await start(tester);
      expect(
        find.byKey(const ValueKey('practice-preparation-failed')),
        findsOneWidget,
      );
      expect(h.sql.select('SELECT * FROM practice_sessions'), isEmpty);
      expect(h.repository.captureRequests, isEmpty);
      await h.disposeUi(tester);
    },
  );
}
