import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/models/study_startup_tab.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/study_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/wordbook_management_page.dart';

import 'support/lexicon_fixture_picker.dart';
import 'test_support/practice_recovery_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  _registerTodayPlanCases();
  _registerWordbookManagementCases();
}

void _registerTodayPlanCases() {
  testWidgets('hub study opens plan and actual session in two taps', (
    tester,
  ) async {
    final h = await _startLearningFixture(tester);
    final showPractice = ValueNotifier(false);
    addTearDown(showPractice.dispose);
    await h.mount(
      tester,
      ValueListenableBuilder<bool>(
        valueListenable: showPractice,
        builder: (_, opened, _) => opened
            ? const PracticePage()
            : StudyPage(
                isActive: true,
                selectedTab: StudyStartupTab.play,
                onSelectTab: (_) {},
                onOpenPractice: () => showPractice.value = true,
                onAttachLibraryScrollToTop: (_) {},
              ),
      ),
    );
    final plan = find.text('Review 0 · New 2 · Deferred 0');
    await _waitForLearningFinder(tester, plan);
    await h.tap(tester, find.byKey(const ValueKey('study-practice-plan')));
    await _waitForLearningFinder(tester, plan);
    expect(find.text('7-word warmup'), findsNothing);
    await h.tap(tester, find.byKey(const ValueKey('practice-today-start')));
    final session = find.byType(PracticeSessionPage);
    await _waitForLearningFinder(tester, session);
    expect(
      tester
          .widget<PracticeSessionPage>(session)
          .words
          .map((entry) => entry.id),
      h.words.map((entry) => entry.id),
    );
    await h.disposeUi(tester);
  });

  testWidgets('hub goal wizard updates today preview before launch', (
    tester,
  ) async {
    final h = await _startLearningFixture(tester);
    await h.mount(tester, const PracticePage());
    await h.tap(tester, find.byKey(const ValueKey('practice-goal-entry')));
    final next = find.text(AppI18n('en').t('practice.learning.wizard_next'));
    await h.tap(tester, next);
    await h.tap(tester, next);
    await tester.enterText(find.byType(TextField), '1');
    await h.tap(
      tester,
      find.text(AppI18n('en').t('practice.learning.wizard_save')),
    );
    expect(h.state.learningGoal!.dailyNewQuota, 1);
    await _waitForLearningFinder(
      tester,
      find.text('Review 0 · New 1 · Deferred 0'),
    );
    await h.tap(tester, find.byKey(const ValueKey('practice-today-start')));
    final session = find.byType(PracticeSessionPage);
    await _waitForLearningFinder(tester, session);
    expect(
      tester.widget<PracticeSessionPage>(session).words.single.id,
      h.words.first.id,
    );
    await h.disposeUi(tester);
  });
}

void _registerWordbookManagementCases() {
  Finder actionOnBook(String name, String action) => find.descendant(
    of: find.ancestor(of: find.text(name), matching: find.byType(Card)),
    matching: find.text(action),
  );

  Future<void> reveal(
    PracticeRecoveryHarness h,
    WidgetTester tester,
    Finder action,
  ) async {
    if (action.evaluate().isEmpty) {
      await h.drive(tester, () => tester.scrollUntilVisible(action, 150));
    }
  }

  testWidgets('wordbook management shows quick actions and opens editor', (
    tester,
  ) async {
    final h = await _startLearningFixture(tester);
    await h.mount(tester, const WordbookManagementPage());
    expect(find.text('New wordbook'), findsOneWidget);
    expect(find.text('Import wordbook'), findsOneWidget);
    expect(find.text('Download online wordbooks'), findsOneWidget);
    final edit = actionOnBook('Original book', 'Edit');
    await reveal(h, tester, edit);
    expect(actionOnBook('Original book', 'Rename'), findsOneWidget);
    await h.tap(tester, edit);

    await _waitForLearningFinder(tester, find.text('alpha'));
    expect(find.text('Original book'), findsWidgets);
    expect(find.text('Add word'), findsWidgets);
    await h.disposeUi(tester);
  });

  testWidgets('wordbook management renames and imports into the library', (
    tester,
  ) async {
    final h = await _startLearningFixture(tester);
    final originalId = h.state.selectedWordbook!.id;
    FilePicker? previousPicker;
    try {
      previousPicker = FilePicker.platform;
    } catch (_) {
      // Widget tests can run without a registered platform picker.
    }
    final source = File.fromUri(h.temp.uri.resolve('import.csv'));
    source.writeAsStringSync('word,meaning\ngamma,third\n');
    final picker = LexiconFixturePicker()..file = source;
    FilePicker.platform = picker;
    addTearDown(() {
      picker.file = null;
      if (previousPicker case final previous?) FilePicker.platform = previous;
    });

    await h.mount(tester, const WordbookManagementPage());
    final rename = actionOnBook('Original book', 'Rename');
    await reveal(h, tester, rename);
    await h.tap(tester, rename);
    await tester.enterText(find.byType(TextField).last, 'Renamed Pack');
    await h.tap(tester, find.text('OK'));
    await _waitForLearningFinder(tester, find.text('Renamed Pack'));
    expect(
      h.database.getWordbooks().singleWhere((b) => b.id == originalId).name,
      'Renamed Pack',
    );

    final import = find.text('Import wordbook');
    await h.drive(tester, () => tester.scrollUntilVisible(import, -150));
    await h.tap(tester, import);
    await h.tap(tester, find.text('Continue'));
    final field = find.byType(TextField);
    await _waitForLearningFinder(tester, field);
    await tester.enterText(field.last, 'Imported Pack');
    await h.tap(tester, find.text('Import'), settle: false);
    await _waitForLearningFixture(tester, 'imported library state', () {
      final selected = h.state.selectedWordbook;
      return !h.state.busy && selected?.path == source.path;
    });
    final imported = h.database.getWordbooks().singleWhere(
      (book) => book.path == source.path,
    );
    expect(imported.name, 'Imported Pack');
    expect(h.database.getWords(imported.id).map((entry) => entry.word), [
      'gamma',
    ]);
    await h.disposeUi(tester);
  });

  testWidgets('wordbook management allows deleting removable built-ins', (
    tester,
  ) async {
    const builtinPath = 'builtin:dict:smoke-removable';
    final h = await _startLearningFixture(
      tester,
      prepare: (h) => h.database.importWordbook(
        sourcePath: builtinPath,
        name: 'Built-in Pack',
        entries: const [
          WordEntryPayload(word: 'builtin', primaryGloss: 'system', fields: []),
        ],
      ),
    );
    await h.mount(tester, const WordbookManagementPage());
    final action = actionOnBook('Built-in Pack', 'Delete');
    await reveal(h, tester, action);
    await h.tap(tester, action);
    await h.tap(tester, find.widgetWithText(FilledButton, 'Delete'));

    expect(
      h.database.getWordbooks().any((book) => book.path == builtinPath),
      isFalse,
    );
    expect(
      h.database.getWordbooks().any(
        (book) => book.path == 'custom:recovery-ui',
      ),
      isTrue,
    );
    await h.disposeUi(tester);
  });
}

Future<PracticeRecoveryHarness> _startLearningFixture(
  WidgetTester tester, {
  Future<void> Function(PracticeRecoveryHarness)? prepare,
}) async {
  FlutterSecureStorage.setMockInitialValues({});
  final h = PracticeRecoveryHarness();
  await tester.runAsync(() async {
    await h.setUp();
    addTearDown(h.tearDown);
    await prepare?.call(h);
    await h.state.init();
    final book = h.database.getWordbooks().singleWhere(
      (book) => book.path == 'custom:recovery-ui',
    );
    await h.state.selectWordbook(book);
  });
  return h;
}

Future<void> _waitForLearningFinder(WidgetTester tester, Finder finder) =>
    _waitForLearningFixture(
      tester,
      finder.describeMatch(Plurality.many),
      () => finder.evaluate().isNotEmpty,
    );

Future<void> _waitForLearningFixture(
  WidgetTester tester,
  String description,
  bool Function() ready,
) async {
  await tester.runAsync(() async {
    final elapsed = Stopwatch()..start();
    while (!ready()) {
      if (elapsed.elapsed > const Duration(seconds: 10)) {
        throw StateError('Learning fixture did not reach $description');
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await tester.pump(const Duration(milliseconds: 100));
    }
  });
}
