import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/core/module_system/module_id.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_content_policy.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_content_preparation.dart';
import 'package:vocabulary_sleep_app/src/state/practice_content_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'test_support/practice_recovery_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PracticeRecoveryHarness h;
  setUp(() async {
    h = PracticeRecoveryHarness();
    await h.setUp();
  });
  tearDown(() => h.tearDown());
  Widget page(PracticeContentPreparation prepare) => ProviderScope(
    overrides: [practiceContentPreparationProvider.overrideWithValue(prepare)],
    child: PracticeSessionPage(title: 'content preparation', words: h.words),
  );

  testWidgets(
    'content gate precedes recovery and successful index survives save retry',
    (tester) async {
      final gate = Completer<PracticeContentPolicy>();
      var calls = 0;
      h.state.prepareError = StateError('save once');
      await h.mount(
        tester,
        page((words) {
          calls++;
          return gate.future;
        }),
        settle: false,
      );
      expect(
        find.byKey(const ValueKey('practice-preparation-loading')),
        findsOneWidget,
      );
      expect(h.state.preparationIds, isEmpty);
      await h.drive(
        tester,
        () => gate.complete(PracticeContentPolicy(h.words)),
      );
      expect(
        find.byKey(const ValueKey('practice-preparation-failed')),
        findsOneWidget,
      );
      expect(calls, 1);
      await h.tap(
        tester,
        find.byKey(const ValueKey('practice-preparation-retry')),
      );
      expect(
        find.byKey(const ValueKey('practice-preparation-loading')),
        findsNothing,
      );
      expect(h.state.preparationIds, hasLength(2));
      expect(calls, 1);
      await h.disposeUi(tester);
    },
  );

  testWidgets('content error can retry without premature recovery writes', (
    tester,
  ) async {
    var calls = 0;
    await h.mount(
      tester,
      page((words) async {
        if (++calls == 1) throw StateError('content once');
        return PracticeContentPolicy(words);
      }),
    );
    expect(
      find.byKey(const ValueKey('practice-preparation-failed')),
      findsOneWidget,
    );
    expect(h.state.preparationIds, isEmpty);
    await h.tap(
      tester,
      find.byKey(const ValueKey('practice-preparation-retry')),
    );
    expect(h.state.preparationIds, hasLength(1));
    expect(calls, 2);
    await h.disposeUi(tester);
  });

  testWidgets('late content after exit cannot create a recovery session', (
    tester,
  ) async {
    final gate = Completer<PracticeContentPolicy>();
    await h.mount(tester, page((words) => gate.future), settle: false);
    await h.disposeUi(tester);
    await h.drive(tester, () => gate.complete(PracticeContentPolicy(h.words)));
    expect(h.state.preparationIds, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'disabled module rejects late content and reenable prepares again',
    (tester) async {
      final gate = Completer<PracticeContentPolicy>();
      var calls = 0;
      await h.mount(
        tester,
        page((words) {
          calls++;
          return gate.future;
        }),
        settle: false,
      );
      await h.drive(
        tester,
        () => h.state.setModuleEnabled(ModuleIds.practice, false),
      );
      await h.drive(
        tester,
        () => gate.complete(PracticeContentPolicy(h.words)),
      );
      expect(h.state.preparationIds, isEmpty);
      await h.drive(
        tester,
        () => h.state.setModuleEnabled(ModuleIds.practice, true),
      );
      expect(calls, 2);
      expect(h.state.preparationIds, hasLength(1));
      await h.disposeUi(tester);
    },
  );
}
