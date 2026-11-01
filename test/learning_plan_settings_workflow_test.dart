import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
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
  late LearningGoal original;
  late Wordbook book;
  late Wordbook other;
  late List<WordEntry> words;
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    h = PracticeRecoveryHarness();
    await h.setUp();
    for (final count in [12, 3]) {
      await h.database.importWordbook(
        sourcePath: 'custom:plan-$count',
        name: count == 12 ? 'Plan book' : 'Other plan',
        entries: List.generate(
          count,
          (i) => WordEntryPayload(
            word: 'planned-$count-$i',
            primaryGloss: 'meaning $i',
            fields: const [],
          ),
        ),
      );
    }
    book = h.database.getWordbooks().firstWhere(
      (b) => b.path == 'custom:plan-12',
    );
    other = h.database.getWordbooks().firstWhere(
      (b) => b.path == 'custom:plan-3',
    );
    words = h.database.getWords(book.id);
    final now = DateTime.now();
    for (var i = 0; i < 7; i++) {
      final offset = [-1, 1, 6, 7, 3, 30, 30][i];
      h.database.upsertWordMemoryProgress(
        WordMemoryProgress(
          wordId: words[i].id!,
          timesPlayed: i >= 5 ? 8 : 1,
          timesCorrect: i == 4
              ? 0
              : i >= 5
              ? 8
              : 1,
          consecutiveCorrect: i == 4
              ? 0
              : i >= 5
              ? 8
              : 1,
          memoryState: i >= 5 ? 'mastered' : 'learning',
          nextReview: now.add(Duration(days: offset)),
        ),
      );
    }
    await h.state.init();
    await h.state.selectWordbook(book);
    original = LearningGoal(
      targetWordCount: 10,
      createdAt: now.subtract(const Duration(days: 1)),
      deadline: now.add(const Duration(days: 20, hours: 23)),
      dailyReviewLimit: 17,
    );
    h.state.saveLearningGoal(original);
  });
  tearDown(() => h.tearDown());

  Future<void> edit(
    WidgetTester tester, {
    bool progress = false,
    bool shortDeadline = false,
    bool mount = true,
  }) async {
    if (mount) {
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
    }
    final entry = progress
        ? find.widgetWithText(TextButton, 'Edit goal')
        : find.byKey(const ValueKey('practice-goal-entry'));
    await h.drive(tester, () async {
      await tester.scrollUntilVisible(
        entry,
        250,
        scrollable: find.byType(Scrollable).first,
      );
    });
    await h.tap(tester, entry);
    for (var i = 0; i < 2; i++) {
      await h.tap(tester, find.widgetWithText(FilledButton, 'Next'));
      if (i == 0 && shortDeadline) {
        await tester.enterText(find.byType(TextField), '1');
      }
    }
  }

  final options = find.byKey(const ValueKey('goal-plan-options'));
  final review = find.byKey(const ValueKey('goal-review-limit'));
  final save = find.widgetWithText(FilledButton, 'Save goal');
  final enabled = find.byKey(const ValueKey('goal-new-words-enabled'));
  LearningGoal stored() => SettingsService(h.database).loadLearningGoal()!;

  Future<void> chooseScope(WidgetTester tester, String name) async {
    await h.tap(tester, find.byType(DropdownButtonFormField<int>));
    await h.tap(tester, find.text(name).last);
  }

  testWidgets('plan settings expose the persisted review limit', (
    tester,
  ) async {
    await edit(tester);
    expect(options, findsOneWidget);
    await h.tap(tester, options);
    expect(review, findsOneWidget);
    await tester.enterText(review, '0');
    await h.tap(tester, find.widgetWithText(FilledButton, 'Save goal'));
    final saved = SettingsService(h.database).loadLearningGoal()!;
    expect(saved.dailyReviewLimit, 0);
    expect(saved.deadline, original.deadline);
    expect(h.state.learningTodayPlan()!.due, hasLength(2));
    expect(h.state.learningTodayPlan()!.fresh, hasLength(5));
    await h.disposeUi(tester);
  });

  testWidgets('scoped seven-day preview is reachable from progress', (
    tester,
  ) async {
    await h.mount(
      tester,
      const Scaffold(body: PracticePage(section: PracticeHubSection.progress)),
    );
    final forecast = find.byKey(const ValueKey('practice-learning-forecast'));
    await h.drive(tester, () async {
      await tester.scrollUntilVisible(
        find.byType(PracticeLearningGoalCard),
        250,
        scrollable: find.byType(Scrollable).first,
      );
    });
    expect(forecast, findsOneWidget);
    await h.tap(tester, find.text('Due over the next seven days'));
    for (var day = 0; day < 7; day++) {
      final row = find.byKey(ValueKey('learning-forecast-day-$day'));
      expect(row, findsOneWidget);
      expect(
        find.descendant(
          of: row,
          matching: find.text('${[2, 1, 0, 0, 0, 0, 1][day]} words due'),
        ),
        findsOneWidget,
      );
    }
    expect(stored().toMap(), original.toMap());
    await h.disposeUi(tester);
  });

  for (final progress in [false, true]) {
    testWidgets('pause new words and limit actual reviews progress=$progress', (
      tester,
    ) async {
      await edit(tester, progress: progress);
      await h.tap(tester, options);
      await tester.enterText(review, '1');
      await h.tap(tester, enabled);
      await h.tap(tester, save);
      expect(stored().dailyNewQuota, 0);
      expect(stored().dailyReviewLimit, 1);
      expect(stored().deadline, original.deadline);
      expect(stored().createdAt, original.createdAt);
      expect(stored().scopeWordbookId, isNull);
      final plan = h.state.learningTodayPlan()!;
      expect(plan.queue, hasLength(1));
      expect(plan.fresh, isEmpty);
      expect(plan.overflowCount, 1);
      await h.disposeUi(tester);
      await h.drive(tester, () async {
        await h.rebuildState();
        await h.state.init();
        await h.state.selectWordbook(book);
      });
      expect(h.state.learningTodayPlan()!.queue, hasLength(1));
      expect(stored().dailyNewQuota, 0);
    });
  }

  testWidgets(
    'invalid hidden review draft cannot bypass validation or cancel',
    (tester) async {
      await edit(tester);
      for (final value in ['', 'abc', '-1', '100001']) {
        await h.tap(tester, options);
        await tester.enterText(review, value);
        await h.tap(tester, options);
        await h.tap(tester, save);
        expect(review, findsOneWidget);
        expect(stored().toMap(), original.toMap());
        expect(
          find.text('Enter a whole number from 0 to 100000.'),
          findsOneWidget,
        );
        // Leave options collapsed for the next iteration's opening action.
        await h.tap(tester, options);
      }
      await h.tap(tester, find.widgetWithText(TextButton, 'Cancel'));
      expect(stored().toMap(), original.toMap());
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'scope binds, stays unavailable across books, then follows current',
    (tester) async {
      await edit(tester);
      await h.tap(tester, options);
      await chooseScope(tester, 'Other plan');
      expect(find.byKey(const ValueKey('goal-adopt-quota')), findsNothing);
      await h.tap(tester, save);
      expect(stored().scopeWordbookId, other.id);
      expect(h.state.learningTodayPlan()!.goalScopeMismatch, isTrue);
      expect(h.state.learningGoalProgressReport, isNull);
      expect(h.state.learningTodayPlan()!.queue, isEmpty);
      await edit(tester, mount: false);
      await h.tap(tester, options);
      await chooseScope(tester, 'Follow the current wordbook');
      await h.tap(tester, save);
      expect(stored().scopeWordbookId, isNull);
      expect(stored().deadline, original.deadline);
      expect(
        h.state.learningGoalProgressReport!.laneDistribution.totalCount,
        12,
      );
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    },
  );

  testWidgets('quota advice changes the draft only after explicit adoption', (
    tester,
  ) async {
    await edit(tester, shortDeadline: true);
    await tester.enterText(find.byType(TextField), '1');
    await h.tap(tester, options);
    final adopt = find.byKey(const ValueKey('goal-adopt-quota'));
    expect(adopt, findsOneWidget);
    expect(stored().toMap(), original.toMap());
    await h.tap(tester, adopt);
    final quota = find.descendant(
      of: find.byKey(const ValueKey('goal_step_quota')),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(quota).controller!.text, '8');
    expect(stored().toMap(), original.toMap());
    await h.tap(tester, save);
    expect(stored().dailyNewQuota, 8);
    expect(h.state.learningTodayPlan()!.fresh, hasLength(5));
    expect(tester.takeException(), isNull);
    await h.disposeUi(tester);
  });

  testWidgets(
    'settings save failure keeps the goal and actual queue unchanged',
    (tester) async {
      await edit(tester);
      await h.tap(tester, options);
      await tester.enterText(review, '1');
      await h.tap(tester, enabled);
      final revision = h.state.practiceRevisionListenable.value;
      h.sql.execute(
        'CREATE TRIGGER fail_plan_settings BEFORE INSERT ON settings '
        "WHEN NEW.key = 'learning_goal_v1' "
        "BEGIN SELECT RAISE(ABORT, 'injected plan failure'); END",
      );
      await h.tap(tester, save);
      expect(stored().toMap(), original.toMap());
      expect(h.state.learningTodayPlan()!.fresh, hasLength(5));
      expect(h.state.practiceRevisionListenable.value, revision);
      h.sql.execute('DROP TRIGGER fail_plan_settings');
      await edit(tester, mount: false);
      await h.tap(tester, options);
      await tester.enterText(review, '1');
      await h.tap(tester, save);
      expect(stored().dailyReviewLimit, 1);
      expect(stored().dailyNewQuota, 10);
      expect(stored().deadline, original.deadline);
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'changing books while editing rejects a stale planning snapshot',
    (tester) async {
      await edit(tester);
      await h.tap(tester, options);
      await tester.enterText(review, '1');
      await h.drive(tester, () => h.state.selectWordbook(other));
      await h.tap(tester, save);
      expect(stored().toMap(), original.toMap());
      expect(
        find.text(AppI18n('en').t('practice.learning.goal_changed')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'a deleted fixed scope stays explicit until the user changes it',
    (tester) async {
      h.state.saveLearningGoal(
        LearningGoal.fromMap({
          ...original.toMap(),
          'scopeWordbookId': other.id,
        }),
      );
      await h.drive(tester, () => h.state.deleteWordbook(other));
      await edit(tester);
      await h.tap(tester, options);
      final selected = tester.widget<DropdownButtonFormField<int>>(
        find.byType(DropdownButtonFormField<int>),
      );
      expect(selected.initialValue, other.id);
      expect(find.byKey(const ValueKey('goal-adopt-quota')), findsNothing);
      await h.tap(tester, save);
      expect(stored().scopeWordbookId, other.id);
      expect(h.state.learningGoalProgressReport, isNull);
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    },
  );

  testWidgets('forecast reacts only to commits and keeps whole-book scope', (
    tester,
  ) async {
    h.state.saveLearningGoal(
      LearningGoal.fromMap({...original.toMap(), 'scopeWordbookId': book.id}),
    );
    await h.mount(
      tester,
      const Scaffold(body: PracticePage(section: PracticeHubSection.progress)),
    );
    await h.drive(tester, () async {
      await tester.scrollUntilVisible(
        find.byType(PracticeLearningGoalCard),
        250,
        scrollable: find.byType(Scrollable).first,
      );
    });
    await h.tap(tester, find.text('Due over the next seven days'));
    void expectDay(int day, int count) => expect(
      find.descendant(
        of: find.byKey(ValueKey('learning-forecast-day-$day')),
        matching: find.text('$count words due'),
      ),
      findsOneWidget,
    );
    expectDay(0, 2);
    expectDay(6, 1);
    final submission = PracticeSessionSubmission(
      question: const PracticeQuestionIdentity(sessionId: 'forecast', index: 0),
      entry: words.first,
      remembered: true,
      createdAt: DateTime.now(),
    );
    Future<void> commit() async {
      await h.state.commitPracticeSessionAnswer(
        submission: submission,
        title: 'Forecast answer',
        words: [words.first],
      );
    }

    h.sql.execute(
      'CREATE TRIGGER fail_forecast_answer BEFORE INSERT ON word_memory_events '
      "BEGIN SELECT RAISE(ABORT, 'injected forecast failure'); END",
    );
    await h.drive(tester, () async {
      await expectLater(commit(), throwsA(isA<Exception>()));
    });
    expectDay(0, 2);
    expectDay(6, 1);
    h.sql.execute('DROP TRIGGER fail_forecast_answer');
    await h.drive(tester, commit);
    expectDay(0, 1);
    expectDay(6, 2);
    await h.drive(tester, commit);
    expectDay(0, 1);
    expectDay(6, 2);
    expect(h.sql.select('SELECT * FROM word_memory_events'), hasLength(1));
    await h.drive(tester, () => h.state.setSearchQuery('planned-12-0'));
    expect(h.state.visibleWords, hasLength(1));
    expectDay(0, 1);
    expectDay(6, 2);
    await h.drive(tester, () => h.state.selectWordbook(other));
    expect(
      find.byKey(const ValueKey('practice-learning-forecast')),
      findsNothing,
    );
    expect(h.state.learningGoalProgressReport, isNull);
    expect(tester.takeException(), isNull);
    await h.disposeUi(tester);
  });
}
