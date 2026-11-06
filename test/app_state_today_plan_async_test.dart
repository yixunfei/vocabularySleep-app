import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/models/learning_goal.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/models/word_memory_progress.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/state/practice_store.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_today_plan.dart';
import 'test_support/app_state_test_doubles.dart';
import 'test_support/practice_recovery_harness.dart';

List<Object?> signature(LearningTodayPlan? p) => p == null
    ? []
    : [
        p.wordbookId,
        p.revision,
        p.generatedAt,
        p.newCompleted,
        p.reviewCompleted,
        p.overflowCount,
        p.goalScopeMismatch,
        p.queue.map((w) => w.id).toList(),
        p.due.map((w) => w.id).toList(),
        p.fresh.map((w) => w.id).toList(),
      ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PracticeRecoveryHarness h;
  setUp(() async {
    h = PracticeRecoveryHarness();
    await h.setUp();
    await h.state.init();
    await h.state.selectWordbook(
      h.database.getWordbooks().firstWhere(
        (b) => b.id == h.words.first.wordbookId,
      ),
    );
  });
  tearDown(() => h.tearDown());

  test(
    'native AppState matches synchronous preview and pending answers',
    () async {
      final now = DateTime.now();
      expect(
        signature(await h.state.learningTodayPlanAsync(now: now)),
        signature(h.state.learningTodayPlan(now: now)),
      );
      h.state.recordPracticeAnswer(entry: h.words.first, remembered: true);
      expect(
        signature(await h.state.learningTodayPlanAsync(now: now)),
        signature(h.state.learningTodayPlan(now: now)),
      );
    },
  );

  test(
    'memory revision invalidates without dashboard notification or pending events',
    () async {
      final store = PracticeStore();
      final settings = SettingsService(h.database);
      final state = AppState(
        database: h.database,
        settings: settings,
        playback: TrackingPlaybackService(),
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(h.database, settings: settings),
        practiceStore: store,
      );
      try {
        await state.selectWordbook(h.state.selectedWordbook);
        final revision = state.practiceRevisionListenable.value;
        final old = state.learningTodayPlanAsync();
        store.replaceWordMemoryProgress({
          h.words.first.id!: WordMemoryProgress(
            wordId: h.words.first.id!,
            timesPlayed: 2,
            timesCorrect: 2,
            consecutiveCorrect: 2,
            nextReview: DateTime.now().subtract(const Duration(days: 1)),
          ),
        });
        expect(state.practiceRevisionListenable.value, revision);
        expect(await old, isNull);
        expect(
          (await state.learningTodayPlanAsync())!.due.single.id,
          h.words.first.id,
        );
        final beforeMutation = state.learningTodayPlanAsync();
        final id = h.words.first.id!;
        store.wordMemoryProgressByWordId[id] = store
            .wordMemoryProgressByWordId[id]!
            .copyWith(nextReview: DateTime.now().add(const Duration(days: 1)));
        store.markWordMemoryProgressChanged();
        expect(state.practiceRevisionListenable.value, revision);
        expect(await beforeMutation, isNull);
        expect((await state.learningTodayPlanAsync())!.due, isEmpty);
      } finally {
        await state.closePracticePersistence();
        state.dispose();
      }
    },
  );

  test(
    'loaded full entries retain examples and custom fields in async preview',
    () async {
      await h.database.importWordbook(
        sourcePath: 'custom:rich-plan',
        name: 'rich',
        entries: const [
          WordEntryPayload(
            word: 'rich',
            primaryGloss: 'meaning',
            fields: [
              WordFieldItem(
                key: 'example',
                label: 'Example',
                value: 'A rich example.',
              ),
              WordFieldItem(
                key: 'custom_note',
                label: 'Note',
                value: 'Extra content',
              ),
            ],
          ),
        ],
      );
      await h.state.selectWordbook(
        h.database.getWordbooks().firstWhere(
          (b) => b.path == 'custom:rich-plan',
        ),
      );
      final expected = h.state.learningTodayPlan()!.queue.single.toJsonMap();
      expect(h.state.words.single.fields.length, greaterThanOrEqualTo(2));
      final actual = (await h.state.learningTodayPlanAsync())!.queue.single
          .toJsonMap();
      expect(actual, expected);
    },
  );

  test('goal revision invalidates in-flight success', () async {
    final old = h.state.learningTodayPlanAsync();
    final now = DateTime.now();
    h.state.saveLearningGoal(
      LearningGoal(
        targetWordCount: 10,
        createdAt: now,
        deadline: now.add(const Duration(days: 5)),
        dailyNewQuota: 1,
      ),
    );
    expect(await old, isNull);
    expect((await h.state.learningTodayPlanAsync())!.fresh, hasLength(1));
  });

  test(
    'flush invalidates pending snapshot even without practice revision change',
    () async {
      h.state.recordPracticeAnswer(entry: h.words.first, remembered: true);
      final revision = h.state.practiceRevisionListenable.value;
      final old = h.state.learningTodayPlanAsync();
      h.state.flushPendingPersistence();
      expect(h.state.practiceRevisionListenable.value, revision);
      expect(await old, isNull);
      final current = await h.state.learningTodayPlanAsync();
      expect(current!.newCompleted, 1);
      expect(current.fresh.map((w) => w.id), [h.words.last.id]);
      expect(h.sql.select('SELECT * FROM word_memory_events'), hasLength(1));
    },
  );

  test(
    'book switch rejects old scope and returns the new book queue',
    () async {
      await h.database.importWordbook(
        sourcePath: 'custom:async-other',
        name: 'other',
        entries: const [WordEntryPayload(word: 'other', fields: [])],
      );
      final book = h.database.getWordbooks().firstWhere(
        (b) => b.path == 'custom:async-other',
      );
      final old = h.state.learningTodayPlanAsync();
      final switching = h.state.selectWordbook(book);
      expect(await old, isNull);
      await switching;
      final current = (await h.state.learningTodayPlanAsync())!;
      expect(current.wordbookId, book.id);
      expect(current.queue.single.word, 'other');
    },
  );

  test('same-book reload and disposal reject in-flight results', () async {
    final old = h.state.learningTodayPlanAsync();
    final reload = h.state.selectWordbook(h.state.selectedWordbook);
    expect(await old, isNull);
    await reload;
    await h.state.closePracticePersistence();
    final last = h.state.learningTodayPlanAsync();
    h.state.dispose();
    expect(await last, isNull);
    expect(await h.state.learningTodayPlanAsync(), isNull);
  });

  test(
    'current SQL failure propagates, stale failure drops, then retry works',
    () async {
      h.sql.execute('ALTER TABLE word_memory_events RENAME TO hidden_events');
      try {
        await expectLater(
          h.state.learningTodayPlanAsync(),
          throwsA(isA<SqliteException>()),
        );
        final old = h.state.learningTodayPlanAsync();
        h.state.clearLearningGoal();
        expect(await old, isNull);
      } finally {
        h.sql.execute('ALTER TABLE hidden_events RENAME TO word_memory_events');
      }
      expect((await h.state.learningTodayPlanAsync())!.queue, hasLength(2));
    },
  );
}
