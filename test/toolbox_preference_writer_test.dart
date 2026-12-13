import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/services/toolbox_preference_writer.dart';

void main() {
  testWidgets(
    'pending snapshots are coalesced, flushed on exit and written in order',
    (tester) async {
      final writes = <int>[];
      final first = Completer<void>();
      final writer = ToolboxPreferenceWriter<int>((value) async {
        writes.add(value);
        if (value == 2) await first.future;
      }, delay: const Duration(milliseconds: 200));
      writer.schedule(() => 1);
      await tester.pump(const Duration(milliseconds: 150));
      writer.schedule(() => 2);
      await tester.pump(const Duration(milliseconds: 200));
      expect(writes, [2]);
      var current = 3;
      writer.schedule(() => current);
      final pending = writer.flush();
      current = 4;
      await tester.pump();
      expect(writes, [2]);
      first.complete();
      await pending;
      await tester.pump(const Duration(seconds: 1));
      await writer.flush();
      expect(writes, [2, 3]);
    },
  );
}
