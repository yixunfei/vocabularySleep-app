import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/models/answer_quality.dart';
import 'package:vocabulary_sleep_app/src/models/learning_goal.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_memory_progress.dart';
import 'package:vocabulary_sleep_app/src/models/wordbook.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_learning_goal_card.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_page.dart';

import 'test_support/practice_recovery_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PracticeRecoveryHarness h;
  late Wordbook originalBook;
  late Wordbook otherBook;
  late List<WordEntry> otherWords;
  late LearningGoal original;
  final i18n = AppI18n('en');
  final clear = find.byKey(const ValueKey('practice-clear-goal'));

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    h = PracticeRecoveryHarness();
    await h.setUp();
    await h.database.importWordbook(
      sourcePath: 'custom:goal-other',
      name: 'Other book',
      entries: const [
        WordEntryPayload(
          word: 'alpha',
          primaryGloss: 'another sense',
          fields: [],
        ),
        WordEntryPayload(word: 'gamma', primaryGloss: 'third', fields: []),
      ],
    );
    otherBook = h.database.getWordbooks().firstWhere(
      (b) => b.path == 'custom:goal-other',
    );
    originalBook = h.database.getWordbooks().firstWhere(
      (b) => b.id == h.words.first.wordbookId,
    );
    otherWords = h.database.getWords(otherBook.id);
    for (final entry in [h.words.first, otherWords.first]) {
      h.database.upsertWordMemoryProgress(
        WordMemoryProgress(
          wordId: entry.id!,
          timesPlayed: 8,
          timesCorrect: 8,
          consecutiveCorrect: 8,
          intervalDays: 30,
          memoryState: 'mastered',
          nextReview: DateTime.now().add(const Duration(days: 30)),
        ),
      );
    }
    h.database.upsertWordMemoryProgress(
      WordMemoryProgress(
        wordId: otherWords.last.id!,
        timesPlayed: 1,
        nextReview: DateTime.now().add(const Duration(days: 1)),
        memoryState: 'learning',
      ),
    );
    await h.state.init();
    await h.state.selectWordbook(otherBook);
    await h.state.selectWordbook(originalBook);
    final now = DateTime.now();
    original = LearningGoal(
      targetWordCount: 10,
      deadline: now.add(const Duration(days: 20, hours: 23)),
      createdAt: now.subtract(const Duration(days: 7)),
      dailyNewQuota: 1,
      dailyReviewLimit: 17,
    );
    h.state.saveLearningGoal(original);
  });
  tearDown(() => h.tearDown());

  Future<void> open(WidgetTester tester, {bool progress = true}) async {
    await h.mount(
      tester,
      Scaffold(
        body: PracticePage(
          section: progress
              ? PracticeHubSection.progress
              : PracticeHubSection.home,
        ),
      ),
    );
    await h.drive(tester, () async {
      await tester.scrollUntilVisible(
        progress || h.state.words.isEmpty
            ? find.byType(PracticeLearningGoalCard)
            : find.byKey(const ValueKey('practice-goal-entry')),
        250,
        scrollable: find.byType(Scrollable).first,
      );
    });
  }

  LearningGoal? stored() => SettingsService(h.database).loadLearningGoal();

  String progressLabel(int mastered) => i18n.t(
    'practice.learning.goal_progress_label',
    params: {'mastered': mastered, 'target': 10},
  );

  String evidence() {
    final existing = h.sql
        .select("SELECT name FROM sqlite_master WHERE type = 'table'")
        .map((row) => row['name'])
        .toSet();
    return jsonEncode({
      for (final table in [
        'progress',
        'word_memory_events',
        'practice_sessions',
        'practice_answer_receipts',
        'practice_task_outbox',
        'practice_session_queue',
        'practice_session_recovery',
      ])
        table: !existing.contains(table)
            ? null
            : h.sql
                  .select('SELECT * FROM $table ORDER BY rowid')
                  .map((row) => Map<String, Object?>.from(row))
                  .toList(),
    });
  }

  testWidgets(
    'goal progress follows the whole current book without global mix',
    (tester) async {
      await h.drive(
        tester,
        () => h.state.commitPracticeSessionAnswer(
          submission: PracticeSessionSubmission(
            question: const PracticeQuestionIdentity(
              sessionId: 'other-mastered',
              index: 0,
            ),
            entry: otherWords.first,
            quality: AnswerQuality.easy,
            remembered: true,
            createdAt: DateTime.now(),
          ),
          title: 'Other mastered',
          words: [otherWords.first],
        ),
      );
      expect(h.state.learningProgressReport.masteredTowardGoal, 2);
      await open(tester);
      expect(find.text(progressLabel(1)), findsOneWidget);
      expect(find.text(progressLabel(2)), findsNothing);
      await h.drive(tester, () => h.state.setSearchQuery('beta'));
      expect(h.state.visibleWords, hasLength(1));
      expect(
        h.state.learningGoalProgressReport!.laneDistribution.totalCount,
        2,
      );
      expect(find.text(progressLabel(1)), findsOneWidget);
      await h.drive(tester, () => h.state.setSearchQuery(''));
      await h.drive(tester, () => h.state.selectWordbook(otherBook));
      expect(find.text(progressLabel(1)), findsOneWidget);
      expect(h.state.learningProgressReport.masteredTowardGoal, 1);
      expect(stored()!.toMap(), original.toMap());
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    },
  );

  testWidgets('fixed goal does not show another book as its progress', (
    tester,
  ) async {
    h.state.saveLearningGoal(
      LearningGoal.fromMap({
        ...original.toMap(),
        'scopeWordbookId': originalBook.id,
      }),
    );
    await h.state.selectWordbook(otherBook);
    await open(tester);
    expect(find.text(progressLabel(2)), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(
      find.text(i18n.t('practice.learning.scope_switch_hint')),
      findsOneWidget,
    );
    expect(h.state.learningTodayPlan()!.goalScopeMismatch, isTrue);
    await h.tap(
      tester,
      find.widgetWithText(
        OutlinedButton,
        i18n.t('study.wordbook.action.choose'),
      ),
    );
    await h.drive(
      tester,
      () => tester.scrollUntilVisible(
        find.text(originalBook.name),
        200,
        scrollable: find.byType(Scrollable).last,
      ),
    );
    await h.tap(tester, find.text(originalBook.name));
    expect(h.state.selectedWordbook!.id, originalBook.id);
    expect(find.text(progressLabel(1)), findsOneWidget);
    expect(tester.takeException(), isNull);
    await h.disposeUi(tester);
  });

  testWidgets(
    'goal progress publishes only committed answers and ignores replay',
    (tester) async {
      await open(tester);
      expect(find.text(progressLabel(1)), findsOneWidget);
      final submission = PracticeSessionSubmission(
        question: const PracticeQuestionIdentity(
          sessionId: 'goal-failure',
          index: 0,
        ),
        entry: h.words.first,
        quality: AnswerQuality.again,
        remembered: false,
        createdAt: DateTime.now(),
        addToTask: false,
        addToWrongNotebook: false,
      );
      Future<void> commit() => h.state.commitPracticeSessionAnswer(
        submission: submission,
        title: 'Goal failure',
        words: [h.words.first],
      );
      h.sql.execute(
        'CREATE TRIGGER fail_goal_answer BEFORE INSERT ON word_memory_events '
        "BEGIN SELECT RAISE(ABORT, 'injected goal answer failure'); END",
      );
      await h.drive(
        tester,
        () => expectLater(
          commit(),
          throwsA(
            predicate(
              (e) => e.toString().contains('injected goal answer failure'),
            ),
          ),
        ),
      );
      expect(find.text(progressLabel(1)), findsOneWidget);
      expect(h.state.learningGoalProgressReport!.masteredTowardGoal, 1);
      expect(h.sql.select('SELECT * FROM practice_answer_receipts'), isEmpty);
      expect(h.sql.select('SELECT * FROM word_memory_events'), isEmpty);
      h.sql.execute('DROP TRIGGER fail_goal_answer');
      await h.drive(tester, commit);
      expect(find.text(progressLabel(0)), findsOneWidget);
      final report = h.state.learningGoalProgressReport!;
      expect(report.dueToday, 1);
      expect(report.laneDistribution.totalCount, 2);
      await h.drive(tester, commit);
      expect(find.text(progressLabel(0)), findsOneWidget);
      expect(
        h.sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(1),
      );
      expect(h.sql.select('SELECT * FROM word_memory_events'), hasLength(1));
      expect(stored()!.toMap(), original.toMap());
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'deferred goal scope stays unavailable until the book is loaded',
    (tester) async {
      final deferred = Wordbook(
        id: originalBook.id,
        name: originalBook.name,
        path: originalBook.path,
        wordCount: 2000,
        createdAt: originalBook.createdAt,
      );
      await h.drive(tester, () => h.state.selectWordbook(deferred));
      expect(h.state.selectedWordbookLoaded, isFalse);
      expect(h.state.learningGoalProgressReport, isNull);

      await tester.binding.setSurfaceSize(const Size(800, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final progress = find.text(progressLabel(1));
      await h.mount(
        tester,
        const Scaffold(
          body: PracticePage(section: PracticeHubSection.progress),
        ),
        settle: false,
      );
      // Wordbook loading and collection preparation render separate frames.
      await h.drive(tester, () async {
        final elapsed = Stopwatch()..start();
        while (progress.evaluate().isEmpty) {
          if (elapsed.elapsed >= const Duration(seconds: 15)) {
            throw StateError('Practice did not show the loaded goal progress');
          }
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump(const Duration(milliseconds: 100));
        }
      }, settle: false);
      expect(h.state.selectedWordbookLoaded, isTrue);
      expect(progress, findsOneWidget);
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    },
  );

  for (final progress in [false, true]) {
    testWidgets(
      'clear goal confirms and preserves study data progress=$progress',
      (tester) async {
        for (var i = 0; i < 10; i++) {
          h.database.addWord(
            originalBook.id,
            WordEntryPayload(
              word: 'fresh$i',
              primaryGloss: 'extra word',
              fields: const [],
            ),
          );
        }
        await h.drive(tester, () => h.state.selectWordbook(originalBook));
        await h.drive(tester, () => h.seed(id: 'keep-session', answered: 1));
        final before = evidence();
        expect(h.state.learningTodayPlan()!.fresh.length, 1);
        await open(tester, progress: progress);
        expect(clear, findsOneWidget);
        await h.tap(tester, clear);
        expect(find.byType(Dialog), findsOneWidget);
        await h.tap(tester, find.widgetWithText(TextButton, i18n.t('cancel')));
        expect(stored()!.toMap(), original.toMap());
        expect(evidence(), before);
        await h.tap(tester, clear);
        await h.tap(
          tester,
          find.byKey(const ValueKey('practice-confirm-clear-goal')),
        );
        expect(stored(), isNull);
        expect(h.state.learningGoal, isNull);
        expect(evidence(), before);
        expect(h.state.learningTodayPlan()!.fresh.length, 10);
        await h.disposeUi(tester);
        await h.drive(tester, () async {
          await h.rebuildState();
          await h.state.init();
        });
        expect(h.state.learningGoal, isNull);
        expect(evidence(), before);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('failed goal removal keeps stored and cached goal for retry', (
    tester,
  ) async {
    await open(tester);
    final before = evidence();
    h.sql.execute(
      'CREATE TRIGGER fail_goal_clear BEFORE INSERT ON settings '
      "WHEN NEW.key = 'learning_goal_v1' AND NEW.value = '' "
      "BEGIN SELECT RAISE(ABORT, 'injected goal clear failure'); END",
    );
    await h.tap(tester, clear);
    await h.tap(
      tester,
      find.byKey(const ValueKey('practice-confirm-clear-goal')),
    );
    expect(
      find.text(i18n.t('practice.learning.goal_save_failed')),
      findsOneWidget,
    );
    expect(stored()!.toMap(), original.toMap());
    expect(identical(h.state.learningGoal, original), isTrue);
    expect(evidence(), before);
    h.sql.execute('DROP TRIGGER fail_goal_clear');
    await h.tap(tester, clear);
    await h.tap(
      tester,
      find.byKey(const ValueKey('practice-confirm-clear-goal')),
    );
    expect(stored(), isNull);
    expect(h.state.learningGoal, isNull);
    expect(evidence(), before);
    expect(tester.takeException(), isNull);
    await h.disposeUi(tester);
  });

  testWidgets('stale confirmation cannot remove a newer goal', (tester) async {
    await open(tester, progress: false);
    await h.tap(tester, clear);
    final replacement = LearningGoal.fromMap({
      ...original.toMap(),
      'targetWordCount': 20,
    });
    await h.drive(tester, () => h.state.saveLearningGoal(replacement));
    await h.tap(
      tester,
      find.byKey(const ValueKey('practice-confirm-clear-goal')),
    );
    expect(stored()!.toMap(), replacement.toMap());
    expect(identical(h.state.learningGoal, replacement), isTrue);
    expect(find.text(i18n.t('practice.learning.goal_changed')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await h.disposeUi(tester);
  });

  testWidgets(
    'failed goal edit keeps the original deadline and can be retried',
    (tester) async {
      await open(tester);
      Future<void> edit() async {
        await h.tap(
          tester,
          find.widgetWithText(
            TextButton,
            i18n.t('practice.learning.edit_goal_action'),
          ),
        );
        await tester.enterText(find.byType(TextField), '20');
        for (var i = 0; i < 2; i++) {
          await h.tap(
            tester,
            find.widgetWithText(
              FilledButton,
              i18n.t('practice.learning.wizard_next'),
            ),
          );
        }
        await h.tap(
          tester,
          find.widgetWithText(
            FilledButton,
            i18n.t('practice.learning.wizard_save'),
          ),
        );
      }

      final revision = h.state.practiceRevisionListenable.value;
      h.sql.execute(
        'CREATE TRIGGER fail_goal_edit BEFORE INSERT ON settings '
        "WHEN NEW.key = 'learning_goal_v1' "
        "BEGIN SELECT RAISE(ABORT, 'injected goal edit failure'); END",
      );
      await edit();
      expect(
        find.text(i18n.t('practice.learning.goal_save_failed')),
        findsOneWidget,
      );
      expect(stored()!.toMap(), original.toMap());
      expect(identical(h.state.learningGoal, original), isTrue);
      expect(h.state.practiceRevisionListenable.value, revision);
      h.sql.execute('DROP TRIGGER fail_goal_edit');
      await edit();
      expect(stored()!.targetWordCount, 20);
      expect(stored()!.deadline, original.deadline);
      expect(stored()!.createdAt, original.createdAt);
      expect(stored()!.dailyReviewLimit, original.dailyReviewLimit);
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    },
  );

  testWidgets('disabled practice rejects a pending goal confirmation', (
    tester,
  ) async {
    await open(tester);
    await h.tap(tester, clear);
    await h.drive(tester, () => h.state.setModuleEnabled('practice', false));
    await h.tap(
      tester,
      find.byKey(const ValueKey('practice-confirm-clear-goal')),
    );
    expect(stored()!.toMap(), original.toMap());
    expect(tester.takeException(), isNull);
    await h.disposeUi(tester);
  });

  for (final progress in [false, true]) {
    testWidgets(
      'deleted goal book and empty current book remain manageable progress=$progress',
      (tester) async {
        h.state.saveLearningGoal(
          LearningGoal.fromMap({
            ...original.toMap(),
            'scopeWordbookId': otherBook.id,
          }),
        );
        await h.drive(tester, () async {
          await h.state.createWordbook('Empty goal scope');
          await h.state.deleteWordbook(otherBook);
        });
        expect(h.state.words, isEmpty);
        await open(tester, progress: progress);
        expect(
          find.text(i18n.t('practice.learning.scope_missing')),
          findsOneWidget,
        );
        expect(find.byType(LinearProgressIndicator), findsNothing);
        await h.tap(tester, clear);
        await h.tap(
          tester,
          find.byKey(const ValueKey('practice-confirm-clear-goal')),
        );
        expect(stored(), isNull);
        expect(h.state.learningGoal, isNull);
        expect(tester.takeException(), isNull);
        await h.disposeUi(tester);
      },
    );
  }
}
