import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/indexed_word_entries.dart';
import 'package:vocabulary_sleep_app/src/models/learning_goal.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_practice_content_snapshot_v2.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_notebook_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/review_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_launch_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'test_support/pinned_practice_ui_harness.dart';
import 'support/lexicon_package_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PinnedPracticeUiHarness h;
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    h = PinnedPracticeUiHarness();
    await h.setUp();
    await h.state.init();
    await h.state.selectWordbook(
      h.database.getWordbooks().firstWhere(
        (book) => book.id == h.words.first.wordbookId,
      ),
    );
  });
  tearDown(() => h.tearDown());
  int count(String table) =>
      h.sql.select('SELECT count(*) AS n FROM $table').single['n'] as int;
  int cursor() =>
      ((jsonDecode(h.database.getSetting('practiceDashboard') ?? '{}')
                  as Map)['launchCursors']
              as Map?)?['batch']
          as int? ??
      0;
  Future<void> push(WidgetTester tester, Widget page) async {
    await h.mount(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => FilledButton(
            child: const Text('Open launch'),
            onPressed: () => Navigator.of(
              context,
            ).push(MaterialPageRoute<void>(builder: (_) => page)),
          ),
        ),
      ),
    );
    if (h.repository.captureGate == null) {
      await h.tap(tester, find.text('Open launch'), settle: false);
      return;
    }
    // A deliberately held capture now owns the persistence barrier. Open the
    // route without the general harness waiting for that same gate to finish.
    await tester.runAsync(() async {
      await tester.tap(find.text('Open launch'));
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      do {
        await tester.pump(const Duration(milliseconds: 100));
        await Future<void>.delayed(const Duration(milliseconds: 10));
        if (DateTime.now().isAfter(deadline)) {
          throw StateError('Capture did not start');
        }
      } while (h.repository.captureRequests.isEmpty);
      await tester.pump(const Duration(seconds: 1));
    });
  }

  Widget page({
    bool rotate = true,
    bool shuffle = false,
    bool Function()? valid,
  }) => PracticeSessionLaunchPage(
    title: 'Launch',
    words: h.state.words,
    wordbookId: h.words.first.wordbookId,
    shuffle: shuffle,
    sourceIsCurrent: valid,
    rotationKey: rotate ? 'batch' : null,
    rotationSource: rotate ? PracticeRoundSource.wholeWordbook : null,
    rotationBatchSize: rotate ? 2 : null,
  );
  Future<void> tap(WidgetTester tester, Finder finder) async {
    await h.tap(tester, finder, settle: false);
    await h.settlePinned(tester);
  }

  Future<void> remember(WidgetTester tester) =>
      tap(tester, find.widgetWithText(FilledButton, 'Remembered'));

  Future<WordEntry> secondBook() async {
    final fixture = await LexiconPackageFixture.create(
      p.join(h.temp.path, 'second'),
      lemma: 'other',
    );
    const book = '55555555-5555-4555-8555-555555555555';
    fixture.manifest['book']['book_id'] = book;
    fixture.items.single['book_id'] = book;
    final db = sqlite3.open(p.join(fixture.root.path, 'content.sqlite'));
    db.execute('UPDATE books SET book_id=?,detail=?', [
      book,
      jsonEncode(fixture.manifest['book']),
    ]);
    db.execute('UPDATE book_items SET book_id=?', [book]);
    db.dispose();
    await fixture.writeShard('items', fixture.items);
    await fixture.resignDatabase();
    final id = await h.catalog.installNewBook(
      fixture.root.path,
      name: 'Other',
      glossLanguage: 'zh',
    );
    return h.database.getWordsLite(id).single;
  }

  testWidgets(
    'current scope anchor and next batch keep current filtered order',
    (tester) async {
      await push(
        tester,
        PracticeSessionLaunchPage(
          title: 'Current',
          words: h.state.visibleWords,
          wordbookId: h.words.first.wordbookId,
          rotationSource: PracticeRoundSource.currentScope,
          rotationKey: 'batch',
          rotationBatchSize: 2,
          rotationAnchorWord: h.state.words[1],
        ),
      );
      await h.settlePinned(tester);
      expect(find.text('beta'), findsWidgets);
      expect(cursor(), 0);
      await remember(tester);
      await remember(tester);
      await tap(tester, find.byKey(const ValueKey('practice-result-repeat')));
      expect(find.text('alpha'), findsWidgets);
      expect(cursor(), 2);
      await h.disposeUi(tester);
    },
  );

  testWidgets('changed search scope cannot reuse the previous batch cursor', (
    tester,
  ) async {
    await push(
      tester,
      PracticeSessionLaunchPage(
        title: 'Current',
        words: h.state.visibleWords,
        wordbookId: h.words.first.wordbookId,
        rotationSource: PracticeRoundSource.currentScope,
        rotationKey: 'batch',
        rotationBatchSize: 2,
      ),
    );
    await h.settlePinned(tester);
    await remember(tester);
    await remember(tester);
    final before = cursor();
    await tester.runAsync(() => h.state.setSearchQuery('alpha'));
    await tap(tester, find.byKey(const ValueKey('practice-result-repeat')));
    expect(
      find.byKey(const ValueKey('practice-preparation-failed')),
      findsOneWidget,
    );
    expect(cursor(), before);
    expect(count('v2_practice_launches'), 1);
    expect(h.repository.captureRequests, hasLength(1));
    await h.disposeUi(tester);
  });

  for (final source in [
    PracticeRoundSource.wrongNotebook,
    PracticeRoundSource.recentWeak,
  ]) {
    testWidgets(
      '$source retries after its own failed launch publishes practice state',
      (tester) async {
        await tester.runAsync(() async {
          final saved = await h.pin(id: 'weak-seed');
          final controller = await h.state.openPinnedPracticeSession(
            saved.sessionId,
          );
          try {
            await controller.prepare();
            while (controller.question != null) {
              await controller.submit(
                PracticeSessionSubmission(
                  question: controller.question!,
                  entry: controller.currentWord!,
                  remembered: false,
                  createdAt: DateTime.now(),
                  contentSnapshotId: saved.contentSnapshot.id,
                  recoveryView: saved.view,
                ),
              );
            }
          } finally {
            await controller.close();
          }
          h.repository.captureRequests.clear();
        });
        h.sql.execute(
          "CREATE TRIGGER fail_launch BEFORE INSERT ON v2_practice_launches BEGIN SELECT RAISE(ABORT,'tracked launch fault'); END;",
        );
        await push(
          tester,
          PracticeSessionLaunchPage(
            title: 'Tracked',
            words: h.state.practiceBatchSourceWords(source),
            wordbookId: h.words.first.wordbookId,
            rotationKey: 'batch',
            rotationSource: source,
            rotationBatchSize: 2,
          ),
        );
        await h.settlePinned(tester);
        expect(
          find.byKey(const ValueKey('practice-preparation-failed')),
          findsOneWidget,
        );
        expect(cursor(), 0);
        h.sql.execute('DROP TRIGGER fail_launch');
        await tap(
          tester,
          find.byKey(const ValueKey('practice-preparation-retry')),
        );
        expect(find.byType(PracticeSessionPage), findsOneWidget);
        expect(count('v2_practice_launches'), 1);
        expect(h.repository.captureRequests, hasLength(1));
        expect(cursor(), 2);
        await h.disposeUi(tester);
      },
    );
  }

  final todayPlanStart = find.byKey(const ValueKey('practice-today-start'));
  Future<void> waitForTodayPlan(WidgetTester tester) async {
    await tester.runAsync(() async {
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (tester.widget<FilledButton>(todayPlanStart).onPressed == null) {
        if (DateTime.now().isAfter(deadline)) {
          throw StateError('Today plan did not load');
        }
        await Future<void>.delayed(const Duration(milliseconds: 15));
        await tester.pump(const Duration(milliseconds: 100));
      }
    });
  }

  testWidgets('today plan hub opens the canonical launch path', (tester) async {
    await h.mount(tester, const PracticePage());
    await waitForTodayPlan(tester);
    await tap(tester, todayPlanStart);
    expect(find.byType(PracticeSessionPage), findsOneWidget);
    expect(count('v2_practice_launches'), 1);
    expect(
      h.sql
          .select('SELECT format_version FROM practice_session_recovery')
          .single['format_version'],
      3,
    );
    await h.disposeUi(tester);
  });

  testWidgets(
    'today plan requires a new preview after goal changes during capture',
    (tester) async {
      await h.mount(tester, const PracticePage());
      await waitForTodayPlan(tester);
      final gate = Completer<void>();
      h.repository.captureGate = gate;
      try {
        await tester.runAsync(() async {
          await tester.tap(todayPlanStart);
          final deadline = DateTime.now().add(const Duration(seconds: 10));
          while (h.repository.captureRequests.isEmpty) {
            await tester.pump(const Duration(milliseconds: 100));
            await Future<void>.delayed(const Duration(milliseconds: 10));
            if (DateTime.now().isAfter(deadline)) {
              throw StateError('Today plan capture did not start');
            }
          }
          final now = DateTime.now();
          h.state.saveLearningGoal(
            LearningGoal(
              targetWordCount: 3,
              deadline: now.add(const Duration(days: 7)),
              createdAt: now,
              dailyNewQuota: 1,
            ),
          );
        });
      } finally {
        gate.complete();
        h.repository.captureGate = null;
      }
      await h.settlePinned(tester);
      expect(h.repository.captureRequests.single.$2, hasLength(3));
      expect(
        find.byKey(const ValueKey('practice-preparation-failed')),
        findsOneWidget,
      );
      expect(count('v2_practice_launches'), 0);
      expect(count('practice_sessions'), 0);

      await tap(
        tester,
        find.byKey(const ValueKey('practice-preparation-back')),
      );
      await waitForTodayPlan(tester);
      await tap(tester, todayPlanStart);
      expect(find.byType(PracticeSessionPage), findsOneWidget);
      expect(h.repository.captureRequests.last.$2, [h.words.first.id]);
      expect(count('v2_practice_launches'), 1);
      await h.disposeUi(tester);
    },
  );

  testWidgets('review start preserves a cross-book explicit queue', (
    tester,
  ) async {
    final other = (await tester.runAsync(secondBook))!;
    await push(
      tester,
      ReviewSessionPage(title: 'Review', words: [h.words.first, other]),
    );
    await tester.runAsync(() async {
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (find
          .widgetWithText(FilledButton, 'Start review')
          .evaluate()
          .isEmpty) {
        if (DateTime.now().isAfter(deadline)) {
          throw StateError('Review did not prepare');
        }
        await Future<void>.delayed(const Duration(milliseconds: 15));
        await tester.pump(const Duration(milliseconds: 100));
      }
    });
    await tap(tester, find.widgetWithText(FilledButton, 'Start review'));
    expect(count('v2_practice_launches'), 1);
    expect(h.repository.captureRequests.single.$2, [
      h.words.first.id,
      other.id,
    ]);
    await remember(tester);
    expect(find.text('other'), findsWidgets);
    await h.disposeUi(tester);
  });

  testWidgets('notebook starts cross-book canonical study identities', (
    tester,
  ) async {
    final ids = (await tester.runAsync(() async {
      final other = await secondBook();
      final ids = [h.words.first.id!, other.id!];
      final pin = await h.state.capturePinnedPracticeContent(
        wordbookId: h.words.first.wordbookId,
        orderedIds: ids,
        scope: PracticeContentScopeV2.explicitQueue,
      );
      final controller = await h.state.startPinnedPracticeSession(
        context: PracticeRecoveryContext.pinned(
          sessionId: 'weak',
          title: 'Weak',
          contentSnapshot: pin,
        ),
        view: const PracticeSessionPreferences(
          showAnswerFeedbackDialog: false,
        ).toJsonMap(),
      );
      try {
        await controller.prepare();
        while (controller.question != null) {
          await controller.submit(
            PracticeSessionSubmission(
              question: controller.question!,
              entry: controller.currentWord!,
              remembered: false,
              createdAt: DateTime.now(),
              contentSnapshotId: pin.id,
              recoveryView: controller.checkpoint.view,
            ),
          );
        }
      } finally {
        await controller.close();
      }
      h.repository.captureRequests.clear();
      return ids;
    }))!;
    await h.mount(tester, const PracticeNotebookPage());
    await h.drive(
      tester,
      () => tester.scrollUntilVisible(
        find.byKey(const ValueKey('practice-notebook-start')),
        250,
        scrollable: find.byType(Scrollable).first,
      ),
    );
    await tap(tester, find.byKey(const ValueKey('practice-notebook-start')));
    expect(find.byType(PracticeSessionPage), findsOneWidget);
    expect(h.repository.captureRequests.single.$2.toSet(), ids.toSet());
    expect(count('v2_practice_launches'), 1);
    await h.disposeUi(tester);
  });

  testWidgets(
    'ordinary rotation launches fixed content and next batch advances once',
    (tester) async {
      await push(tester, page());
      await h.settlePinned(tester);
      expect(find.text('alpha'), findsWidgets);
      expect(cursor(), 2);
      expect(count('v2_practice_launches'), 1);
      await remember(tester);
      await remember(tester);
      expect(
        find.byKey(const ValueKey('practice-session-result')),
        findsOneWidget,
      );
      await tap(tester, find.byKey(const ValueKey('practice-result-repeat')));
      expect(find.text('gamma'), findsWidgets);
      expect(cursor(), 1);
      expect(count('v2_practice_launches'), 2);
      expect(count('practice_answer_receipts'), 2);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'Indexed explicit queue reads IDs without snapshot or row loading',
    (tester) async {
      final ids = [h.words[2].id!, h.words[0].id!, h.words[2].id!];
      final indexed = IndexedWordEntries(
        orderedIds: ids,
        initialEntries: const [],
        loadIds: (_) => throw StateError('No source row load'),
        snapshotLoader: () => throw StateError('No full snapshot'),
      );
      await push(
        tester,
        PracticeSessionLaunchPage(
          title: 'Indexed',
          words: indexed,
          wordbookId: h.words.first.wordbookId,
        ),
      );
      await h.settlePinned(tester);
      expect(h.repository.captureRequests.single.$2, ids);
      expect(find.text('gamma'), findsWidgets);
      final rows = h.sql.select(
        'SELECT word_id FROM v2_practice_content_items ORDER BY question_index',
      );
      expect(rows.map((r) => r['word_id']), ids);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'lost capture acknowledgement retries identical shuffle and historical content',
    (tester) async {
      h.repository.loseCaptureReply = true;
      await push(tester, page(rotate: false, shuffle: true));
      await h.settlePinned(tester);
      expect(
        find.byKey(const ValueKey('practice-preparation-failed')),
        findsOneWidget,
      );
      final before = h.repository.captureRequests.single;
      await tester.runAsync(
        () async => h.edit(0, 'later alpha', 'later meaning', 1),
      );
      await tap(
        tester,
        find.byKey(const ValueKey('practice-preparation-retry')),
      );
      expect(h.repository.captureRequests.last.$1, before.$1);
      expect(h.repository.captureRequests.last.$2, before.$2);
      expect(count('v2_practice_content_snapshots'), 1);
      expect(count('v2_practice_launches'), 1);
      final read = await tester.runAsync(
        () => h.repository.readPracticeContent(before.$1!, offset: 0, limit: 3),
      );
      expect(read!.map((w) => w.word), contains('alpha'));
      expect(read.map((w) => w.word), isNot(contains('later alpha')));
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'registration failure retains captured request without skipping cursor',
    (tester) async {
      await tester.runAsync(() => h.state.listPracticeRecovery());
      h.sql.execute(
        "CREATE TRIGGER fail_launch BEFORE INSERT ON v2_practice_launches BEGIN SELECT RAISE(ABORT,'launch page fault'); END;",
      );
      await push(tester, page());
      await h.settlePinned(tester);
      expect(cursor(), 0);
      expect(count('practice_sessions'), 0);
      expect(count('v2_practice_content_snapshots'), 1);
      h.sql.execute('DROP TRIGGER fail_launch');
      await tap(
        tester,
        find.byKey(const ValueKey('practice-preparation-retry')),
      );
      expect(h.repository.captureRequests, hasLength(1));
      expect(cursor(), 2);
      expect(count('v2_practice_launches'), 1);
      await h.disposeUi(tester);
    },
  );

  testWidgets('leaving during capture never registers or advances the batch', (
    tester,
  ) async {
    h.repository.captureGate = Completer<void>();
    await push(tester, page());
    expect(h.repository.captureRequests, hasLength(1));
    // The general harness drains persistence after a tap. This scenario must
    // leave the route while capture still owns that barrier.
    await tester.tap(find.byKey(const ValueKey('practice-preparation-back')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(PracticeSessionLaunchPage), findsNothing);
    h.repository.captureGate!.complete();
    await h.settlePinned(tester);
    await tester.runAsync(() => h.state.listPracticeRecovery());
    expect(count('practice_sessions'), 0);
    expect(cursor(), 0);
    await h.disposeUi(tester);
  });

  testWidgets('invalidated source rejects registration after capture', (
    tester,
  ) async {
    var current = true;
    h.repository.captureGate = Completer<void>();
    await push(tester, page(valid: () => current));
    current = false;
    h.repository.captureGate!.complete();
    await h.settlePinned(tester);
    expect(
      find.byKey(const ValueKey('practice-preparation-failed')),
      findsOneWidget,
    );
    expect(count('practice_sessions'), 0);
    expect(cursor(), 0);
    await h.disposeUi(tester);
  });

  for (final source in [
    PracticeRoundSource.taskWords,
    PracticeRoundSource.favorites,
  ]) {
    testWidgets(
      'real $source hub launches with source validity inside writer barrier',
      (tester) async {
        await tester.runAsync(() async {
          for (final word in h.state.words.toList()) {
            if (source == PracticeRoundSource.taskWords) {
              await h.state.toggleTaskWord(word);
            } else {
              await h.state.toggleFavorite(word);
            }
          }
        });
        h.state.updatePracticeRoundSettings(
          source: source,
          roundSize: 2,
          collapsed: false,
        );
        await h.mount(
          tester,
          const PracticePage(section: PracticeHubSection.freePractice),
        );
        await h.drive(
          tester,
          () => tester.scrollUntilVisible(find.text('Start this round'), 250),
        );
        await h.tap(tester, find.text('Start this round'), settle: false);
        await h.settlePinned(tester);
        expect(find.byType(PracticeSessionPage), findsOneWidget);
        expect(count('v2_practice_launches'), 1);
        await remember(tester);
        await remember(tester);
        await tap(tester, find.byKey(const ValueKey('practice-result-repeat')));
        expect(count('v2_practice_launches'), 2);
        await h.disposeUi(tester);
      },
    );
  }
}
