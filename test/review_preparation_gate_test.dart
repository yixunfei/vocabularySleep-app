import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/review_preparation_gate.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/review_session_preparation.dart';

const value = ReviewPreparation([], 0, 0);
void main() {
  Widget page(
    ReviewPrepare prepare, {
    bool visible = true,
    String text = 'ready',
    String language = 'en',
  }) => MaterialApp(
    home: TickerMode(
      enabled: visible,
      child: ReviewPreparationGate(
        title: 'Review',
        i18n: AppI18n(language),
        prepare: prepare,
        builder: (_, result) => Scaffold(body: Text(text)),
      ),
    ),
  );

  testWidgets('serializes requests and rejects stale success', (tester) async {
    final calls = <Completer<ReviewPreparation?>>[];
    Future<ReviewPreparation?> read(bool Function() current) {
      final c = Completer<ReviewPreparation?>();
      calls.add(c);
      return c.future;
    }

    await tester.pumpWidget(page(read, text: 'old'));
    await tester.pump(Duration.zero);
    expect(calls, hasLength(1));
    await tester.pumpWidget(page(read, text: 'new'));
    expect(calls, hasLength(1));
    calls.first.complete(value);
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    expect(find.text('old'), findsNothing);
    expect(calls, hasLength(2));
    calls.last.complete(value);
    await tester.pump(Duration.zero);
    expect(find.text('new'), findsOneWidget);
  });

  testWidgets('hidden and disposed work cannot publish errors', (tester) async {
    final calls = <Completer<ReviewPreparation?>>[];
    final guards = <bool Function()>[];
    Future<ReviewPreparation?> read(bool Function() current) {
      guards.add(current);
      final c = Completer<ReviewPreparation?>();
      calls.add(c);
      return c.future;
    }

    await tester.pumpWidget(page(read));
    await tester.pump(Duration.zero);
    await tester.pumpWidget(page(read, visible: false));
    expect(guards.first(), isFalse);
    calls.first.completeError(StateError('stale'));
    await tester.pump(Duration.zero);
    expect(
      find.byKey(const ValueKey('review-preparation-error')),
      findsNothing,
    );
    await tester.pumpWidget(page(read));
    await tester.pump(Duration.zero);
    expect(calls, hasLength(2));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(guards.last(), isFalse);
    calls.last.completeError(StateError('disposed'));
    await tester.pump(Duration.zero);
    expect(tester.takeException(), isNull);
  });

  for (final language in ['zh', 'en', 'ja', 'de', 'fr', 'es', 'ru']) {
    testWidgets('retry fits $language landscape keyboard and 2x text', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 375);
      tester.view.viewInsets = const FakeViewPadding(bottom: 180);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      var calls = 0;
      Future<ReviewPreparation?> read(bool Function() current) async {
        calls++;
        if (calls == 1) throw StateError('current');
        return value;
      }

      await tester.pumpWidget(page(read, language: language));
      await tester.pump(Duration.zero);
      await tester.pump(Duration.zero);
      expect(
        find.byKey(const ValueKey('review-preparation-error')),
        findsOneWidget,
      );
      final retry = find.byType(FilledButton);
      await tester.ensureVisible(retry);
      expect(tester.getSize(retry).height, greaterThanOrEqualTo(48));
      await tester.tap(retry);
      await tester.pump(Duration.zero);
      await tester.pump(Duration.zero);
      expect(find.text('ready'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
