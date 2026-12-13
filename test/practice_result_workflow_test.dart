import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/models/answer_quality.dart';
import 'package:vocabulary_sleep_app/src/models/practice_question_type.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/follow_along_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_notebook_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_review_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_result_words_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/word_detail_page.dart';
import 'test_support/practice_recovery_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PracticeRecoveryHarness h;
  setUp(() async {
    h = PracticeRecoveryHarness();
    await h.setUp();
  });
  tearDown(() => h.tearDown());

  Future<void> persist(
    WidgetTester tester,
    List<WordEntry> words,
    List<AnswerQuality> qualities, {
    String id = 'source',
    List<String>? reasons,
    String questionType = 'flashcard',
  }) async {
    await tester.runAsync(() async {
      final definition = PracticeRecoveryContext(
        sessionId: id,
        title: 'Source',
        words: words,
        rotationKey: 'source-round',
        rotationSource: 'currentScope',
        rotationSourceCount: words.length,
        rotationBatchSize: words.length,
        rotationCursorAdvance: words.length,
      );
      await h.state.preparePracticeRecovery(
        definition,
        PracticeRecoveryHarness.preferences.toJsonMap(),
      );
      for (var i = 0; i < words.length; i++) {
        final quality = qualities[i];
        await h.state.commitPracticeSessionAnswer(
          submission: PracticeSessionSubmission(
            question: PracticeQuestionIdentity(sessionId: id, index: i),
            entry: words[i],
            remembered: quality.isRemembered,
            quality: quality,
            createdAt: DateTime.now(),
            questionType: questionType,
            objectiveCorrect: questionType == 'flashcard'
                ? null
                : quality.isRemembered,
            weakReasonIds: quality.isRemembered
                ? []
                : [reasons?[i] ?? 'spelling'],
            addToWrongNotebook: !quality.isRemembered,
            recoveryView: PracticeRecoveryHarness.preferences.toJsonMap(),
          ),
          title: 'Source',
          words: words,
          recoveryContext: definition,
        );
      }
    });
  }

  Future<void> reveal(WidgetTester tester, Finder finder) =>
      h.drive(tester, () async {
        await tester.scrollUntilVisible(
          finder,
          220,
          scrollable: find.byType(Scrollable).first,
        );
      });

  Future<void> capture(WidgetTester tester, String name) async {
    await tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('practice-recovery-capture')),
      );
      final picture = await boundary.toImage(pixelRatio: 1.5);
      try {
        final bytes = await picture.toByteData(format: ui.ImageByteFormat.png);
        await File(
          'build/plan497-$name.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
      } finally {
        picture.dispose();
      }
    });
  }

  testWidgets(
    'completed and reopened duplicate round has no stale weak retry',
    (tester) async {
      await persist(
        tester,
        [h.words.first, h.words.first],
        [AnswerQuality.again, AnswerQuality.good],
      );
      final old = h.database;
      await tester.runAsync(() => h.rebuildState());
      old.dispose();
      final saved = (await tester.runAsync(
        () => h.state.readPracticeRecovery('source'),
      ))!;
      await h.mount(tester, PracticeSessionPage.recovered(saved));
      expect(
        find.text('2 answers · 1 entries · 0 to strengthen'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('practice-result-reinforce')),
        findsNothing,
      );
      expect(saved.answers.length, 2);
      await h.disposeUi(tester);
    },
  );

  testWidgets('weak retry starts fresh exact queue without source rotation', (
    tester,
  ) async {
    await persist(tester, h.words, [AnswerQuality.again, AnswerQuality.good]);
    final saved = (await tester.runAsync(
      () => h.state.readPracticeRecovery('source'),
    ))!;
    h.state.updatePracticeSessionPreferences(showAnswerFeedbackDialog: false);
    await h.mount(tester, PracticeSessionPage.recovered(saved));
    final retry = find.byKey(const ValueKey('practice-result-reinforce'));
    await reveal(tester, retry);
    await h.tap(tester, retry);
    final page = tester.widget<PracticeSessionPage>(
      find.byType(PracticeSessionPage),
    );
    expect(page.words.map((w) => w.id), [h.words.first.id]);
    expect(page.rotationSource, isNull);
    expect(page.rotationKey, isNull);
    expect(page.recoveredSession, isNull);
    await h.tap(tester, find.widgetWithText(FilledButton, 'Remembered'));
    expect(
      find.byKey(const ValueKey('practice-session-result')),
      findsOneWidget,
    );
    expect(h.state.practiceSessionHistory.length, 2);
    expect(h.sql.select('SELECT * FROM practice_answer_receipts').length, 3);
    expect(h.sql.select('SELECT * FROM word_memory_events').length, 3);
    await h.disposeUi(tester);
  });

  testWidgets('feedback-off results open the exact homograph on a later page', (
    tester,
  ) async {
    final words = (await tester.runAsync(() async {
      await h.database.importWordbook(
        sourcePath: 'custom:result-first',
        name: 'Money and travel',
        entries: [
          const WordEntryPayload(
            word: 'bank',
            primaryGloss: 'financial institution',
            fields: [],
          ),
          for (var i = 1; i <= 16; i++)
            WordEntryPayload(
              word: 'entry $i',
              primaryGloss: 'meaning $i',
              fields: [],
            ),
        ],
      );
      await h.database.importWordbook(
        sourcePath: 'custom:result-last',
        name: 'River terms',
        entries: const [
          WordEntryPayload(
            word: 'bank',
            primaryGloss: 'land beside a river',
            fields: [],
          ),
        ],
      );
      await h.state.init();
      h.state.setUiLanguage('en');
      return [
        for (final path in ['custom:result-first', 'custom:result-last'])
          ...h.database.getWords(
            h.database
                .getWordbooks()
                .singleWhere((book) => book.path == path)
                .id,
          ),
      ];
    }))!;
    await persist(
      tester,
      words,
      List.filled(words.length, AnswerQuality.again),
      questionType: 'meaning_choice',
    );
    final saved = (await tester.runAsync(
      () => h.state.readPracticeRecovery('source'),
    ))!;
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final receipts = h.sql.select('SELECT * FROM practice_answer_receipts');
    final events = h.sql.select('SELECT * FROM word_memory_events');
    await h.mount(tester, PracticeSessionPage.recovered(saved), textScale: 1.4);
    final subset = find.text('Entries to strengthen');
    await reveal(tester, subset);
    await h.tap(tester, subset);
    await h.tap(tester, find.text('Browse all 18 words'));
    expect(find.byType(PracticeResultWordsPage), findsOneWidget);
    expect(find.textContaining('financial institution'), findsOneWidget);
    final next = find.text('Next page');
    await reveal(tester, next);
    await h.tap(tester, next);
    expect(next, findsNothing);
    expect(find.textContaining('financial institution'), findsNothing);
    final river = find.widgetWithText(ListTile, 'bank');
    expect(find.textContaining('River terms'), findsOneWidget);
    await h.tap(tester, river);
    final detail = tester.widget<WordDetailPage>(find.byType(WordDetailPage));
    expect(detail.lockToInitialEntry, isTrue);
    expect(detail.initialWord.stableIdentityKey, words.last.stableIdentityKey);
    expect(detail.initialWord.displayMeaning, 'land beside a river');
    expect(
      find.textContaining('land beside a river', findRichText: true),
      findsWidgets,
    );
    await h.drive(tester, tester.binding.handlePopRoute);
    expect(river, findsOneWidget);
    expect(find.text('Previous page'), findsOneWidget);
    await h.drive(tester, tester.binding.handlePopRoute);
    expect(find.text('Browse all 18 words'), findsOneWidget);
    expect(h.sql.select('SELECT * FROM practice_answer_receipts'), receipts);
    expect(h.sql.select('SELECT * FROM word_memory_events'), events);
    expect(tester.takeException(), isNull);
    await h.disposeUi(tester);
  });

  testWidgets(
    'report to due and reason filtered notebook to review updates report',
    (tester) async {
      await persist(
        tester,
        h.words,
        [AnswerQuality.again, AnswerQuality.again],
        reasons: ['spelling', 'meaning'],
      );
      // Again stores tomorrow but a failed streak is due now.
      final progress = h.state.memoryProgressForWordEntry(h.words.first)!;
      expect(progress.nextReview!.isAfter(DateTime.now()), isTrue);
      expect(progress.consecutiveCorrect, 0);

      h.state.updatePracticeSessionPreferences(showAnswerFeedbackDialog: false);
      await h.mount(tester, const PracticeReviewPage());
      const scopeNote =
          'Showing current notebook entries. The date range applies to the report.';
      await h.tap(tester, find.byKey(const ValueKey('practice-report-review')));
      expect(find.byType(PracticeNotebookPage), findsOneWidget);
      expect(find.textContaining(scopeNote), findsOneWidget);
      await h.tap(tester, find.widgetWithText(ChoiceChip, 'Due now'));
      await h.tap(tester, find.widgetWithText(ChoiceChip, 'Spelling'));
      final start = find.byKey(const ValueKey('practice-notebook-start'));
      await reveal(tester, start);
      await h.tap(tester, start);
      final page = tester.widget<PracticeSessionPage>(
        find.byType(PracticeSessionPage),
      );
      expect(page.words.map((w) => w.id), [h.words.first.id]);
      await h.tap(tester, find.widgetWithText(FilledButton, 'Remembered'));
      expect(h.state.practiceSessionHistory.length, 2);
      expect(
        h.state.memoryProgressForWordEntry(h.words.first)!.consecutiveCorrect,
        1,
      );
      // Return to the still-mounted notebook: the saved success removed this
      // entry from the due/reason result without an application-global rebuild.
      await h.drive(tester, () async {
        Navigator.of(tester.element(find.byType(PracticeSessionPage))).pop();
      });
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('practice-notebook-start')),
            )
            .onPressed,
        isNull,
      );
      await h.drive(tester, () async {
        Navigator.of(tester.element(find.byType(PracticeNotebookPage))).pop();
      });
      final historyCard = find.text('Source');
      await reveal(tester, historyCard);
      expect(h.state.practiceSessionHistory.length, 2);
      expect(find.text('Wrong notebook review'), findsOneWidget);
      final spelling = find.byKey(
        const ValueKey('practice-report-reason-spelling'),
      );
      await reveal(tester, spelling);
      await h.tap(tester, spelling);
      expect(find.textContaining(scopeNote), findsOneWidget);
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Spelling'))
            .selected,
        isTrue,
      );
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    },
  );

  testWidgets('specialized notebook practice uses the displayed reason subset', (
    tester,
  ) async {
    await persist(
      tester,
      h.words,
      [AnswerQuality.again, AnswerQuality.again],
      reasons: ['spelling', 'meaning'],
    );
    await h.mount(tester, const PracticeNotebookPage());
    await h.tap(tester, find.widgetWithText(ChoiceChip, 'Due now'));
    await h.tap(tester, find.widgetWithText(ChoiceChip, 'Spelling'));
    final guidance = find.text('Practice this difficulty');
    await reveal(tester, guidance);
    await h.tap(tester, guidance);
    expect(
      find.text(
        'Spell from the meaning, compare the differences, then try again with the answer hidden.',
      ),
      findsOneWidget,
    );
    await h.tap(tester, find.text('Practice the 1 filtered words'));
    final stage = tester.widget<PracticeSessionPage>(
      find.byType(PracticeSessionPage),
    );
    expect(stage.words.map((word) => word.id), [h.words.first.id]);
    expect(stage.initialQuestionType, PracticeQuestionType.spelling);
    expect(
      h.sql.select('SELECT * FROM practice_answer_receipts'),
      hasLength(2),
    );
    await h.disposeUi(tester);
  });

  for (final type in [
    PracticeQuestionType.meaningChoice,
    PracticeQuestionType.spelling,
    PracticeQuestionType.mixed,
  ]) {
    testWidgets('missing meaning in ${type.name} explains flashcard fallback', (
      tester,
    ) async {
      h.state.updatePracticeSessionPreferences(
        defaultQuestionType: type,
        showAnswerFeedbackDialog: false,
      );
      final empty = WordEntry(
        wordbookId: h.words.first.wordbookId,
        word: 'missing',
        fields: const [],
        rawContent: '',
      );
      await h.mount(
        tester,
        PracticeSessionPage(title: 'Content', words: [empty]),
      );
      expect(
        find.byKey(const ValueKey('practice-content-notice')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('practice-spelling-input')),
        findsNothing,
      );
      await h.tap(tester, find.widgetWithText(FilledButton, 'Remembered'));
      expect(
        find.byKey(const ValueKey('practice-session-result')),
        findsOneWidget,
      );
      final receipt =
          h.sql
                  .select('SELECT payload FROM practice_answer_receipts')
                  .single['payload']
              as String;
      expect(receipt, contains('"questionType":"flashcard"'));
      await h.disposeUi(tester);
    });
  }

  testWidgets(
    'two meanings explicitly fall back while Unicode spelling is judged',
    (tester) async {
      h.state.updatePracticeSessionPreferences(
        defaultQuestionType: PracticeQuestionType.meaningChoice,
        showAnswerFeedbackDialog: false,
      );
      await h.mount(
        tester,
        PracticeSessionPage(title: 'Choice', words: h.words),
      );
      expect(
        find.textContaining('lacks enough distinct meanings'),
        findsOneWidget,
      );
      await h.disposeUi(tester);
    },
  );

  testWidgets('Unicode spelling does not accept an unrelated Latin answer', (
    tester,
  ) async {
    h.state.updatePracticeSessionPreferences(showAnswerFeedbackDialog: false);
    h.state.updatePracticeSessionPreferences(
      defaultQuestionType: PracticeQuestionType.spelling,
    );
    final entry = WordEntry(
      wordbookId: h.words.first.wordbookId,
      word: 'привет',
      primaryGloss: 'hello',
      fields: const [],
      rawContent: '',
    );
    await h.mount(
      tester,
      PracticeSessionPage(title: 'Spelling', words: [entry]),
    );
    await tester.enterText(
      find.byKey(const ValueKey('practice-spelling-input')),
      'incorrect',
    );
    await h.tap(tester, find.widgetWithText(FilledButton, 'Submit'));
    await h.tap(tester, find.widgetWithText(FilledButton, 'Continue as weak'));
    expect(h.state.practiceSessionHistory.single.remembered, 0);
    await h.disposeUi(tester);
  });

  testWidgets(
    'entry details and optional speaking retain exact practice word',
    (tester) async {
      h.state.updatePracticeSessionPreferences(showAnswerFeedbackDialog: false);
      await h.state.selectWordbook(
        h.database.getWordbooks().firstWhere(
          (b) => b.id == h.words.first.wordbookId,
        ),
      );
      final target = h.words.last;
      await h.mount(
        tester,
        PracticeSessionPage(title: 'Context', words: [target]),
      );
      final details = find.byKey(const ValueKey('practice-word-details'));
      await reveal(tester, details);
      await h.tap(tester, details);
      final page = tester.widget<WordDetailPage>(find.byType(WordDetailPage));
      expect(page.lockToInitialEntry, isTrue);
      expect(page.initialWord.id, target.id);
      expect(find.text(target.word), findsWidgets);
      expect(find.byType(PopupMenuButton<String>), findsNothing);
      final follow = find.widgetWithText(
        OutlinedButton,
        AppI18n('en').t('inline.ui.widgets.word_card.follow_9108bd'),
      );
      await reveal(tester, follow);
      await h.tap(tester, follow);
      expect(
        tester.widget<FollowAlongPage>(find.byType(FollowAlongPage)).word.id,
        target.id,
      );
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'result continues the exact remaining today preview in current book',
    (tester) async {
      await tester.runAsync(
        () => h.state.selectWordbook(
          h.database.getWordbooks().firstWhere(
            (b) => b.id == h.words.first.wordbookId,
          ),
        ),
      );
      await persist(tester, [h.words.first], [AnswerQuality.good]);
      final saved = (await tester.runAsync(
        () => h.state.readPracticeRecovery('source'),
      ))!;
      final shown = h.state.learningTodayPlan()!;
      expect(shown.queue.map((w) => w.id), [h.words.last.id]);
      await h.mount(tester, PracticeSessionPage.recovered(saved));
      final start = find.byKey(const ValueKey('practice-today-start'));
      await reveal(tester, start);
      await h.tap(tester, start);
      final page = tester.widget<PracticeSessionPage>(
        find.byType(PracticeSessionPage),
      );
      expect(page.words.map((w) => w.id), shown.queue.map((w) => w.id));
      expect(page.rotationKey, isNull);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'book, due, reason and Unicode query intersect without mixing same spellings',
    (tester) async {
      await tester.runAsync(
        () => h.database.importWordbook(
          sourcePath: 'custom:second-book',
          name: 'Second book',
          entries: [
            WordEntryPayload(
              word: h.words.first.word,
              primaryGloss: 'other sense',
              entryUid: 'other-entry',
              fields: const [],
            ),
          ],
        ),
      );
      final book = h.database.getWordbooks().firstWhere(
        (b) => b.path == 'custom:second-book',
      );
      final other = h.database.getWords(book.id).single;
      await persist(
        tester,
        [h.words.first, other],
        [AnswerQuality.again, AnswerQuality.again],
        reasons: ['spelling', 'meaning'],
      );
      expect(
        h.state.practiceWrongNotebookEntries.map((w) => w.wordbookId).toSet(),
        {h.words.first.wordbookId, book.id},
      );
      await h.mount(
        tester,
        const PracticeNotebookPage(
          initialReason: 'meaning',
          initialDueOnly: true,
        ),
      );
      final bookFilter = find.byKey(const ValueKey('practice-notebook-book'));
      await reveal(tester, bookFilter);
      await h.drive(tester, () async {
        tester.widget<DropdownButtonFormField<int?>>(bookFilter).onChanged!(
          book.id,
        );
      });
      await tester.enterText(
        find.byType(TextField),
        h.words.first.word.toUpperCase(),
      );
      await h.drive(tester, () async => tester.testTextInput.hide());
      final start = find.byKey(const ValueKey('practice-notebook-start'));
      await reveal(tester, start);
      await h.tap(tester, start);
      final page = tester.widget<PracticeSessionPage>(
        find.byType(PracticeSessionPage),
      );
      expect(page.words.map((w) => w.id), [other.id]);
      expect(page.words.single.wordbookId, book.id);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'current book cannot replace a recorded notebook entry with a shared reference',
    (tester) async {
      final original = h.words.first;
      await tester.runAsync(
        () => h.database.importWordbook(
          sourcePath: 'custom:shared-reference',
          name: 'Shared reference book',
          entries: [
            WordEntryPayload(
              word: original.word,
              primaryGloss: original.primaryGloss,
              fields: const [],
            ),
          ],
        ),
      );
      final book = h.database.getWordbooks().firstWhere(
        (b) => b.path == 'custom:shared-reference',
      );
      final other = h.database.getWords(book.id).single;
      expect(other.collectionReferenceKey, original.collectionReferenceKey);
      await persist(tester, [original], [AnswerQuality.again]);
      await tester.runAsync(() => h.state.selectWordbook(book));
      expect(h.state.practiceWrongNotebookEntries.single.id, original.id);
      await h.mount(
        tester,
        PracticeNotebookPage(initialWordbookId: original.wordbookId),
      );
      final start = find.byKey(const ValueKey('practice-notebook-start'));
      await reveal(tester, start);
      await h.tap(tester, start);
      expect(
        tester
            .widget<PracticeSessionPage>(find.byType(PracticeSessionPage))
            .words
            .single
            .id,
        original.id,
      );
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'cross-book shared UID remains separate in round reason statistics',
    (tester) async {
      final a = h.words.first;
      final b = WordEntry(
        wordbookId: a.wordbookId + 1000,
        word: a.word,
        primaryGloss: a.primaryGloss,
        entryUid: 'shared',
        fields: const [],
        rawContent: '',
      );
      final c = WordEntry(
        wordbookId: a.wordbookId + 2000,
        word: a.word,
        primaryGloss: a.primaryGloss,
        entryUid: 'shared',
        fields: const [],
        rawContent: '',
      );
      await persist(tester, [b, c], [AnswerQuality.again, AnswerQuality.again]);
      expect(h.state.practiceSessionHistory.single.weakReasonCounts, {
        'spelling': 2,
      });
      final saved = (await tester.runAsync(
        () => h.state.readPracticeRecovery('source'),
      ))!;
      await h.mount(tester, PracticeSessionPage.recovered(saved));
      expect(
        find.text('2 answers · 2 entries · 2 to strengthen'),
        findsOneWidget,
      );
      await h.disposeUi(tester);
    },
  );

  testWidgets('German spelling at 375dp with enlarged text and keyboard', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    h.state.setUiLanguage('de');
    h.state.updatePracticeSessionPreferences(
      defaultQuestionType: PracticeQuestionType.spelling,
      showAnswerFeedbackDialog: false,
    );
    await h.mount(
      tester,
      PracticeSessionPage(title: 'Keyboard', words: [h.words.first]),
      textScale: 1.5,
    );
    final field = find.byKey(const ValueKey('practice-spelling-input'));
    await reveal(tester, field);
    await tester.enterText(field, h.words.first.word.toUpperCase());
    final i18n = AppI18n('de');
    final submit = find.widgetWithText(
      FilledButton,
      i18n.t('inline.ui.pages.practice_session_page.submit_4bdd5b'),
    );
    await reveal(tester, submit);
    await h.tap(tester, submit);
    final next = find.widgetWithText(
      FilledButton,
      i18n.t('toolbox.breathing.continue_select'),
    );
    await reveal(tester, next);
    await h.tap(tester, next);
    expect(h.state.practiceSessionHistory.single.objectiveCorrect, 1);
    expect(tester.takeException(), isNull);
    await h.disposeUi(tester);
  });

  testWidgets(
    'narrow spelling keeps a multiline prompt and input above the keyboard',
    (tester) async {
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 180);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      h.state.updatePracticeSessionPreferences(
        defaultQuestionType: PracticeQuestionType.spelling,
        showAnswerFeedbackDialog: false,
      );
      const meaning = 'Move\nforward\nslowly\nthen turn.';
      final word = h.words.first.copyWith(
        meaning: meaning,
        primaryGloss: meaning,
      );
      await h.mount(
        tester,
        PracticeSessionPage(title: 'Keyboard', words: [word]),
        textScale: 1.4,
      );
      final field = find.byKey(const ValueKey('practice-spelling-input'));
      final scrollable = find.byType(Scrollable).first;
      final position = tester.state<ScrollableState>(scrollable).position;
      await h.drive(tester, () => position.jumpTo(position.minScrollExtent));
      expect(find.text(meaning), findsOneWidget);
      final inputBounds = tester.getRect(field);
      expect(
        field.hitTestable(),
        findsOneWidget,
        reason: 'Spelling input at $inputBounds should be in the viewport',
      );
      expect(
        inputBounds.bottom,
        lessThanOrEqualTo(tester.getRect(scrollable).bottom),
      );
      expect(tester.getSize(field).height, greaterThanOrEqualTo(48));
      final i18n = AppI18n('en');
      expect(
        tester.getSemantics(field).getSemanticsData().hint,
        i18n.t(
          'inline.ui.pages.practice_session_page.type_the_correct_spelling_from_the_meaning_8184d0',
        ),
      );

      final settings = find.byKey(
        const ValueKey('practice-session-settings-toggle'),
      );
      await h.tap(tester, settings);
      expect(find.widgetWithText(ChoiceChip, 'Spelling'), findsOneWidget);
      await h.tap(tester, settings);
      expect(field.hitTestable(), findsOneWidget);

      await tester.enterText(field, word.word);
      await h.drive(
        tester,
        () => tester.testTextInput.receiveAction(TextInputAction.done),
      );
      final next = find.widgetWithText(
        FilledButton,
        i18n.t('toolbox.breathing.continue_select'),
      );
      await reveal(tester, next);
      await h.tap(tester, next);
      expect(h.state.practiceSessionHistory.single.objectiveCorrect, 1);
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    },
  );

  for (final language in ['zh', 'en', 'ja', 'de', 'fr', 'es', 'ru']) {
    testWidgets(
      '$language result at 375dp and enlarged text keeps actions reachable',
      (tester) async {
        tester.view.physicalSize = const Size(375, 812);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await persist(tester, [h.words.first], [AnswerQuality.hard]);
        final saved = (await tester.runAsync(
          () => h.state.readPracticeRecovery('source'),
        ))!;
        h.state.setUiLanguage(language);
        final takeCapture =
            Platform.environment['PRACTICE_RESULT_CAPTURE'] == '1' &&
            ['en', 'de'].contains(language);
        if (takeCapture) {
          await tester.runAsync(h.loadPreviewFont);
          await tester.runAsync(
            () => h.state.selectWordbook(
              h.database.getWordbooks().firstWhere(
                (b) => b.id == h.words.first.wordbookId,
              ),
            ),
          );
        }
        await h.mount(
          tester,
          PracticeSessionPage.recovered(saved),
          textScale: 1.5,
        );
        if (takeCapture) await capture(tester, '$language-result');
        final retry = find.byKey(const ValueKey('practice-result-reinforce'));
        await reveal(tester, retry);
        expect(tester.getSize(retry).height, greaterThanOrEqualTo(48));
        final notebook = find.byKey(const ValueKey('practice-result-notebook'));
        await reveal(tester, notebook);
        expect(tester.getSize(notebook).height, greaterThanOrEqualTo(48));
        if (takeCapture) await capture(tester, '$language-actions');
        expect(tester.takeException(), isNull);
        await h.disposeUi(tester);
      },
    );
  }
}
