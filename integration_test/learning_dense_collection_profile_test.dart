import 'dart:convert';
import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:vocabulary_sleep_app/main_native.dart' as application;
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/app_shell.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_collections_gate.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/review_session_page.dart';
import 'support/practice_process_sandbox.dart';
import 'support/learning_profile_dataset.dart';
import 'support/learning_page_profile_support.dart';
import 'support/learning_frame_capture.dart';
import 'support/learning_profile_window.dart';
import 'support/settings_binding_probe.dart';
import 'support/dense_settings_fixture.dart';

// Fixture only: clone all persisted fields before application startup. This
// does not measure 50k toggleFavorite operations or change the source wordbook.
int seedDenseFavorites(String path) {
  final db = sqlite3.open(path);
  try {
    final books = db.select(
      "SELECT id FROM wordbooks WHERE path='builtin:favorites'",
    );
    expect(books, hasLength(1));
    final favoriteId = books.single['id'] as int;
    final source =
        db
                .select('SELECT DISTINCT wordbook_id FROM words')
                .single['wordbook_id']
            as int;
    expect(db.select('SELECT count(*) AS n FROM words').single['n'], 50000);
    final offset =
        db.select('SELECT max(id) AS n FROM words').single['n'] as int;
    final columns = db
        .select('PRAGMA table_info(words)')
        .map((r) => r['name'] as String)
        .where((name) => name != 'id' && name != 'wordbook_id')
        .toList();
    final names = columns.map((name) => '"$name"').join(',');
    db.execute('BEGIN');
    db.execute(
      'INSERT INTO words(id,wordbook_id,$names) '
      'SELECT id+?,?,$names FROM words WHERE wordbook_id=?',
      [offset, favoriteId, source],
    );
    db.execute(
      'INSERT INTO word_fields(word_id,field_key,field_label,field_value_json,style_json,sort_order) '
      'SELECT word_id+?,field_key,field_label,field_value_json,style_json,sort_order '
      'FROM word_fields WHERE word_id IN (SELECT id FROM words WHERE wordbook_id=?)',
      [offset, source],
    );
    db.execute('UPDATE wordbooks SET word_count=50000 WHERE id=?', [
      favoriteId,
    ]);
    db.execute('COMMIT');
    return source;
  } finally {
    db.dispose();
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  testWidgets(
    'real50k dense favorite routes and complete Review',
    (tester) async {
      final sandbox = PracticeProcessSandbox.open();
      PathProviderPlatform.instance = sandbox;
      FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
      HttpOverrides.global = ProfileOfflineHttp();
      expect(profileReal50k, isTrue);
      final dataset = await seedProfileDataset(sandbox);
      final bookId = seedDenseFavorites(sandbox.databasePath);
      final settingsFixture = configureDenseSettings(sandbox.databasePath);
      final report = <String, Object?>{
        'dataset': dataset,
        'wordbookId': bookId,
        'settingsFixture': settingsFixture,
      };
      final capture = LearningFrameCapture()..start();
      AppState? state;
      final errors = FlutterError.onError;
      try {
        final startupWatch = Stopwatch()..start();
        final startupStartedAt = developer.Timeline.now;
        var lastAbsoluteTick = startupStartedAt;
        final startupGaps = <Map<String, int>>[];
        var lastTick = 0, maxTickGap = 0, tickCount = 0;
        final startupTimer = Timer.periodic(const Duration(milliseconds: 10), (
          _,
        ) {
          final elapsed = startupWatch.elapsedMicroseconds;
          final absoluteTick = developer.Timeline.now;
          if (absoluteTick - lastAbsoluteTick > 20000) {
            startupGaps.add({
              'startMicros': lastAbsoluteTick,
              'endMicros': absoluteTick,
            });
          }
          lastAbsoluteTick = absoluteTick;
          final gap = elapsed - lastTick;
          if (gap > maxTickGap) maxTickGap = gap;
          lastTick = elapsed;
          tickCount++;
        });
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
        } finally {
          startupTimer.cancel();
          startupWatch.stop();
          final startupEndedAt = developer.Timeline.now;
          if (startupEndedAt - lastAbsoluteTick > 20000) {
            startupGaps.add({
              'startMicros': lastAbsoluteTick,
              'endMicros': startupEndedAt,
            });
          }
          final tail = startupWatch.elapsedMicroseconds - lastTick;
          if (tail > maxTickGap) maxTickGap = tail;
          report['startupReadyMicros'] = startupWatch.elapsedMicroseconds;
          report['startupTimerTicks'] = tickCount;
          report['startupMaxTimerGapMicros'] = maxTickGap;
          report['startupStartedAtMicros'] = startupStartedAt;
          report['startupEndedAtMicros'] = startupEndedAt;
          report['startupGapsOver20ms'] = startupGaps;
        }
        FlutterError.onError = errors;
        final app = state!;
        expect(app.favorites.length, 50000);
        report['favoriteKeys'] = app.favorites.length;
        app.updatePracticeRoundSettings(collapsed: false);
        await app.selectWordbook(
          app.wordbooks.singleWhere((b) => b.id == bookId),
        );
        await app.loadSelectedWordbook();
        await focusProfileWindow(tester);
        await profileUntil(tester, () {
          final start = find.byKey(const ValueKey('practice-today-start'));
          return start.evaluate().length == 1 &&
              tester.widget<FilledButton>(start).onPressed != null;
        });
        for (final section in [
          PracticeHubSection.progress,
          PracticeHubSection.freePractice,
        ]) {
          final entry = find.byKey(
            ValueKey(
              section == PracticeHubSection.progress
                  ? 'practice-progress-entry'
                  : 'practice-free-entry',
            ),
          );
          await tester.ensureVisible(entry);
          await capture.stage('open_${section.name}', () async {
            final watch = Stopwatch()..start();
            await tester.tap(entry);
            await profileUntil(
              tester,
              () =>
                  find
                      .byKey(const ValueKey('practice-collections-ready'))
                      .evaluate()
                      .length ==
                  1,
            );
            report['${section.name}ReadyMicros'] = watch.elapsedMicroseconds;
            final prepared = tester
                .widget<PracticeCollectionsScope>(
                  find.byType(PracticeCollectionsScope),
                )
                .entries;
            expect(prepared.favoriteWords.length, 50000);
            expect(prepared.taskWords, isEmpty);
            expect(prepared.isCurrent(), isTrue);
            await tester.pump(const Duration(milliseconds: 400));
          });
          if (section == PracticeHubSection.progress) {
            Navigator.of(
              tester.element(
                find.byWidgetPredicate(
                  (w) => w is PracticePage && w.section == section,
                ),
              ),
            ).pop();
            await tester.pump(const Duration(milliseconds: 400));
          }
        }
        final title = AppI18n(
          app.uiLanguage,
        ).t('inline.ui.pages.practice_page.favorite_word_review_23c057');
        final target = find.text(title);
        await tester.scrollUntilVisible(
          target,
          500,
          scrollable: find.byType(Scrollable).last,
          maxScrolls: 50,
        );
        await capture.stage('open_favorite_review', () async {
          final watch = Stopwatch()..start();
          await tester.tap(target);
          await profileUntil(
            tester,
            () => find.byType(ReviewSessionPage).evaluate().length == 1,
          );
          await profileUntil(
            tester,
            () =>
                find
                    .byKey(const ValueKey('review-preparation-ready'))
                    .evaluate()
                    .length ==
                1,
          );
          report['reviewReadyMicros'] = watch.elapsedMicroseconds;
          await tester.pump(const Duration(milliseconds: 400));
        });
        final review = tester.widget<ReviewSessionPage>(
          find.byType(ReviewSessionPage),
        );
        expect(review.words.length, 50000);
        // Digest outside measured stage: every full entry, not only the preview.
        report['reviewIds'] = review.words.map((w) => w.id).toList();
        final digest =
            (await sha256
                    .bind(
                      Stream<List<int>>.fromIterable(
                        review.words.map(
                          (w) => utf8.encode('${jsonEncode(w.toJsonMap())}\n'),
                        ),
                      ),
                    )
                    .first)
                .toString();
        expect(
          digest,
          '5e2103c88123702583fcb6eb78012ac493506d0fa341b716b90b8810df7dbffa',
        );
        report['reviewFullMapSha256'] = digest;
        report['reviewRawNonempty'] = review.words
            .where((w) => w.rawContent.isNotEmpty)
            .length;
        for (final chipIndex in [1, 2, 3, 0]) {
          await capture.stage('review_order_$chipIndex', () async {
            final chips = find.byType(ChoiceChip);
            expect(chips, findsNWidgets(4));
            final watch = Stopwatch()..start();
            await tester.tap(chips.at(chipIndex));
            // Apply the new order before checking readiness, so the previous
            // visible result cannot satisfy the asynchronous completion gate.
            await tester.pump(Duration.zero);
            await profileUntil(
              tester,
              () =>
                  find
                      .byKey(const ValueKey('review-preparation-ready'))
                      .evaluate()
                      .length ==
                  1,
            );
            report['order${chipIndex}ReadyMicros'] = watch.elapsedMicroseconds;
            await tester.pump(const Duration(milliseconds: 400));
            expect(
              tester.widget<ChoiceChip>(chips.at(chipIndex)).selected,
              isTrue,
            );
          });
        }
        if (Platform.environment['RUN_SETTINGS_BINDING_PROBE'] == '1') {
          final sql = sqlite3.open(
            sandbox.databasePath,
            mode: OpenMode.readOnly,
          );
          try {
            report['settingsBindingProbe'] = probeSettingsBinding(
              sandbox.root.path,
              sql
                      .select(
                        "SELECT value FROM settings WHERE key='favorites'",
                      )
                      .single['value']
                  as String,
            );
          } finally {
            sql.dispose();
          }
        }
        final writes = denseSettingsWriteCounts(sandbox.databasePath);
        report['settingsWrites'] = writes;
        expect(writes['favorites'] ?? 0, settingsFixture == 'repair' ? 1 : 0);
        report['failure'] = null;
      } catch (error) {
        report['failure'] = '$error';
        report['lifecycle'] = binding.lifecycleState?.name;
        report['visibleText'] = tester
            .widgetList<Text>(find.byType(Text))
            .map((w) => w.data)
            .whereType<String>()
            .take(40)
            .toList();
        rethrow;
      } finally {
        FlutterError.onError = errors;
        await tester.pump(const Duration(seconds: 1));
        capture.stop();
        await state?.closePracticePersistence();
        report.addAll(capture.toJson());
        report['limits'] =
            'Real 50k words, synthetic dense favorites, no memory history. Single Windows run; excludes fixture setup and full content digest from stage timing. Not p95, device or peak memory proof.';
        File(
          '${sandbox.root.path}/dense-collection-profile.json',
        ).writeAsStringSync(jsonEncode(report));
      }
    },
    skip: Platform.environment['RUN_DENSE_COLLECTION_PROFILE'] != '1',
    timeout: const Timeout(Duration(minutes: 15)),
  );
}
