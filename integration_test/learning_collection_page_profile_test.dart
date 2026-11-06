import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_collections_gate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:vocabulary_sleep_app/main_native.dart' as application;
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/app_shell.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_page.dart';
import 'support/practice_process_sandbox.dart';
import 'support/learning_profile_dataset.dart';
import 'support/learning_page_profile_support.dart';
import 'support/learning_frame_capture.dart';

bool _ready(WidgetTester tester) {
  final start = find.byKey(const ValueKey('practice-today-start'));
  return start.evaluate().length == 1 &&
      tester.widget<FilledButton>(start).onPressed != null;
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  testWidgets(
    'real50k sparse collection page reload frames',
    (tester) async {
      final sandbox = PracticeProcessSandbox.open();
      PathProviderPlatform.instance = sandbox;
      FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
      HttpOverrides.global = ProfileOfflineHttp();
      expect(profileReal50k, true);
      final dataset = await seedProfileDataset(sandbox);
      final sql = sqlite3.open(sandbox.databasePath, mode: OpenMode.readOnly);
      late List<WordEntry> picked;
      late int bookId;
      try {
        final rows = sql.select(
          'SELECT id,wordbook_id,word,meaning,entry_uid,'
          'primary_gloss,schema_version,sort_index,extension_json,entry_json,'
          'source_payload_json FROM words ORDER BY sort_index,id',
        );
        expect(rows.length, 50000);
        picked = [
          for (final i in [0, 25000, 49999]) WordEntry.fromMap(rows[i]),
        ];
        bookId = picked.first.wordbookId;
      } finally {
        sql.dispose();
      }
      final capture = LearningFrameCapture()..start();
      final report = <String, Object?>{
        'dataset': dataset,
        'expectedIds': picked.map((w) => w.id).toList(),
        'wordbookId': bookId,
      };
      AppState? state;
      Object? failure;
      final errors = FlutterError.onError;
      try {
        application.main();
        await profileUntil(
          tester,
          () => find.byType(AppShell).evaluate().isNotEmpty,
        );
        state = ProviderScope.containerOf(
          tester.element(find.byType(AppShell)),
        ).read(appStateProvider);
        await profileUntil(tester, () => state!.initialized);
        FlutterError.onError = errors;
        final app = state!;
        final favorites = app.wordbooks.firstWhere(
          (b) => b.path == 'builtin:favorites',
        );
        await app.selectWordbook(favorites);
        await app.loadSelectedWordbook();
        // Seed through the real operation while the selected scope is small.
        for (final word in picked) {
          await app.toggleFavorite(word);
        }
        expect(
          app.favorites,
          picked.map((w) => w.collectionReferenceKey).toSet(),
        );
        final book = app.wordbooks.firstWhere((b) => b.id == bookId);
        final coldSubpage =
            Platform.environment['RUN_COLLECTION_COLD_SUBPAGE'] == '1';
        for (var round = 0; round < 6; round++) {
          await capture.stage('reload_$round', () async {
            await app.selectWordbook(book);
            await app.loadSelectedWordbook();
            await profileUntil(tester, () => _ready(tester));
            if (!coldSubpage) {
              expect(
                app.practiceFavoriteEntries.map((w) => w.id),
                picked.map((w) => w.id),
              );
              expect(app.practiceTaskEntries, isEmpty);
            }
            await tester.pump(const Duration(milliseconds: 400));
          });
          if (coldSubpage) {
            final entry = find.byKey(const ValueKey('practice-free-entry'));
            await tester.ensureVisible(entry);
            final page = find.byWidgetPredicate(
              (w) =>
                  w is PracticePage &&
                  w.section == PracticeHubSection.freePractice,
            );
            await capture.stage('cold_subpage_$round', () async {
              await tester.tap(entry);
              await profileUntil(tester, () => page.evaluate().length == 1);
              await profileUntil(
                tester,
                () =>
                    find
                        .byKey(const ValueKey('practice-collections-ready'))
                        .evaluate()
                        .length ==
                    1,
              );
              await tester.pump(const Duration(milliseconds: 400));
              final prepared = tester
                  .widget<PracticeCollectionsScope>(
                    find.byType(PracticeCollectionsScope),
                  )
                  .entries;
              expect(
                prepared.favoriteWords.map((w) => w.id),
                picked.map((w) => w.id),
              );
              expect(prepared.taskWords, isEmpty);
              expect(prepared.isCurrent(), isTrue);
              report['matchedIds'] = prepared.favoriteWords
                  .map((w) => w.id)
                  .toList();
            });
            Navigator.of(tester.element(page)).pop();
            await tester.pump(const Duration(milliseconds: 400));
            await profileUntil(tester, () => page.evaluate().isEmpty);
          }
        }
        if (coldSubpage) report['coldSubpageOpens'] = 6;
        if (Platform.environment['RUN_COLLECTION_MUTATION_PROFILE'] == '1') {
          final scope = app.words;
          for (final task in [false, true]) {
            for (var repeat = 0; repeat < 2; repeat++) {
              await capture.stage(
                'toggle_${task ? 'task' : 'favorite'}_$repeat',
                () async {
                  if (task) {
                    await app.toggleTaskWord(picked.first);
                  } else {
                    await app.toggleFavorite(picked.first);
                  }
                  expect(identical(app.words, scope), true);
                  expect(
                    task
                        ? app.isTaskEntry(picked.first)
                        : app.isFavoriteEntry(picked.first),
                    task ? repeat == 0 : repeat == 1,
                  );
                  await tester.pump(const Duration(milliseconds: 400));
                },
              );
            }
          }
          report['mutationStagesCompleted'] = 4;
          report['sourceScopeRetained'] = true;
          expect(app.practiceTaskEntries, isEmpty);
        }
        report['favoritesCount'] = app.favorites.length;
        if (!coldSubpage) {
          report['matchedIds'] = app.practiceFavoriteEntries
              .map((w) => w.id)
              .toList();
        }
      } catch (error) {
        failure = '$error';
        rethrow;
      } finally {
        FlutterError.onError = errors;
        await tester.pump(const Duration(seconds: 1));
        capture.stop();
        await state?.closePracticePersistence();
        report.addAll(capture.toJson());
        report['failure'] = failure;
        report['limitations'] =
            'Single Windows Profile run; real words, three synthetic '
            'favorites. Reload includes loading, async today plan and 400ms settle. '
            'First reload is warmup; subsequent five are not operation p95. '
            'Frame grouping uses buildStart, not delivery phase; no device/peak proof.';
        File(
          '${sandbox.root.path}/collection-page-profile.json',
        ).writeAsStringSync(jsonEncode(report));
      }
    },
    skip: Platform.environment['RUN_COLLECTION_PAGE_PROFILE'] != '1',
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
