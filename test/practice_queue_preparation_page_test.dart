import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/indexed_word_entries.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/core/module_system/module_id.dart';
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
  Widget page(Future<List<WordEntry>> Function() snapshot) =>
      PracticeSessionPage(
        title: 'queue preparation',
        words: IndexedWordEntries(
          orderedIds: h.words.map((w) => w.id!).toList(),
          initialEntries: [],
          loadIds: (_) =>
              throw StateError('UI must not synchronously load pages'),
          snapshotLoader: snapshot,
        ),
      );

  testWidgets(
    'queue awaits snapshot before content and recovery, preserving order',
    (tester) async {
      final gate = Completer<List<WordEntry>>();
      await h.mount(tester, page(() => gate.future), settle: false);
      expect(
        find.byKey(const ValueKey('practice-preparation-loading')),
        findsOneWidget,
      );
      expect(h.state.preparationIds, isEmpty);
      await h.drive(tester, () => gate.complete(h.words));
      expect(
        find.byKey(const ValueKey('practice-preparation-loading')),
        findsNothing,
      );
      expect(h.state.preparationIds, hasLength(1));
      await h.drive(tester, () async {
        final saved = await h.state.readPracticeRecovery(
          h.state.preparationIds.single,
        );
        expect(saved.words.map((w) => w.id), h.words.map((w) => w.id));
      });
      await h.disposeUi(tester);
    },
  );

  testWidgets('wrong snapshot order fails before saving and can retry', (
    tester,
  ) async {
    var calls = 0;
    await h.mount(
      tester,
      page(() async => ++calls == 1 ? h.words.reversed.toList() : h.words),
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
    expect(calls, 2);
    expect(h.state.preparationIds, hasLength(1));
    await h.disposeUi(tester);
  });

  testWidgets('late queue after exit never creates recovery', (tester) async {
    final gate = Completer<List<WordEntry>>();
    await h.mount(tester, page(() => gate.future), settle: false);
    await h.disposeUi(tester);
    await h.drive(tester, () => gate.complete(h.words));
    expect(h.state.preparationIds, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('disabled module rejects late queue and reloads after reenable', (
    tester,
  ) async {
    final gate = Completer<List<WordEntry>>();
    var calls = 0;
    await h.mount(
      tester,
      page(() {
        calls++;
        return gate.future;
      }),
      settle: false,
    );
    await h.drive(
      tester,
      () => h.state.setModuleEnabled(ModuleIds.practice, false),
    );
    await h.drive(tester, () => gate.complete(h.words));
    expect(h.state.preparationIds, isEmpty);
    await h.drive(
      tester,
      () => h.state.setModuleEnabled(ModuleIds.practice, true),
    );
    expect(calls, 2);
    expect(h.state.preparationIds, hasLength(1));
    await h.disposeUi(tester);
  });
}
