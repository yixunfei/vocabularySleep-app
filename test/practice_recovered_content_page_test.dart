import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_content_policy.dart';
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

  testWidgets(
    'worker index avoids second preparation but still waits for save',
    (tester) async {
      await tester.runAsync(() => h.seed(answered: 0));
      final saved = await tester.runAsync(
        () => h.state.readPracticeRecovery('saved'),
      );
      expect(saved!.contentIndex, isNotNull);
      final gate = Completer<void>();
      h.state.prepareGate = gate;
      var calls = 0;
      await h.mount(
        tester,
        ProviderScope(
          overrides: [
            practiceContentPreparationProvider.overrideWithValue((words) async {
              calls++;
              throw StateError('recovered index must be reused');
            }),
          ],
          child: PracticeSessionPage.recovered(saved),
        ),
        settle: false,
      );
      expect(
        find.byKey(const ValueKey('practice-preparation-loading')),
        findsOneWidget,
      );
      expect(calls, 0);
      await h.drive(tester, () => gate.complete());
      expect(
        find.byKey(const ValueKey('practice-preparation-loading')),
        findsNothing,
      );
      expect(find.widgetWithText(FilledButton, 'Remembered'), findsOneWidget);
      expect(calls, 0);
      await h.disposeUi(tester);
    },
  );

  testWidgets('new round from recovered result prepares content afresh', (
    tester,
  ) async {
    await tester.runAsync(() => h.seed(queue: [h.words.first], answered: 1));
    final saved = await tester.runAsync(
      () => h.state.readPracticeRecovery('saved'),
    );
    var calls = 0;
    await h.mount(
      tester,
      ProviderScope(
        overrides: [
          practiceContentPreparationProvider.overrideWithValue((words) async {
            calls++;
            return PracticeContentPolicy(words);
          }),
        ],
        child: PracticeSessionPage.recovered(saved!),
      ),
    );
    expect(calls, 0);
    await h.tap(tester, find.text('New round'));
    expect(calls, 1);
    expect(find.widgetWithText(FilledButton, 'Remembered'), findsOneWidget);
    await h.disposeUi(tester);
  });
}
