import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'learning_page_profile_support.dart';

/// Observations share one stopwatch; polling is not exact widget build timing.
Future<Map<String, Object?>> profilePrefixReady(
  WidgetTester tester,
  AppState state,
  int targetId,
  Finder targetRow,
) async {
  final watch = Stopwatch()..start();
  int? selectedMicros;
  int? mountedMicros;
  int? dialogGoneMicros;
  void observeSelection() {
    if (state.currentWord?.id == targetId) {
      selectedMicros ??= watch.elapsedMicroseconds;
    }
  }

  state.addListener(observeSelection);
  try {
    observeSelection();
    await tester.tap(find.text('OK').last);
    final tapMicros = watch.elapsedMicroseconds;
    var polls = 0;
    await profileUntil(tester, () {
      polls++;
      observeSelection();
      if (find.byType(AlertDialog).evaluate().isEmpty) {
        dialogGoneMicros ??= watch.elapsedMicroseconds;
      }
      if (targetRow.evaluate().isNotEmpty) {
        mountedMicros ??= watch.elapsedMicroseconds;
      }
      return state.currentWord?.id == targetId &&
          targetRow.hitTestable().evaluate().isNotEmpty;
    });
    return {
      'readyMicros': watch.elapsedMicroseconds,
      'tapReturnedMicros': tapMicros,
      'selectedObservedMicros': selectedMicros,
      'rowMountedObservedMicros': mountedMicros,
      'dialogGoneObservedMicros': dialogGoneMicros,
      'dialogPresentAtReady': find.byType(AlertDialog).evaluate().isNotEmpty,
      'polls': polls,
    };
  } finally {
    state.removeListener(observeSelection);
    watch.stop();
  }
}
