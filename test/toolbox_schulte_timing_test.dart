import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/toolbox_mind_tools_schulte.dart';

void main() {
  testWidgets('penalties apply once and clock ticks do not rebuild cells', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(420, 4800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: SchulteGridTrainingCard()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('schulte-panel-assist-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('schulte-penalty-switch')));
    await tester.pumpAndSettle();
    Finder cell(int number) => find.byKey(Key('schulte-cell-$number'));
    await tester.tap(cell(1));
    await tester.pump();
    await tester.tap(cell(3));
    await tester.pump();
    final tile = tester.widget(cell(2));
    final position = tester.getCenter(cell(2));
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.widget(cell(2)), same(tile));
    expect(tester.getCenter(cell(2)), position);
    expect(find.text('1.5 s'), findsOneWidget);
    await tester.tap(cell(3));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('3.0 s'), findsOneWidget);
    for (var number = 2; number <= 25; number++) {
      await tester.tap(cell(number));
      await tester.pump();
    }
    expect(find.text('3.0 s'), findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
