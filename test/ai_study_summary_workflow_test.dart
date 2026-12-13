import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_record.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/ai/ai_study_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_notebook_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_review_page.dart';

import 'test_support/ai_study_harness.dart';
import 'test_support/practice_recovery_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PracticeRecoveryHarness h;
  setUpAll(AppI18nCatalog.loadFromAssets);
  setUp(() async {
    h = PracticeRecoveryHarness();
    await h.setUp();
  });
  tearDown(() => h.tearDown());

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.pumpAndSettle();
    if (finder.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        finder,
        140,
        scrollable: find.byType(Scrollable).first,
      );
    }
    await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> verifyReviewedDates(
    WidgetTester tester,
    DateTime now,
    ValueChanged<DateTime> setReportClock,
  ) async {
    DateTime offsetDay(int offset) =>
        DateTime(now.year, now.month, now.day + offset);
    String day(int offset) =>
        offsetDay(offset).toIso8601String().split('T').first;
    final payloads = <Map<String, dynamic>>[];
    final ai = AiStudyHarness(
      clientFactory: () => MockClient((request) async {
        final body = jsonDecode(request.body) as Map;
        final prompt = (body['messages'] as List).last['content'] as String;
        expect(prompt, isNot(contains('Private round')));
        payloads.add(
          jsonDecode(prompt.split('\n').last) as Map<String, dynamic>,
        );
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {'content': 'Practise a short round.'},
              },
            ],
          }),
          200,
        );
      }),
    );
    addTearDown(ai.controller.dispose);
    await tester.runAsync(() async {
      FlutterSecureStorage.setMockInitialValues({});
      final settings = SettingsService(h.database);
      settings.saveWeatherEnabled(false);
      settings.savePracticeDashboard(
        PracticeDashboardState(
          history: [
            for (final (offset, total, recalled) in [
              (0, 3, 1),
              (-6, 2, 2),
              (-7, 4, 1),
              (-29, 1, 1),
              (-30, 5, 4),
              (1, 2, 1),
            ])
              PracticeSessionRecord(
                title: 'Private round $offset',
                practicedAt: offsetDay(offset).toUtc(),
                total: total,
                remembered: recalled,
              ),
          ],
        ),
      );
      await h.state.init();
      await ai.enable();
    });
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await h.drive(
      tester,
      () => tester.pumpWidget(
        ProviderScope(
          overrides: [
            appStateProvider.overrideWith((_) => h.state),
            aiStudyProvider.overrideWithValue(ai.controller),
          ],
          child: MaterialApp(
            theme: h.previewTheme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.6)),
              child: child!,
            ),
            home: const PracticeReviewPage(),
          ),
        ),
      ),
    );

    final generate = find.byKey(const ValueKey('ai-generate'));
    final dialog = find.byType(AlertDialog);
    Finder modalText(String text) =>
        find.descendant(of: dialog, matching: find.text(text));

    for (final (range, summary) in [
      ('Today', 'Today (${day(0)}) · 3 answers · 1 recalled · 2 missed.'),
      (
        'Last 7 days',
        'Last 7 days (${day(-6)} to ${day(0)}) · 5 answers · 3 recalled · 2 missed.',
      ),
      (
        'Last 30 days',
        'Last 30 days (${day(-29)} to ${day(0)}) · 10 answers · 5 recalled · 5 missed.',
      ),
      (
        'All',
        'All (${day(-30)} to ${day(1)}) · 17 answers · 10 recalled · 7 missed.',
      ),
    ]) {
      await tap(tester, find.widgetWithText(ChoiceChip, range));
      expect(find.text(summary), findsOneWidget);
      final requests = payloads.length;
      await tap(
        tester,
        find.widgetWithText(OutlinedButton, 'AI study assistant'),
      );
      expect(find.text(summary), findsOneWidget);
      expect(payloads, hasLength(requests));
      if (range == 'Today') setReportClock(offsetDay(1));
      await tap(tester, generate);
      expect(modalText('Send this practice summary?'), findsOneWidget);
      expect(modalText(summary), findsOneWidget);
      expect(modalText(ai.controller.model), findsOneWidget);
      expect(modalText(ai.controller.endpoint), findsOneWidget);
      expect(payloads, hasLength(requests));
      if (requests == 0) {
        await tap(tester, modalText('Cancel'));
        expect(payloads, isEmpty);
        expect(find.text(summary), findsOneWidget);
        await tap(tester, generate);
        await h.drive(
          tester,
          () => ai.controller.save(
            enabled: true,
            endpoint: ai.controller.endpoint,
            model: ai.controller.model,
            apiKey: 'rotated-summary-test-key',
          ),
        );
        await tap(tester, modalText('Generate study help'));
        expect(payloads, isEmpty);
        expect(
          find.text(AppI18n('en').t('ai.connection_changed')),
          findsOneWidget,
        );
        expect(find.text(summary), findsOneWidget);
        await tap(tester, generate);
      }
      await tap(tester, modalText('Generate study help'));
      expect(payloads, hasLength(requests + 1));
      expect(payloads.last, {'summary': summary});
      if (range == 'All') {
        const question = 'How can I remember unfamiliar words?';
        await tap(tester, find.widgetWithText(ChoiceChip, 'Study questions'));
        expect(find.text(summary), findsNothing);
        await tester.enterText(find.byType(TextField), question);
        await tap(tester, generate);
        expect(dialog, findsNothing);
        expect(payloads, hasLength(requests + 2));
        expect(payloads.last, {'question': question});
      }
      if (range == 'Today') setReportClock(now);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text(summary), findsOneWidget);
    }
    setReportClock(offsetDay(90));
    await tap(tester, find.widgetWithText(ChoiceChip, 'Today'));
    expect(find.text('Today (${day(90)})'), findsOneWidget);
    expect(
      find.text('There are no answers in this date range.'),
      findsOneWidget,
    );
    expect(
      find.widgetWithText(OutlinedButton, 'AI study assistant'),
      findsNothing,
    );
    setReportClock(now);
    await tap(tester, find.widgetWithText(ChoiceChip, 'All'));

    final scopeCopy = AppI18n('en').t('practice.result.notebook_scope');
    await tester.scrollUntilVisible(
      find.text(scopeCopy),
      140,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text(scopeCopy), findsOneWidget);
    final notebook = find.byKey(const ValueKey('practice-report-review'));
    await tester.scrollUntilVisible(
      notebook,
      -140,
      scrollable: find.byType(Scrollable).first,
    );
    await tap(tester, notebook);
    expect(find.byType(PracticeNotebookPage), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(payloads, hasLength(5));
    await h.disposeUi(tester);
  }

  testWidgets(
    'review sends confirmed calendar dates and free chat drops them',
    (tester) {
      final now = DateTime(2026, 1, 2, 23, 59);
      var time = now;
      return withClock(
        Clock(() => time),
        () => verifyReviewedDates(tester, now, (next) => time = next),
      );
    },
  );
}
