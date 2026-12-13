import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/ui/ai/ai_word_usage_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_result_words_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/word_detail_page.dart';

import 'test_support/pinned_practice_ui_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PinnedPracticeUiHarness h;
  setUp(() async {
    h = PinnedPracticeUiHarness(itemCount: 18);
    await h.setUp();
  });
  tearDown(() => h.tearDown());

  testWidgets(
    'fixed result opens frozen entries with bounded retryable reads',
    (tester) async {
      const frozenWord = 'last term';
      const frozenMeaning = 'frozen original meaning';
      h.edit(17, frozenWord, frozenMeaning, 0);
      final page = (await tester.runAsync(h.pin))!;
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await h.mount(
        tester,
        PracticeSessionPage.pinned(page),
        textScale: 1.4,
        settle: false,
      );
      await h.settlePinned(tester);
      final remember = find.widgetWithText(FilledButton, 'Remembered');
      for (var index = 0; index < 18; index++) {
        await h.tap(tester, remember, settle: false);
        await h.settlePinned(tester);
      }
      expect(
        find.byKey(const ValueKey('practice-session-result')),
        findsOneWidget,
      );
      h.edit(17, 'current term', 'edited definition', 1);
      final receipts = h.sql.select('SELECT * FROM practice_answer_receipts');
      final events = h.sql.select('SELECT * FROM word_memory_events');
      expect(receipts, hasLength(18));
      expect(events, hasLength(18));

      final group = find.text('Remembered words');
      await tester.scrollUntilVisible(
        group,
        160,
        scrollable: find.byType(Scrollable).first,
      );
      await h.tap(tester, group);
      h.repository.failPreview = true;
      await h.tap(tester, find.text('Browse all 18 words'), settle: false);
      await h.settlePinned(tester);
      expect(find.byType(PracticeResultWordsPage), findsOneWidget);
      expect(
        find.text('Word details could not be loaded. Try again.'),
        findsOneWidget,
      );

      h.repository
        ..failPreview = false
        ..previewLengthLimit = 4;
      h.repository.previewLengths.clear();
      await h.tap(tester, find.text('Retry'), settle: false);
      await h.settlePinned(tester);
      expect(h.repository.previewLengths, [16, 8, 4, 4, 8, 4, 4]);
      final next = find.text('Next page');
      await tester.scrollUntilVisible(next, 200);
      await h.tap(tester, next, settle: false);
      await h.settlePinned(tester);
      expect(h.repository.previewLengths.last, 2);
      expect(next, findsNothing);
      final last = find.widgetWithText(ListTile, frozenWord);
      expect(last, findsOneWidget);
      expect(find.text('current term'), findsNothing);
      await h.tap(tester, last);
      final detail = tester.widget<WordDetailPage>(find.byType(WordDetailPage));
      expect(detail.initialWord.entryUid, h.words[17].entryUid);
      expect(detail.initialWord.displayMeaning, frozenMeaning);
      expect(find.text(frozenMeaning, findRichText: true), findsWidgets);
      expect(find.text('current term'), findsNothing);
      await h.tap(tester, find.byTooltip('AI study assistant'));
      final coach = tester.widget<AiWordUsagePage>(
        find.byType(AiWordUsagePage),
      );
      expect(coach.entry.displayMeaning, frozenMeaning);
      await h.drive(tester, tester.binding.handlePopRoute);
      await h.drive(tester, tester.binding.handlePopRoute);
      expect(last, findsOneWidget);
      expect(h.sql.select('SELECT * FROM practice_answer_receipts'), receipts);
      expect(h.sql.select('SELECT * FROM word_memory_events'), events);
      await h.disposeUi(tester);
    },
  );
}
