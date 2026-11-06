import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/learning_goal.dart';
import 'package:vocabulary_sleep_app/src/models/wordbook.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_today_plan.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/study_practice_entry.dart';

LearningTodayPlan result(int count, {int book = 1, int day = 6}) =>
    LearningTodayPlan(
      wordbookId: book,
      generatedAt: DateTime(2026, 11, day),
      revision: 0,
      newCompleted: 0,
      reviewCompleted: 0,
      overflowCount: 0,
      due: [],
      fresh: List.generate(
        count,
        (i) => WordEntry(id: i + 1, wordbookId: book, word: 'w$i'),
      ),
      goalScopeMismatch: false,
    );

class HeaderState extends ChangeNotifier implements AppState {
  final reads = <Completer<LearningTodayPlan?>>[];
  final revision = ValueNotifier(0);
  int syncReads = 0;
  bool _disposed = false;
  int book = 1;
  bool loaded = true;
  @override
  String get uiLanguage => 'en';
  @override
  bool get busy => false;
  @override
  bool get wordbookImportActive => false;
  @override
  bool get selectedWordbookLoaded => loaded;
  @override
  int get wordsVersion => book;
  @override
  LearningGoal? get learningGoal {
    if (!loaded) throw StateError('settings database not initialized');
    return null;
  }

  @override
  Wordbook get selectedWordbook => Wordbook(
    id: book,
    name: 'Book',
    path: 'custom:$book',
    wordCount: 5,
    createdAt: null,
  );
  @override
  ValueNotifier<int> get practiceRevisionListenable => revision;
  @override
  bool isModuleEnabled(String moduleId) => true;
  @override
  LearningTodayPlan? learningTodayPlan({DateTime? now}) {
    syncReads++;
    return result(1);
  }

  @override
  Future<LearningTodayPlan?> learningTodayPlanAsync({DateTime? now}) {
    final pending = Completer<LearningTodayPlan?>();
    reads.add(pending);
    return pending.future;
  }

  void switchBook() {
    book++;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    revision.dispose();
    super.dispose();
  }
}

Future<void> pumpHeader(
  WidgetTester tester,
  HeaderState state, {
  GlobalKey<NavigatorState>? navigator,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [appStateProvider.overrideWith((ref) => state)],
      child: MaterialApp(
        navigatorKey: navigator,
        home: Scaffold(body: StudyPracticeEntry(onOpenPractice: () {})),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> finish(WidgetTester tester, HeaderState state) async {
  await tester.pumpWidget(const SizedBox());
  state.dispose();
}

void main() {
  testWidgets('study header before loaded book never reads goal settings', (
    tester,
  ) async {
    final state = HeaderState()..loaded = false;
    await pumpHeader(tester, state);
    expect(tester.takeException(), isNull);
    await finish(tester, state);
  });

  testWidgets('study header reads asynchronously outside build', (
    tester,
  ) async {
    final state = HeaderState();
    await pumpHeader(tester, state);
    expect(state.syncReads, 0);
    expect(state.reads, hasLength(1));
    state.reads.single.complete(result(2));
    await tester.pumpAndSettle();
    expect(find.text('Review 0 · New 2 · Deferred 0'), findsOneWidget);
    expect(state.reads, hasLength(1));
    await finish(tester, state);
  });
  testWidgets('study header rejects stale in-flight revision result', (
    tester,
  ) async {
    final state = HeaderState();
    await pumpHeader(tester, state);
    state.revision.value++;
    await tester.pump();
    state.reads[0].complete(result(1));
    await tester.pumpAndSettle();
    expect(find.text('Review 0 · New 1 · Deferred 0'), findsNothing);
    expect(state.reads, hasLength(2));
    state.reads[1].complete(result(3));
    await tester.pumpAndSettle();
    expect(find.text('Review 0 · New 3 · Deferred 0'), findsOneWidget);
    await finish(tester, state);
  });
  testWidgets('study header reloads switched wordbook', (tester) async {
    final state = HeaderState();
    await pumpHeader(tester, state);
    state.reads[0].complete(result(1));
    await tester.pumpAndSettle();
    state.switchBook();
    await tester.pumpAndSettle();
    await tester.pump(Duration.zero);
    await tester.pumpAndSettle();
    expect(find.text('Review 0 · New 1 · Deferred 0'), findsNothing);
    state.reads[1].complete(result(4, book: 2));
    await tester.pumpAndSettle();
    expect(find.text('Review 0 · New 4 · Deferred 0'), findsOneWidget);
    await finish(tester, state);
  });
  testWidgets('study header hidden route defers refresh until return', (
    tester,
  ) async {
    final state = HeaderState();
    final nav = GlobalKey<NavigatorState>();
    await pumpHeader(tester, state, navigator: nav);
    state.reads[0].complete(result(1));
    await tester.pumpAndSettle();
    nav.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('cover')),
      ),
    );
    await tester.pumpAndSettle();
    final reads = state.reads.length;
    state.revision.value++;
    await tester.pump(const Duration(minutes: 2));
    expect(state.reads.length, reads);
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(state.reads.length, reads + 1);
    state.reads.last.complete(result(2));
    await tester.pumpAndSettle();
    expect(find.text('Review 0 · New 2 · Deferred 0'), findsOneWidget);
    await finish(tester, state);
  });
  testWidgets(
    'study header minute refresh recovers error and next-day summary',
    (tester) async {
      final state = HeaderState();
      await pumpHeader(tester, state);
      state.reads[0].completeError(StateError('injected'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(minutes: 1));
      await tester.pump();
      expect(state.reads, hasLength(2));
      state.reads[1].complete(result(5, day: 7));
      await tester.pumpAndSettle();
      expect(find.text('Review 0 · New 5 · Deferred 0'), findsOneWidget);
      await finish(tester, state);
    },
  );
  testWidgets('study header resume refreshes without hidden reads', (
    tester,
  ) async {
    final state = HeaderState();
    await pumpHeader(tester, state);
    state.reads[0].complete(result(1));
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    final count = state.reads.length;
    state.revision.value++;
    await tester.pump(const Duration(minutes: 2));
    expect(state.reads.length, count);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(state.reads.length, count + 1);
    state.reads.last.complete(result(2));
    await tester.pumpAndSettle();
    await finish(tester, state);
  });
  testWidgets('study header disposed read cannot publish', (tester) async {
    final state = HeaderState();
    await pumpHeader(tester, state);
    await tester.pumpWidget(const SizedBox());
    state.reads.single.complete(result(2));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    state.dispose();
  });
}
