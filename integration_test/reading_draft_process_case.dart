part of 'reading_process_recovery_test.dart';

const _versionBook = 'Station story words';
const _versionTitle = 'Mia changes platforms';
const _versionWords = [('platform', '站台'), ('delay', '延误'), ('announce', '宣布')];
const _extraParagraph =
    'Her brother was waiting by the entrance, so Mia sent him the new platform number.';
const _selectedTranslation = '米娅正要上车，听到工作人员宣布列车晚点。';

Future<void> _seedVersionWordbook(PracticeProcessSandbox sandbox) =>
    _seedReadingDatabase(sandbox, (database) async {
      await database.importWordbook(
        sourcePath: 'custom:reading-draft-process',
        name: _versionBook,
        entries: [
          for (final (word, meaning) in _versionWords)
            WordEntryPayload(
              word: word,
              primaryGloss: meaning,
              fields: const [],
            ),
        ],
      );
      expect(database.readingLibrary.draftCount, 0);
    });

Future<void> _verifyDraftProcess(
  WidgetTester tester,
  PracticeProcessSandbox sandbox,
  AppState state,
  String phase,
  File report,
  Size viewport,
  double scaledText,
) async {
  expect(viewport.width, closeTo(375, 1));
  expect(viewport.height, closeTo(667, 1));
  expect(scaledText, closeTo(22.4, .1));
  if (phase == 'save') {
    final book = state.wordbooks.singleWhere(
      (item) => item.name == _versionBook,
    );
    await state.selectWordbook(book);
    await _stageBothDrafts(tester, sandbox);
  } else {
    final previous = _readVersionReport(
      sandbox,
      phase == 'reopen' ? 'save' : 'reopen',
    );
    expect(pid, isNot(previous['pid']));
    final current = _versionSnapshot(sandbox);
    expect(current['drafts'], previous['drafts']);
    expect(current['materials'], previous['materials']);
    if (phase == 'reopen') {
      await _readAndSaveCandidate(tester);
    } else {
      expect(pid, isNot(_readVersionReport(sandbox, 'save')['pid']));
      await _continuePromotedStory(tester);
    }
  }
  report.writeAsStringSync(
    jsonEncode({
      'phase': phase,
      'pid': pid,
      'platform': Platform.operatingSystem,
      'viewport': {'widthDp': viewport.width, 'heightDp': viewport.height},
      'scaledText16': scaledText,
      'offlineApplicationHttp': !Platform.isAndroid,
      ..._versionSnapshot(sandbox),
    }),
    flush: true,
  );
}

Future<void> _stageBothDrafts(
  WidgetTester tester,
  PracticeProcessSandbox sandbox,
) async {
  await _chooseVersionWords(
    tester,
    _versionWords.map((pair) => pair.$1).toList(),
  );
  await _selectVersionOption<ReadingTopicPreset>(tester, 'Travel');
  await _tap(tester, ReadingCreatePage, 'More settings');
  final translation = find.descendant(
    of: find.widgetWithText(ExpansionTile, 'More settings'),
    matching: find.byType(DropdownButton<String>),
  );
  await _selectVersionOption<String>(tester, 'Chinese', control: translation);
  await _tap(tester, ReadingCreatePage, 'More settings');
  await _generateLocalVersion(tester);
  await _tap(tester, ReadingCreatePage, 'Save to my library');
  await _startOfRoute(tester, ReadingCreatePage);
  await _tap(tester, ReadingCreatePage, 'More settings');
  await _selectVersionOption<ReadingLength>(tester, 'Standard');
  await _tap(tester, ReadingCreatePage, 'More settings');
  await _generateLocalVersion(tester);
  final staged = _versionSnapshot(sandbox);
  final branch = (staged['drafts'] as List).single as Map;
  final draft = ReadingDraft.decode(branch['payload'] as String);
  expect(draft.preview!.title, _versionTitle);
  expect(draft.preview!.paragraphs, hasLength(1));
  expect(draft.candidate!.material.paragraphs.last.text, _extraParagraph);
  expect(draft.translationLanguage, 'zh');
  expect(staged['materials'], hasLength(1));

  await _popTo(tester, ReadingLibraryPage);
  await _chooseVersionWords(tester, ['announce']);
  await _popTo(tester, ReadingLibraryPage);
  final separate = _versionSnapshot(sandbox);
  expect(separate['drafts'], hasLength(2));
  expect(
    (separate['drafts'] as List).any((row) => row['id'] == branch['id']),
    isTrue,
  );
  await _tap(tester, ReadingLibraryPage, 'Reading drafts');
  expect(find.widgetWithText(ListTile, 'announce'), findsOneWidget);
  expect(find.widgetWithText(ListTile, _versionTitle), findsOneWidget);
  await _popTo(tester, ReadingLibraryPage);
}

Future<void> _readAndSaveCandidate(WidgetTester tester) async {
  await _tap(tester, ReadingLibraryPage, 'Reading drafts');
  expect(find.widgetWithText(ListTile, 'announce'), findsOneWidget);
  await _tap(tester, ReadingDraftsPage, _versionTitle);
  await _tap(tester, ReadingCreatePage, 'Current passage');
  expect(find.text(_extraParagraph, findRichText: true), findsNothing);
  final saved = find.widgetWithText(FilledButton, 'Saved to my library');
  if (saved.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      saved,
      150,
      scrollable: find.byType(Scrollable).first,
    );
  }
  expect(tester.widget<FilledButton>(saved).onPressed, isNull);
  await _startOfRoute(tester, ReadingCreatePage);
  await _tap(tester, ReadingCreatePage, 'New passage to save');
  await _tap(tester, ReadingCreatePage, 'Open the reader');
  final reader = find.byType(ReadingReaderPage);
  expect(tester.widget<ReadingReaderPage>(reader).saved, isFalse);
  expect(
    tester
        .widget<ReadingReaderPage>(reader)
        .reading
        .material
        .paragraphs
        .last
        .text,
    _extraParagraph,
  );
  await _tapReadingControl(
    tester,
    ReadingReaderPage,
    find.text('Show paragraph translation').first,
  );
  expect(
    find.textContaining(_selectedTranslation, findRichText: true),
    findsOneWidget,
  );
  await _tap(tester, ReadingReaderPage, 'Target words');
  await _tap(tester, ReadingReaderPage, 'delay');
  await _tap(tester, BottomSheet, 'Mark as unfamiliar');
  await _startOfRoute(tester, ReadingReaderPage);
  await _tap(tester, ReadingReaderPage, 'Save to my library');
  await _popTo(tester, ReadingCreatePage);
  expect(find.text('New passage to save'), findsNothing);
  await _popTo(tester, ReadingDraftsPage);
  await _popTo(tester, ReadingLibraryPage);
}

Future<void> _continuePromotedStory(WidgetTester tester) async {
  await _tap(tester, ReadingLibraryPage, 'Continue reading $_versionTitle');
  final resumed = tester.widget<ReadingReaderPage>(
    find.byType(ReadingReaderPage),
  );
  expect(resumed.saved, isTrue);
  expect(resumed.reading.material.paragraphs.last.text, _extraParagraph);
  expect(resumed.reading.progress.translations, {0});
  expect(resumed.reading.progress.unfamiliar, {1});
  await _tap(tester, ReadingReaderPage, 'Target words');
  for (final (word, meaning) in _versionWords) {
    final entry = find.widgetWithText(ListTile, word);
    expect(entry, findsOneWidget);
    expect(
      find.descendant(of: entry, matching: find.textContaining(meaning)),
      findsOneWidget,
    );
  }
  await _popTo(tester, ReadingLibraryPage);
}

Future<void> _chooseVersionWords(
  WidgetTester tester,
  List<String> words,
) async {
  await _tap(tester, ReadingLibraryPage, 'Choose a study word');
  for (final word in words) {
    await _tap(tester, ReadingSelectionPage, word);
  }
  await _startOfRoute(tester, ReadingSelectionPage);
  await _tap(
    tester,
    ReadingSelectionPage,
    'Next · ${words.length} words selected',
  );
}

Future<void> _selectVersionOption<T>(
  WidgetTester tester,
  String label, {
  Finder? control,
}) async {
  await _tapReadingControl(
    tester,
    ReadingCreatePage,
    control ?? find.byType(DropdownButton<T>),
  );
  final choice = find.text(label).hitTestable().last;
  await _until(tester, () => choice.evaluate().isNotEmpty);
  await tester.tap(choice);
  await tester.pumpAndSettle();
}

Future<void> _generateLocalVersion(WidgetTester tester) async {
  await _tap(tester, ReadingCreatePage, 'Generate this passage');
  await _tap(tester, AlertDialog, 'Generate this passage');
}

Future<void> _popTo(WidgetTester tester, Type route) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
  expect(find.byType(route), findsOneWidget);
}

Future<void> _startOfRoute(WidgetTester tester, Type route) async {
  final scrollable = find
      .descendant(of: find.byType(route), matching: find.byType(Scrollable))
      .first;
  tester.state<ScrollableState>(scrollable).position.jumpTo(0);
  await tester.pumpAndSettle();
}

Map<String, Object?> _readVersionReport(
  PracticeProcessSandbox sandbox,
  String phase,
) =>
    (jsonDecode(
              File(p.join(sandbox.root.path, '$phase.json')).readAsStringSync(),
            )
            as Map)
        .cast<String, Object?>();

Map<String, Object?> _versionSnapshot(PracticeProcessSandbox sandbox) {
  final db = sqlite3.open(sandbox.databasePath, mode: OpenMode.readOnly);
  try {
    final store = ReadingLibraryStore(db);
    final drafts = store.listDrafts(offset: 0, limit: 3);
    expect(drafts.length, store.draftCount);
    return {
      'drafts': [
        for (final draft in drafts)
          {
            'id': draft.version.id,
            'revision': draft.version.revision,
            'payload': store.loadDraft(id: draft.version.id)!.payload,
          },
      ],
      'materials': [
        for (final row in store.list())
          {'id': row.id, 'progress': store.load(row.id)!.progress.encode()},
      ],
    };
  } finally {
    db.dispose();
  }
}
