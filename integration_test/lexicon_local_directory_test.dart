import 'dart:convert';
import 'dart:io';
import 'dart:ui' show SemanticsRole;

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:vocabulary_sleep_app/src/app/app_dependencies.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_local_directory_v2.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/more_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/wordbook_management_page.dart';
import 'package:vocabulary_sleep_app/src/ui/ui_copy.dart';
import 'package:vocabulary_sleep_app/src/ui/widgets/setting_tile.dart';

import 'support/learning_page_profile_support.dart';
import 'support/lexicon_real50k_application.dart';
import 'support/lexicon_runtime_session.dart';
import 'support/practice_process_sandbox.dart';

const _toefl = '61ff4afb-483e-5912-b2af-7fe8aea59ecf';
const _cet8 = 'b15db7c5-11f2-58cb-8404-bd41df51903d';
const _wordIt = 'fd74ab62-bfcb-5144-a6bc-9d3a0f7b0516';
const _wordItName = 'Word It! 优先顺序高考单词';
const _thirdBook = '20ddd29e-dfe1-5a07-8844-23947d3d3258';
const _catalogSha =
    'deafb1ac1abf525a3bafbd0fd95bd8b28bf1fa5088d29c9d8eac0f25bd5399bf';
const _testedBooks = {_toefl: '猴哥托福词频蓝宝书', _cet8: '英语专业八级大纲词汇'};

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  WidgetController.hitTestWarningShouldBeFatal = true;
  testWidgets(
    'AppShell browses the pinned 967-book directory and installs on demand',
    runLexiconDirectoryAcceptance,
    timeout: const Timeout(Duration(minutes: 12)),
  );
}

Future<void> runLexiconDirectoryAcceptance(WidgetTester tester) async {
  final sandbox = PracticeProcessSandbox.open();
  final phase = practiceProcessSetting('PRACTICE_PROCESS_TEST_PHASE');
  expect(phase, isIn(['install', 'reopen']));
  final path =
      Platform.environment['LEXICON_DIRECTORY_FIXTURE'] ??
      const String.fromEnvironment('LEXICON_DIRECTORY_FIXTURE');
  expect(p.isAbsolute(path), isTrue);
  const shaDefine = String.fromEnvironment('LEXICON_DIRECTORY_FIXTURE_SHA256');
  final expectedSha =
      Platform.environment['LEXICON_DIRECTORY_FIXTURE_SHA256'] ??
      (shaDefine.isEmpty ? _catalogSha : shaDefine);
  final localPackages = int.parse(
    Platform.environment['LEXICON_DIRECTORY_LOCAL_PACKAGES'] ??
        const String.fromEnvironment(
          'LEXICON_DIRECTORY_LOCAL_PACKAGES',
          defaultValue: '2',
        ),
  );
  final install = phase == 'install';
  expect(await File(sandbox.databasePath).exists(), !install);
  final output = File(
    p.join(sandbox.root.path, 'offline-directory-$phase.json'),
  );
  expect(await output.exists(), isFalse);
  final previousPaths = PathProviderPlatform.instance;
  final previousSecrets = FlutterSecureStoragePlatform.instance;
  final previousHttp = HttpOverrides.current;
  PathProviderPlatform.instance = sandbox;
  FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
  HttpOverrides.global = ProfileOfflineHttp();
  final elapsed = <String, int>{};
  final watch = Stopwatch()..start();
  LexiconRuntimeSession? runtime;
  AppDependencies? app;
  try {
    final directory = await LexiconLocalDirectoryV2.open(
      path,
      expectedSha256: expectedSha,
    );
    elapsed['loadMetadata'] = watch.elapsedMicroseconds;
    expect(directory.categories, hasLength(19));
    final books = directory.filter();
    expect(books, hasLength(967));
    final held = books.where((book) => !book.structureComplete).length;
    expect(localPackages, isIn([2, books.length - held]));
    final ready = directory.filter(availableOnly: true);
    expect(ready, hasLength(localPackages));
    final fixture = jsonDecode(await File(path).readAsString()) as Map;
    final reviewed = List<Map<String, dynamic>>.from(
      fixture['reviewedGlosses'] as List? ?? const [],
    );
    final reviewedBooks = {
      for (final row in reviewed)
        row['bookId'] as String: ready.singleWhere(
          (book) => book.id == row['bookId'],
        ),
    };
    final wordItAvailable = ready.any((book) => book.id == _wordIt);
    final testedBooks = {
      ..._testedBooks,
      if (wordItAvailable) _wordIt: _wordItName,
      for (final book in reviewedBooks.values) book.id: book.name,
    };
    expect(ready.map((b) => b.id), containsAll(testedBooks.keys));
    runtime = await LexiconRuntimeSession.open(sandbox.root.path);
    if (install) configureLexiconProfile(runtime.database);
    expect(
      runtime.catalog.installedBookIds(),
      install ? isEmpty : testedBooks.keys.toSet(),
    );
    app = real50kDependencies(
      runtime.database,
      runtime,
      offlineDirectory: directory,
    );
    final state = await mountLexiconProfileApp(tester, app);
    await _browse(
      tester,
      state,
      elapsed,
      localPackages,
      wordItCanInstall: wordItAvailable && install,
    );
    if (install) expect(runtime.catalog.installedBookIds(), isEmpty);
    final installedIds = <String>{};
    for (final entry in testedBooks.entries) {
      final id = entry.key;
      await _search(tester, entry.value);
      _expectCount(tester, AppI18n(state.uiLanguage), 1);
      final row = find.byKey(ValueKey('lexicon-directory-book:$id'));
      expect(
        row,
        findsOneWidget,
        reason: 'The selected directory row is built',
      );
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      final status = find.byKey(ValueKey('lexicon-directory-status:$id'));
      final button = find.byKey(ValueKey('lexicon-directory-install:$id'));
      if (install) {
        expect(button, findsOneWidget);
        _expectTouchTarget(tester, button);
        expect(tester.widget<TextButton>(button).enabled, isTrue);
        final action = find
            .descendant(of: button, matching: find.byType(InkWell))
            .hitTestable();
        expect(action, findsOneWidget);
        watch.reset();
        await tester.tap(action);
        await profileUntil(
          tester,
          () => status.evaluate().isNotEmpty,
          timeout: const Duration(minutes: 3),
        );
        elapsed['install:$id'] = watch.elapsedMicroseconds;
        installedIds.add(id);
        expect(runtime.catalog.installedBookIds(), installedIds);
      }
      expect(status, findsOneWidget);
      expect(button, findsNothing);
    }
    final counts = {
      for (final book in state.wordbooks.where((book) => !book.isSystem))
        book.name: book.wordCount,
    };
    expect(counts, {
      '猴哥托福词频蓝宝书': 12911,
      '英语专业八级大纲词汇': 12836,
      if (wordItAvailable) _wordItName: 220,
      for (final book in reviewedBooks.values) book.name: book.itemCount,
    });
    final verified = await _verifyReviewedGlosses(
      state,
      runtime,
      reviewedBooks,
      reviewed,
    );
    expect(tester.takeException(), isNull);
    await output.create(exclusive: true);
    await output.writeAsString(
      jsonEncode({
        'platform': Platform.operatingSystem,
        'pid': pid,
        'phase': phase,
        'catalogSha256': expectedSha,
        'entries': 967,
        'categories': 19,
        'held': held,
        'localPackages': localPackages,
        'installed': counts,
        'elapsedMicros': elapsed,
        if (verified.isNotEmpty) 'reviewedGlosses': verified,
      }),
      flush: true,
    );
  } finally {
    await app?.appState.closePracticePersistence();
    await runtime?.catalog.close();
    await tester.pumpWidget(const SizedBox.shrink());
    if (app != null && !app.appState.isDisposed) app.appState.dispose();
    if (app == null) runtime?.database.dispose();
    PathProviderPlatform.instance = previousPaths;
    FlutterSecureStoragePlatform.instance = previousSecrets;
    HttpOverrides.global = previousHttp;
  }
}

Future<List<Map<String, Object?>>> _verifyReviewedGlosses(
  AppState state,
  LexiconRuntimeSession runtime,
  Map<String, LexiconDirectoryBookV2> books,
  List<Map<String, dynamic>> reviewed,
) async {
  final verified = <Map<String, Object?>>[];
  for (final book in books.values) {
    final installed = state.wordbooks.singleWhere(
      (row) => !row.isSystem && row.name == book.name,
    );
    await state.selectWordbook(installed);
    await state.loadSelectedWordbook();
    expect(state.words, hasLength(book.itemCount));
    for (final row in reviewed.where((row) => row['bookId'] == book.id)) {
      final position = row['position'] as int;
      final word = state.words[position];
      final detail = await state.wordDetailsForEntry(word);
      expect(detail.word, row['lemma']);
      expect(detail.displayMeaning, row['meaning']);
      final reference = runtime.database.isolatedConnection
          .select(
            '''SELECT s.book_item_id,s.entry_id,r.revision
        FROM v2_app_word_refs r JOIN v2_study_items s USING(study_id)
        WHERE r.word_id=? AND s.book_id=?''',
            [word.id, book.id],
          )
          .single;
      final actual = {
        'bookId': book.id,
        'position': position,
        'itemId': reference['book_item_id'],
        'entryId': reference['entry_id'],
        'lemma': detail.word,
        'meaning': detail.displayMeaning,
        'revision': reference['revision'],
      };
      expect(actual, {for (final key in actual.keys) key: row[key]});
      verified.add(actual);
    }
  }
  return verified;
}

Future<void> _browse(
  WidgetTester tester,
  AppState state,
  Map<String, int> elapsed,
  int localPackages, {
  required bool wordItCanInstall,
}) async {
  final i18n = AppI18n(state.uiLanguage);
  final more = find
      .byWidgetPredicate(
        (widget) =>
            widget is NavigationDestination &&
            widget.label == pageLabelMore(i18n),
      )
      .hitTestable();
  expect(more, findsOneWidget);
  await tester.tap(more);
  await tester.pumpAndSettle();
  final management = find.ancestor(
    of: find.text(
      i18n.t('inline.ui.pages.help_center_page.wordbook_management_7c76ef'),
    ),
    matching: find.byType(SettingTile),
  );
  final moreList = find.descendant(
    of: find.byType(MorePage),
    matching: find.byType(Scrollable),
  );
  await tester.scrollUntilVisible(management, 220, scrollable: moreList);
  await Scrollable.ensureVisible(tester.element(management), alignment: 0.3);
  await tester.pumpAndSettle();
  expect(management.hitTestable(), findsOneWidget);
  await tester.tap(management.hitTestable());
  await tester.pumpAndSettle();
  expect(find.byType(WordbookManagementPage), findsOneWidget);
  final directory = find.byKey(const ValueKey('lexicon-offline-directory'));
  await tester.ensureVisible(directory);
  _expectTouchTarget(tester, directory);
  final watch = Stopwatch()..start();
  expect(directory.hitTestable(), findsOneWidget);
  await tester.tap(directory.hitTestable());
  await tester.pumpAndSettle();
  elapsed['openDirectory'] = watch.elapsedMicroseconds;
  final results = find.byKey(const ValueKey('lexicon-directory-results'));
  _expectCount(tester, i18n, 967);
  watch.reset();
  await tester.drag(results, const Offset(0, -420));
  await tester.pumpAndSettle();
  elapsed['scroll'] = watch.elapsedMicroseconds;
  watch.reset();
  await _selectCategory(tester, '7.托福', scroll: 240);
  _expectCount(tester, i18n, 21);
  elapsed['categoryFilter'] = watch.elapsedMicroseconds;
  await _selectCategory(tester, '', scroll: -240);
  watch.reset();
  await _search(tester, 'word it!');
  elapsed['nameSearch'] = watch.elapsedMicroseconds;
  expect(
    find.byKey(const ValueKey('lexicon-directory-status:$_wordIt')),
    wordItCanInstall ? findsNothing : findsOneWidget,
  );
  expect(
    find.byKey(const ValueKey('lexicon-directory-install:$_wordIt')),
    wordItCanInstall ? findsOneWidget : findsNothing,
  );
  if (localPackages == 2) {
    await _search(tester, '2023恋练有词考研英语词汇');
    expect(
      find.byKey(const ValueKey('lexicon-directory-status:$_thirdBook')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('lexicon-directory-install:$_thirdBook')),
      findsNothing,
    );
  }
  await _search(tester, '');
  await tester.tap(find.byKey(const ValueKey('lexicon-directory-available')));
  await tester.pumpAndSettle();
  _expectCount(tester, i18n, localPackages);
}

void _expectTouchTarget(WidgetTester tester, Finder button) {
  final size = tester.getSize(button);
  expect(size.width, greaterThanOrEqualTo(48));
  expect(size.height, greaterThanOrEqualTo(48));
}

Future<void> _selectCategory(
  WidgetTester tester,
  String value, {
  required double scroll,
}) async {
  await tester.tap(find.byKey(const ValueKey('lexicon-directory-category')));
  await tester.pumpAndSettle();
  final menu = find.byWidgetPredicate(
    (widget) =>
        widget is Semantics && widget.properties.role == SemanticsRole.menu,
  );
  expect(menu, findsOneWidget);
  final option = find.descendant(
    of: menu,
    matching: find.byKey(ValueKey('lexicon-directory-category:$value')),
  );
  final scrollable = find.descendant(
    of: menu,
    matching: find.byType(Scrollable),
  );
  await tester.scrollUntilVisible(option, scroll, scrollable: scrollable);
  await tester.pumpAndSettle();
  final action = find
      .ancestor(of: option, matching: find.byType(InkWell))
      .hitTestable();
  expect(action, findsOneWidget, reason: 'Category $value accepts taps');
  await tester.tap(action);
  await tester.pumpAndSettle();
}

Future<void> _search(WidgetTester tester, String name) async {
  final search = find.byKey(const ValueKey('lexicon-directory-search'));
  await tester.tap(search);
  await tester.pump();
  await tester.enterText(search, name);
  final editable = find.descendant(
    of: search,
    matching: find.byType(EditableText),
  );
  expect(tester.widget<EditableText>(editable).controller.text, name);
  await tester.testTextInput.receiveAction(TextInputAction.search);
  await tester.pumpAndSettle();
}

void _expectCount(WidgetTester tester, AppI18n i18n, int expected) {
  final count = tester.widget<Text>(
    find.byKey(const ValueKey('lexicon-directory-count')),
  );
  expect(
    count.data,
    i18n.t('lexicon.directory.result_count', params: {'count': expected}),
  );
}
