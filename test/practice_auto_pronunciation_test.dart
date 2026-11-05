import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
  tearDown(() async => h.tearDown());

  for (final scenario in ['off', 'off-on', 'module-off', 'unmount']) {
    testWidgets('queued auto pronunciation respects $scenario', (tester) async {
      await h.mount(
        tester,
        PracticeSessionPage(title: 'Audio lifecycle', words: h.words),
      );
      await h.tap(
        tester,
        find.byKey(const ValueKey('practice-session-settings-toggle')),
      );
      final toggle = tester
          .widget<SwitchListTile>(
            find.byKey(const ValueKey('practice-auto-play-switch')),
          )
          .onChanged!;
      expect(h.state.pronunciationRequests, 0);
      // Invoke real control callbacks before advancing a frame, so the queued
      // pronunciation must revalidate the final state rather than captured UI.
      await h.drive(tester, () async {
        toggle(true);
        if (scenario == 'off' || scenario == 'off-on') toggle(false);
        if (scenario == 'off-on') toggle(true);
        if (scenario == 'module-off') {
          h.state.setModuleEnabled(ModuleIds.practice, false);
        }
        if (scenario == 'unmount') {
          await tester.pumpWidget(const SizedBox.shrink());
        }
      });
      expect(h.state.pronunciationRequests, scenario == 'off-on' ? 1 : 0);
      expect(tester.takeException(), isNull);
      if (scenario != 'unmount') await h.disposeUi(tester);
    });
  }
}
