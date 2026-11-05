import 'package:vocabulary_sleep_app/src/models/indexed_word_entries.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:vocabulary_sleep_app/main_native.dart' as application;
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/app_shell.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/library_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/word_detail_page.dart';
import 'package:vocabulary_sleep_app/src/ui/widgets/word_row.dart';
import 'support/practice_process_sandbox.dart';
import 'support/learning_profile_dataset.dart';
import 'support/learning_page_profile_support.dart';
import 'support/learning_search_page_profile_support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'real50k input to search rows profile',
    (tester) async {
      tester.testTextInput.register();
      addTearDown(tester.testTextInput.unregister);
      final sandbox = PracticeProcessSandbox.open();
      PathProviderPlatform.instance = sandbox;
      FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
      HttpOverrides.global = ProfileOfflineHttp();
      final dataset = await seedProfileDataset(sandbox);
      final errorHandler = FlutterError.onError;
      application.main();
      await profileUntil(
        tester,
        () => find.byType(AppShell).evaluate().isNotEmpty,
      );
      final state = ProviderScope.containerOf(
        tester.element(find.byType(AppShell)),
      ).read(appStateProvider);
      await profileUntil(tester, () => state.initialized);
      FlutterError.onError = errorHandler;
      final book = state.wordbooks.firstWhere(
        (b) => b.path == profileSourcePath,
      );
      if (state.selectedWordbook?.id != book.id) {
        await state.selectWordbook(book);
      }
      final loadWatch = Stopwatch()..start();
      await state.loadSelectedWordbook();
      loadWatch.stop();
      expect(state.words.length, 50000);
      final indexed = state.words as IndexedWordEntries;
      final initialRetained = indexed.retainedWordCount;
      expect(initialRetained, lessThanOrEqualTo(60));
      // Select a distant fixture via SQL, without scanning/hydrating the UI scope.
      final targetSql = sqlite3.open(
        sandbox.databasePath,
        mode: OpenMode.readOnly,
      );
      final targetId =
          targetSql.select(
                'SELECT id FROM words WHERE wordbook_id=? AND length(word)>=12 '
                'ORDER BY sort_index DESC,id DESC LIMIT 1',
                [book.id],
              ).single['id']
              as int;
      targetSql.dispose();
      final target = indexed[indexed.indexForId(targetId)];
      state.setSearchMode(SearchMode.word);
      final nav = Navigator.of(tester.element(find.byType(AppShell)));
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: LibraryPage()),
        ),
      );
      await tester.pumpAndSettle();
      final library = find.byType(LibraryPage).last;
      final input = find
          .descendant(of: library, matching: find.byType(TextField))
          .first;
      final rows = find.descendant(of: library, matching: find.byType(WordRow));
      expect(RegExp(r'^[A-Za-z]+$').hasMatch(target.word), isTrue);
      final sql = sqlite3.open(sandbox.databasePath, mode: OpenMode.readOnly);
      final fuzzyPattern = '%${target.word.toLowerCase().split('').join('%')}%';
      final fuzzyRows = sql.select(
        'SELECT id FROM words WHERE wordbook_id=? AND '
        '(search_word_compact LIKE ? OR search_details_compact LIKE ?) '
        'ORDER BY sort_index,id',
        [book.id, fuzzyPattern, fuzzyPattern],
      );
      final fuzzyFirstId = fuzzyRows.first['id'] as int;
      final fuzzyCount = fuzzyRows.length;
      sql.dispose();
      final checkedModes = <String>[];
      final modeProfiles = <String, Object?>{};
      final pagination = <String, Object?>{};
      final segments = find.descendant(
        of: library,
        matching: find.byType(SegmentedButton<SearchMode>),
      );
      for (final mode in SearchMode.values) {
        debugPrint('SEARCH_PROFILE ${mode.name}');
        final control = tester.widget<SegmentedButton<SearchMode>>(segments);
        final label =
            (control.segments.singleWhere((s) => s.value == mode).label!
                    as Text)
                .data!;
        final choice = find.descendant(
          of: segments,
          matching: find.text(label),
        );
        await tester.ensureVisible(choice);
        await tester.tap(choice);
        await tester.pump();
        expect(state.searchMode, mode);
        final query = mode == SearchMode.meaning
            ? (target.meaning ?? '')
            : target.word;
        expect(query, isNotEmpty);
        final expectedId = mode == SearchMode.fuzzy ? fuzzyFirstId : target.id;
        modeProfiles[mode.name] = await sampleSearchMode(
          tester,
          state,
          library,
          input,
          rows,
          query,
          expectedId!,
          mode == SearchMode.fuzzy
              ? fuzzyRows.map((row) => row['id'] as int).toSet()
              : {expectedId},
        );
        checkedModes.add(mode.name);
      }
      final wordControl = tester.widget<SegmentedButton<SearchMode>>(segments);
      final wordLabel =
          (wordControl.segments
                      .singleWhere((s) => s.value == SearchMode.word)
                      .label!
                  as Text)
              .data!;
      final wordChoice = find.descendant(
        of: segments,
        matching: find.text(wordLabel),
      );
      await tester.ensureVisible(wordChoice);
      await tester.tap(wordChoice);
      await tester.pump();
      expect(state.searchMode, SearchMode.word);
      // Exercise cancellation of pending debounce work before the final input.
      await tester.enterText(input, 'unfinished');
      await tester.pump(const Duration(milliseconds: 20));
      await tester.enterText(input, '龘龘龘龘龘龘');
      await tester.pump(const Duration(milliseconds: 20));
      await tester.enterText(input, target.word);
      await profileUntil(
        tester,
        () =>
            state.searchQuery == target.word &&
            !state.wordbookSearchInProgress &&
            tester.widgetList<WordRow>(rows).any((r) => r.word.id == target.id),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(state.searchQuery, target.word);
      final targetRow = rows.evaluate().firstWhere(
        (e) => (e.widget as WordRow).word.id == target.id,
      );
      final targetFinder = find.byWidget(targetRow.widget);
      await tester.ensureVisible(targetFinder);
      await tester.tap(targetFinder);
      await profileUntil(
        tester,
        () => find.byType(WordDetailPage).evaluate().isNotEmpty,
      );
      expect(
        tester
            .widget<WordDetailPage>(find.byType(WordDetailPage))
            .initialWord
            .id,
        target.id,
      );
      expect(
        find.descendant(
          of: find.byType(WordDetailPage),
          matching: find.text(target.word),
        ),
        findsWidgets,
      );
      nav.pop();
      await tester.pumpAndSettle();
      await tester.ensureVisible(input);
      await tester.tap(
        find.descendant(of: input, matching: find.byIcon(Icons.close_rounded)),
      );

      await profileUntil(
        tester,
        () =>
            state.searchQuery.isEmpty &&
            !state.wordbookSearchInProgress &&
            rows.evaluate().isNotEmpty,
      );
      final prefixLength = int.parse(
        Platform.environment['SEARCH_PROFILE_PREFIX_LENGTH'] ?? '65',
      );
      expect(prefixLength, inInclusiveRange(65, 300));
      final referenceLimit = prefixLength + 60;
      for (final mode in [SearchMode.word, SearchMode.fuzzy]) {
        debugPrint('SEARCH_PAGINATION ${mode.name}');
        await scrollSearchToTop(tester, library);
        debugPrint('SEARCH_PAGE top');
        await tester.ensureVisible(input);
        final control = tester.widget<SegmentedButton<SearchMode>>(segments);
        final label =
            (control.segments.singleWhere((s) => s.value == mode).label!
                    as Text)
                .data!;
        final choice = find.descendant(
          of: segments,
          matching: find.text(label),
        );
        await tester.ensureVisible(choice);
        await tester.tap(choice);
        await tester.pump();
        debugPrint('SEARCH_PAGE mode selected');
        const query = 'tion';
        final reference = sqlite3.open(
          sandbox.databasePath,
          mode: OpenMode.readOnly,
        );
        final predicate = mode == SearchMode.word
            ? 'search_word LIKE ?'
            : '(search_word_compact LIKE ? OR search_details_compact LIKE ?)';
        final pattern = mode == SearchMode.word ? '%tion%' : '%t%i%o%n%';
        final expectedIds = reference
            .select(
              'SELECT id FROM words WHERE wordbook_id=? AND $predicate '
              'ORDER BY sort_index,id LIMIT $referenceLimit',
              [book.id, pattern, if (mode == SearchMode.fuzzy) pattern],
            )
            .map((r) => r['id'] as int)
            .toList();
        reference.dispose();
        expect(expectedIds.length, referenceLimit);
        debugPrint('SEARCH_PAGE reference ready');
        await tester.enterText(input, query);
        debugPrint('SEARCH_PAGE query entered');
        await profileUntil(
          tester,
          () => state.searchQuery == query && !state.wordbookSearchInProgress,
        );
        await scrollSearchToTop(tester, library);
        expect(
          tester
              .widgetList<WordRow>(rows)
              .any((r) => r.word.id == expectedIds.first),
          isTrue,
          reason: 'First result after returning to top',
        );
        debugPrint('SEARCH_PAGE results ready');
        pagination[mode.name] = await verifySearchPagination(
          tester,
          library,
          rows,
          expectedIds,
          prefixLength: prefixLength,
        );
      }
      nav.pop();
      await tester.pumpAndSettle();
      await state.closePracticePersistence();
      expect(indexed.retainedWordCount, lessThanOrEqualTo(240));
      final result = <String, Object?>{
        'dataset': dataset,
        'target': target.word,
        'wordCount': state.words.length,
        'explicitLoadMicrosSingleSample': loadWatch.elapsedMicroseconds,
        'initialRetainedWordCount': initialRetained,
        'finalRetainedWordCount': indexed.retainedWordCount,
        'modeProfiles': modeProfiles,
        'pagination': pagination,
        'includesDebounce': true,
        'checkedModes': checkedModes,
        'fuzzyMatchCount': fuzzyCount,
        'fuzzyFirstId': fuzzyFirstId,
        'rapidInputFinalQueryVerified': true,
        'detailAndReturnVerified': true,
        'clearButtonVerified': true,
        'limitations':
            'Windows Profile, harness navigation and test keyboard; four modes timed with tester polling; pagination checks configured prefix in both directions only, not device/IME evidence.',
      };
      File(
        '${sandbox.root.path}/search-page-profile.json',
      ).writeAsStringSync(jsonEncode(result));
    },
    skip: Platform.environment['RUN_NATIVE_SEARCH_PROFILE'] != '1',
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
