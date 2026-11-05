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
import 'package:vocabulary_sleep_app/src/ui/widgets/word_row.dart';
import 'support/practice_process_sandbox.dart';
import 'support/learning_profile_dataset.dart';
import 'support/learning_page_profile_support.dart';
import 'support/learning_search_page_profile_support.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  testWidgets(
    'real50k live forward and reverse scroll frames',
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
      state.setSearchMode(SearchMode.word);
      await tester.enterText(input, 'tion');
      await profileUntil(
        tester,
        () => state.searchQuery == 'tion' && !state.wordbookSearchInProgress,
      );
      final sql = sqlite3.open(sandbox.databasePath, mode: OpenMode.readOnly);
      late List<int> expectedIds;
      try {
        expectedIds = sql
            .select(
              "SELECT id FROM words WHERE wordbook_id=? AND search_word_compact LIKE '%tion%' ORDER BY sort_index,id",
              [book.id],
            )
            .map((row) => row['id'] as int)
            .toList();
      } finally {
        sql.dispose();
      }
      expect(expectedIds.length, greaterThan(300));
      final pagination = await verifySearchPagination(
        tester,
        library,
        rows,
        expectedIds,
        prefixLength: 300,
        sampleFrames: true,
      );
      final searchEntries = state.visibleWords as IndexedWordEntries;
      expect(searchEntries.retainedWordCount, lessThanOrEqualTo(240));
      nav.pop();
      await tester.pumpAndSettle();
      await state.closePracticePersistence();
      File('${sandbox.root.path}/scroll-page-profile.json').writeAsStringSync(
        jsonEncode({
          'dataset': dataset,
          'wordCount': state.words.length,
          'framePolicy': 'fullyLive',
          'gestureDurationMillis': 250,
          'gestureFrequencyHz': 60,
          'initialRetainedWordCount': initialRetained,
          'searchRetainedWordCount': searchEntries.retainedWordCount,
          'matchingIds': expectedIds,
          'pagination': pagination,
          'limitations':
              'Windows Profile synthetic timed gestures; each direction includes row-order verification, four 50ms pump waits per drag and one-second trailing callback drain. Not physical touch, complete 50k traversal, peak memory, TTS or Android evidence. Frame durations do not by themselves prove continuous display cadence.',
        }),
      );
    },
    skip: Platform.environment['RUN_NATIVE_SCROLL_PROFILE'] != '1',
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
