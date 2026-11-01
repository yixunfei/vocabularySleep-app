part of 'practice_process_recovery_test.dart';

void _registerQualityProcessCase(String? phase) {
  testWidgets(
    'actual app preserves four qualities across three processes',
    (tester) async {
      final sandbox = PracticeProcessSandbox.open();
      PathProviderPlatform.instance = sandbox;
      FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
      HttpOverrides.global = OfflineProcessHttpOverrides();
      if (phase == 'first') await _createFixture(sandbox);
      application.main();
      await _until(tester, () => find.byType(AppShell).evaluate().isNotEmpty);
      final state = ProviderScope.containerOf(
        tester.element(find.byType(AppShell)),
      ).read(appStateProvider);
      await _until(tester, () => state.initialized);
      Map<String, Object?>? saveRetry;
      if (phase == 'first') {
        await state.selectWordbook(
          state.wordbooks.firstWhere((b) => b.path == 'custom:process-test'),
        );
        await _setProcessGoal(tester, state);
        await _tapVisible(
          tester,
          find.byKey(const ValueKey('practice-today-start')),
        );
      } else {
        final previous =
            jsonDecode(
                  File(
                    p.join(sandbox.root.path, 'first.json'),
                  ).readAsStringSync(),
                )
                as Map;
        await _tapVisible(
          tester,
          find.byKey(const ValueKey('practice-recovery-entry')),
        );
        final resume = find.byKey(
          ValueKey('practice-recovery-resume-${previous['session_id']}'),
        );
        await _until(tester, () => resume.evaluate().isNotEmpty);
        await _tapVisible(tester, resume);
      }
      await _until(
        tester,
        () => find.byType(PracticeSessionPage).evaluate().isNotEmpty,
      );
      final page = tester.widget<PracticeSessionPage>(
        find.byType(PracticeSessionPage),
      );
      expect(page.words.map((w) => w.word), [
        'alpha',
        'beta',
        'gamma',
        'delta',
      ]);
      if (phase != 'first') {
        expect(page.recoveredSession!.cursor, phase == 'second' ? 2 : 4);
        expect(
          page.recoveredSession!.answers.map((a) => a.quality),
          phase == 'second' ? [1, 3] : [1, 3, 4, 5],
        );
      }
      if (phase == 'first' || phase == 'second') {
        final ratings = phase == 'first' ? ['again', 'hard'] : ['good', 'easy'];
        for (final rating in ratings) {
          await _tapVisible(
            tester,
            find.text(rating == 'again' ? 'Not yet' : 'Remembered'),
          );
          final chip = find.byKey(ValueKey('practice-quality-$rating'));
          await _until(tester, () => chip.evaluate().isNotEmpty);
          await _tapVisible(tester, chip);
          if (Platform.isAndroid && phase == 'first' && rating == 'again') {
            saveRetry = await _confirmWithWriteLock(tester, sandbox, state);
          } else {
            await _tapVisible(
              tester,
              find.text(rating == 'easy' ? 'Finish round' : 'Next word'),
            );
          }
          final expected = switch (rating) {
            'again' => 1,
            'hard' => 2,
            'good' => 3,
            _ => 4,
          };
          await _until(tester, () => _cursor(sandbox.databasePath) == expected);
        }
      }
      final row = _read(sandbox.databasePath);
      final goal = state.learningGoal;
      expect(goal?.targetWordCount, 10);
      expect(goal?.dailyNewQuota, 4);
      row['goal'] = goal!.toMap();
      if (saveRetry != null) row['save_retry'] = saveRetry;
      final expected = phase == 'first' ? 2 : 4;
      expect(row['cursor'], expected);
      expect(row['receipts'], expected);
      expect(row['events'], expected);
      expect(row['outbox'], 0);
      expect(state.practiceTodayReviewed, expected);
      if (phase != 'first') {
        expect(state.practiceSessionHistory.single.qualityCounts, {
          'again': 1,
          'hard': 1,
          'good': 1,
          'easy': 1,
        });
        expect(state.practiceSessionHistory.single.objectiveAnswered, 0);
        expect(
          find.byKey(const ValueKey('practice-quality-summary')),
          findsOneWidget,
        );
      }
      final db = sqlite3.open(sandbox.databasePath, mode: OpenMode.readOnly);
      try {
        final qualities = db
            .select('SELECT quality FROM word_memory_events ORDER BY id')
            .map((r) => r['quality'])
            .toList();
        expect(qualities, phase == 'first' ? [1, 3] : [1, 3, 4, 5]);
        row['qualities'] = qualities;
        expect(db.select('PRAGMA integrity_check').single.values.single, 'ok');
      } finally {
        db.dispose();
      }
      if (phase == 'first' || phase == 'second') {
        await _markAndWait(sandbox, phase!, row);
      } else {
        if (practiceProcessSetting('PRACTICE_PROCESS_TEST_WORKFLOW') == '1') {
          row['workflow'] = await _verifyResultWorkflow(tester, sandbox, state);
        }
        if (Platform.isAndroid) await state.closePracticePersistence();
        _writeMarker(sandbox, 'verify', row);
        if (Platform.isAndroid) {
          // The mobile test runner uninstalls the package on success. Keep its
          // isolated data alive until the host has exported the final evidence.
          await _until(
            tester,
            () => File(
              p.join(sandbox.root.path, 'evidence-collected'),
            ).existsSync(),
          );
        }
      }
    },
    skip: phase == null,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

Future<void> _setProcessGoal(WidgetTester tester, AppState state) async {
  final entry = find.byKey(const ValueKey('practice-goal-entry'));
  await tester.scrollUntilVisible(
    entry,
    150,
    scrollable: find.byType(Scrollable).first,
  );
  await _tapVisible(tester, entry);
  final field = find.descendant(
    of: find.byType(BottomSheet),
    matching: find.byType(TextField),
  );
  await _until(tester, () => field.evaluate().isNotEmpty);
  await tester.enterText(field, '0');
  await _tapVisible(tester, find.widgetWithText(FilledButton, 'Next'));
  expect(state.learningGoal, isNull);
  expect(find.text('Enter a whole number from 10 to 100000.'), findsOneWidget);
  for (final value in ['10', '30', '4']) {
    await tester.enterText(field, value);
    await _tapVisible(
      tester,
      find.widgetWithText(FilledButton, value == '4' ? 'Save goal' : 'Next'),
    );
  }
  expect(find.byType(BottomSheet), findsNothing);
  expect(state.learningGoal?.targetWordCount, 10);
  expect(state.learningGoal?.dailyNewQuota, 4);
  final start = find.byKey(const ValueKey('practice-today-start'));
  await tester.scrollUntilVisible(
    start,
    -150,
    scrollable: find.byType(Scrollable).first,
  );
}
