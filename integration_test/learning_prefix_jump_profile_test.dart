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
import 'package:vocabulary_sleep_app/src/models/indexed_word_entries.dart';
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_search_query.dart';
import 'package:vocabulary_sleep_app/src/ui/app_shell.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/library_page.dart';
import 'package:vocabulary_sleep_app/src/ui/widgets/word_row.dart';
import 'support/practice_process_sandbox.dart';
import 'support/learning_profile_dataset.dart';
import 'support/learning_page_profile_support.dart';
import 'support/learning_profile_window.dart';
import 'support/learning_frame_capture.dart';
import 'support/learning_search_page_profile_support.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  testWidgets(
    'real50k actual prefix dialog reaches bounded distant rows',
    (tester) async {
      tester.testTextInput.register();
      addTearDown(tester.testTextInput.unregister);
      final sandbox = PracticeProcessSandbox.open();
      PathProviderPlatform.instance = sandbox;
      FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
      HttpOverrides.global = ProfileOfflineHttp();
      final dataset = await seedProfileDataset(sandbox);
      final errors = FlutterError.onError;
      application.main();
      await profileUntil(
        tester,
        () => find.byType(AppShell).evaluate().isNotEmpty,
      );
      final state = ProviderScope.containerOf(
        tester.element(find.byType(AppShell)),
      ).read(appStateProvider);
      await profileUntil(tester, () => state.initialized);
      FlutterError.onError = errors;
      final book = state.wordbooks.firstWhere(
        (b) => b.path == profileSourcePath,
      );
      final scope = Platform.environment['PREFIX_PROFILE_SCOPE'] ?? 'loaded';
      if (![
        'loaded',
        'deferred',
        'word',
        'meaning',
        'fuzzy',
        'all',
      ].contains(scope)) {
        throw StateError('Unknown prefix profile scope');
      }
      await state.selectWordbook(book);
      if (scope != 'deferred') await state.loadSelectedWordbook();
      final query = scope == 'meaning'
          ? '的'
          : ['word', 'fuzzy', 'all'].contains(scope)
          ? 'a'
          : '';
      final mode = SearchMode.values.firstWhere(
        (mode) => mode.name == scope,
        orElse: () => SearchMode.word,
      );
      if (query.isNotEmpty) {
        await state.setSearchCriteria(query: query, mode: mode);
      }
      final indexed = state.visibleWords is IndexedWordEntries
          ? state.visibleWords as IndexedWordEntries
          : null;
      final scopeCount = state.visibleWordCount;
      expect(scopeCount, greaterThan(100));
      expect(state.selectedWordbookLoaded, scope != 'deferred');
      final plan = buildWordbookSearchSqlPlan(
        wordbookId: book.id,
        query: query,
        mode: mode.name,
      );
      final sql = sqlite3.open(sandbox.databasePath, mode: OpenMode.readOnly);
      final targets = <Map<String, Object?>>[];
      try {
        for (final offset in [0, 49000]) {
          final referenceOffset = offset.clamp(0, scopeCount - 1);
          final prefix =
              sql.select(
                    'SELECT search_word_compact FROM words '
                    'WHERE ${plan.whereClause} ORDER BY sort_index,id LIMIT 1 OFFSET ?',
                    [...plan.parameters, referenceOffset],
                  ).single['search_word_compact']
                  as String;
          final id =
              sql.select(
                    'SELECT id FROM words WHERE ${plan.whereClause} '
                    'AND search_word_compact LIKE ? ORDER BY sort_index,id LIMIT 1',
                    [...plan.parameters, '$prefix%'],
                  ).single['id']
                  as int;
          targets.add({
            'offset': offset,
            'referenceOffset': referenceOffset,
            'prefix': prefix,
            'id': id,
          });
        }
      } finally {
        sql.dispose();
      }
      Navigator.of(tester.element(find.byType(AppShell))).push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: LibraryPage()),
        ),
      );
      await tester.pumpAndSettle();
      await focusProfileWindow(tester);
      final library = find.byType(LibraryPage).last;
      final capture = LearningFrameCapture()..start();
      final samples = <Map<String, Object?>>[];
      Object? failure;
      try {
        for (var round = 0; round < 20; round++) {
          for (final target in targets) {
            await scrollSearchToTop(tester, library);
            final button = find.descendant(
              of: library,
              matching: find.text('Prefix jump'),
            );
            await tester.ensureVisible(button);
            await tester.tap(button);
            await tester.pumpAndSettle();
            await tester.enterText(
              find.byType(TextField).last,
              target['prefix'] as String,
            );
            final name = 'jump_${round}_${target['offset']}';
            var ready = 0;
            await capture.stage(name, () async {
              final watch = Stopwatch()..start();
              await tester.tap(find.text('OK').last);
              final targetRow = find
                  .descendant(
                    of: library,
                    matching: find.byWidgetPredicate(
                      (widget) =>
                          widget is WordRow && widget.word.id == target['id'],
                    ),
                  )
                  .hitTestable();
              await profileUntil(
                tester,
                () =>
                    state.currentWord?.id == target['id'] &&
                    targetRow.evaluate().isNotEmpty,
              );
              ready = watch.elapsedMicroseconds;
              await tester.pump(const Duration(milliseconds: 400));
            });
            expect(state.selectedWordbookLoaded, scope != 'deferred');
            if (indexed != null) {
              expect(indexed.retainedWordCount, lessThanOrEqualTo(240));
            } else {
              expect(scope, 'deferred');
              expect(state.words, isEmpty);
            }
            samples.add({
              ...target,
              'round': round,
              'stage': name,
              'readyMicros': ready,
              'observedId': state.currentWord?.id,
              'retainedWords': indexed?.retainedWordCount,
              'mainWordCount': state.words.length,
              'bookLoaded': state.selectedWordbookLoaded,
            });
          }
        }
      } catch (error) {
        failure = '$error';
        rethrow;
      } finally {
        await tester.pump(const Duration(seconds: 1));
        capture.stop();
        File('${sandbox.root.path}/prefix-jump-profile.json').writeAsStringSync(
          jsonEncode({
            'dataset': dataset,
            'wordbookId': book.id,
            'scope': scope,
            'query': query,
            'mode': mode.name,
            'scopeCount': scopeCount,
            'failure': failure,
            'samples': samples,
            ...capture.toJson(),
            'limits':
                'Windows Profile actual dialog/selected ID/visible row. '
                '20 samples per near/far target; text input is injected, not real IME. '
                'Ready excludes the following 400ms settle; frames include transitions. '
                'Scope is explicit; target reference offset is bounded by scopeCount. '
                'Deferred null retainedWords means no Indexed scope, not zero decoded rows. '
                'No Android/heap/peak-memory or arbitrary OFFSET claim.',
          }),
        );
      }
    },
    skip: Platform.environment['RUN_PREFIX_JUMP_PROFILE'] != '1',
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
