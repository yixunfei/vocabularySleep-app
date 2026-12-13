import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/reading_draft.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_notebook_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_create_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_selection_page.dart';

import 'support/reading_notebook_fixture.dart';
import 'test_support/practice_recovery_harness.dart';

const _create = 'Create a reading passage with these words';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PracticeRecoveryHarness h;

  Future<void> tap(WidgetTester tester, Finder finder) async {
    if (finder.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        finder,
        210,
        scrollable: find.byType(Scrollable).first,
      );
    }
    await h.tap(tester, finder);
  }

  Future<void> scrollToTop(WidgetTester tester) => h.drive(tester, () {
    tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position
        .jumpTo(0);
  });

  Future<({int primaryBook, int secondBook})> setup(WidgetTester tester) async {
    final fixture = (await tester.runAsync(() async {
      FlutterSecureStorage.setMockInitialValues({});
      h = PracticeRecoveryHarness();
      await h.setUp();
      addTearDown(h.tearDown);
      return seedReadingNotebook(h.state, h.database);
    }))!;
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    return fixture;
  }

  Finder checkbox(String word) => find.descendant(
    of: find.widgetWithText(ListTile, word),
    matching: find.byType(Checkbox),
  );

  testWidgets('notebook recommends the first four words in its current order', (
    tester,
  ) async {
    final fixture = await setup(tester);
    final store = h.database.readingLibrary;
    await h.mount(
      tester,
      PracticeNotebookPage(
        initialWordbookId: fixture.primaryBook,
        initialReason: 'meaning',
      ),
      textScale: 1.4,
    );
    await tap(tester, find.widgetWithText(ChoiceChip, 'A-Z'));
    await tap(tester, find.text(_create));
    expect(find.text('Filtered notebook words · 7 words'), findsOneWidget);
    expect(find.text('Next · 4 words selected'), findsOneWidget);
    expect(store.draftCount, 0);
    for (final word in ['alto', 'bank', 'bravo', 'cedar', 'delta']) {
      final item = checkbox(word);
      if (item.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          item,
          180,
          scrollable: find.byType(Scrollable).first,
        );
      }
      expect(tester.widget<Checkbox>(item).value, word != 'delta');
    }
    await tap(tester, checkbox('bank'));
    await scrollToTop(tester);
    await tap(tester, find.text('Next · 3 words selected'));
    expect(find.byType(ReadingCreatePage), findsOneWidget);
    final selected = ReadingDraft.decode(store.draft()!).targets;
    expect(selected.map((word) => word.word), ['alto', 'bravo', 'cedar']);
    expect(selected.map((word) => word.wordbookId).toSet(), {
      fixture.primaryBook,
    });
    expect(store.list(), isEmpty);
    await h.disposeUi(tester);
  });

  testWidgets(
    'checked notebook entries survive cancelled meaning selection and split into passages',
    (tester) async {
      final fixture = await setup(tester);
      final receipts = h.sql.select('SELECT * FROM practice_answer_receipts');
      final events = h.sql.select('SELECT * FROM word_memory_events');
      final store = h.database.readingLibrary;
      await h.mount(
        tester,
        const PracticeNotebookPage(initialReason: 'meaning'),
        textScale: 1.4,
      );
      await tap(tester, find.widgetWithText(ChoiceChip, 'A-Z'));
      await tap(tester, find.byTooltip('Batch actions'));
      await tap(tester, find.byTooltip('Select all'));
      await tap(tester, find.text('alto'));
      await scrollToTop(tester);
      await tap(tester, find.text(_create));
      expect(find.text('Checked in the notebook · 7 words'), findsOneWidget);
      expect(find.text('Filtered notebook words · 8 words'), findsOneWidget);
      final next = find.text('Next · 7 words selected');
      await tap(tester, next);
      expect(find.text('bank · First review book'), findsOneWidget);
      expect(find.text('land beside a river'), findsWidgets);
      await h.drive(tester, tester.binding.handlePopRoute);
      expect(find.byType(ReadingSelectionPage), findsOneWidget);
      expect(next, findsOneWidget);
      expect(store.draftCount, 0);
      await tap(tester, next);
      final sheet = find.byType(BottomSheet);
      await tap(
        tester,
        find.descendant(of: sheet, matching: find.text('land beside a river')),
      );
      final missing = find.byType(AlertDialog);
      expect(
        find.descendant(
          of: missing,
          matching: find.text('echo · First review book'),
        ),
        findsOneWidget,
      );
      final input = find.descendant(
        of: missing,
        matching: find.byType(TextField),
      );
      await h.drive(tester, () => tester.enterText(input, 'a repeated sound'));
      await tap(
        tester,
        find.descendant(of: missing, matching: find.byType(FilledButton)),
      );
      expect(find.byType(ReadingCreatePage), findsOneWidget);
      final draft = ReadingDraft.decode(store.draft()!);
      expect(draft.targets.map((target) => target.word), [
        'bank',
        'bank',
        'bravo',
        'cedar',
        'delta',
        'echo',
        'flood',
      ]);
      final bank = draft.targets.where((target) => target.word == 'bank');
      expect(
        {for (final target in bank) target.wordbookId: target.meaning},
        {
          fixture.primaryBook: 'land beside a river',
          fixture.secondBook: 'a sloping surface',
        },
      );
      expect(
        draft.targets.singleWhere((target) => target.word == 'echo').meaning,
        'a repeated sound',
      );
      expect(find.text('Passage 1 · 6 words · English'), findsOneWidget);
      expect(find.text('Passage 2 · 1 words · English'), findsOneWidget);
      expect(draft.preview, isNull);
      expect(store.list(), isEmpty);
      expect(h.sql.select('SELECT * FROM practice_answer_receipts'), receipts);
      expect(h.sql.select('SELECT * FROM word_memory_events'), events);
      await h.disposeUi(tester);
    },
  );
}
