import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:vocabulary_sleep_app/main_native.dart' as application;
import 'package:vocabulary_sleep_app/src/models/app_home_tab.dart';
import 'package:vocabulary_sleep_app/src/models/reading_draft.dart';
import 'package:vocabulary_sleep_app/src/models/reading_material.dart';
import 'package:vocabulary_sleep_app/src/models/reading_progress.dart';
import 'package:vocabulary_sleep_app/src/models/study_sense_snapshot.dart';
import 'package:vocabulary_sleep_app/src/repositories/reading_library_store.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/learning/reading_archive.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_import_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/app_shell.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/data_management_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/more_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_archive_page.dart';

import 'learning_page_profile_support.dart';
import 'practice_process_sandbox.dart';
import 'windows_reading_archive_picker.dart';

const _id = '56dd48c4-42bf-45f8-96f7-41ae8a497658';
const _exportTitle = 'My departure notice';
const _localTitle = 'Local platform note';
const _archiveTitle = 'Import and export reading materials';
const _choose = 'Choose a reading materials file';
const _confirm = 'Confirm merge';
const _merged = 'Reading materials merged.';
const _failed = 'The action could not be completed. Try again.';
Duration get _pickerTimeout => Platform.isWindows
    ? const Duration(minutes: 3)
    : const Duration(seconds: 45);

void registerReadingArchivePickerProbe(
  String description, {
  required bool mobile,
}) {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(description, (tester) async {
    expect(mobile ? Platform.isAndroid : Platform.isWindows, isTrue);
    final control = PracticeProcessSandbox.open();
    final phase = File(p.join(control.root.path, 'phase')).readAsStringSync();
    expect(phase, anyOf('export', 'import'));
    final sandbox = PracticeProcessSandbox.openAt(
      control.root.path,
      p.join(control.root.path, phase),
    );
    PathProviderPlatform.instance = sandbox;
    FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
    if (!mobile) {
      final previousNetwork = HttpOverrides.current;
      HttpOverrides.global = ProfileOfflineHttp();
      addTearDown(() => HttpOverrides.global = previousNetwork);
    }
    await _seed(sandbox, exporting: phase == 'export');

    final errorHandler = FlutterError.onError;
    application.main();
    final shell = find.byType(AppShell);
    await profileUntil(tester, () => shell.evaluate().isNotEmpty);
    final context = tester.element(shell);
    final state = ProviderScope.containerOf(context).read(appStateProvider);
    await profileUntil(tester, () => state.initialized);
    FlutterError.onError = errorHandler;
    final WindowsReadingArchivePicker? windowsPicker;
    if (mobile) {
      windowsPicker = null;
    } else {
      final directory =
          Platform.environment['READING_ARCHIVE_WINDOWS_TEST_FILES'];
      if (directory == null || !Directory(directory).existsSync()) {
        throw StateError('Windows archive test files directory is required');
      }
      final originalPicker = FilePicker.platform;
      expect(originalPicker, isA<FilePickerWindows>());
      windowsPicker = WindowsReadingArchivePicker(directory);
      FilePicker.platform = windowsPicker;
      addTearDown(() => FilePicker.platform = originalPicker);
    }

    final size = MediaQuery.sizeOf(context);
    final scaled = MediaQuery.textScalerOf(context).scale(16);
    if (mobile) {
      expect(size.width, closeTo(375, 1));
      expect(size.height, closeTo(667, 1));
      expect(scaled, closeTo(22.4, 0.1));
    }
    await _tap(tester, MorePage, 'Data management', scroll: true);
    await _tap(tester, DataManagementPage, _archiveTitle, scroll: true);

    final store = state.readingLibrary;
    final before = _digest(store);
    final draft = store.draft()!;
    if (phase == 'export') {
      await _tap(
        tester,
        ReadingArchivePage,
        'Export saved materials and progress',
      );
      _marker(sandbox, 'system-save');
      await profileUntil(
        tester,
        () => _shown('Reading materials exported.'),
        timeout: _pickerTimeout,
      );
      if (windowsPicker != null) {
        expect(windowsPicker.selections, [
          p.join(windowsPicker.directory, '已保存 材料.json'),
        ]);
      }
      expect(_digest(store), before);
    } else {
      await _importThroughPicker(tester, sandbox, store, before, windowsPicker);
    }
    expect(store.draft(), draft);
    expect(tester.takeException(), isNull);
    _marker(sandbox, 'result', {
      'phase': phase,
      'viewport': [size.width, size.height],
      'scaledText16': scaled,
      'before': before,
      'after': _digest(store),
      if (windowsPicker != null) 'pickerSelections': windowsPicker.selections,
      'draft': jsonDecode(draft),
      'materials': [
        for (final reading in store.readAll(maxBytes: ReadingArchive.maxBytes))
          {
            'title': reading.title,
            'material': jsonDecode(reading.material.encode()),
            'progress': jsonDecode(reading.progress.encode()),
          },
      ],
    });
  });
}

Future<void> _importThroughPicker(
  WidgetTester tester,
  PracticeProcessSandbox sandbox,
  ReadingLibraryStore store,
  String before,
  WindowsReadingArchivePicker? windowsPicker,
) async {
  final choose = find.widgetWithText(OutlinedButton, _choose);
  for (final step in ['first', 'cancel', 'same-file', 'broken']) {
    if (windowsPicker != null) {
      windowsPicker.importDialogTitle = switch (step) {
        'first' => '1/4  Open 已保存 材料.json',
        'cancel' => '2/4  Cancel this dialog (Esc)',
        'same-file' => '3/4  Open 已保存 材料.json again',
        _ => '4/4  Open 损坏 文件.json',
      };
      windowsPicker.importDirectory = switch (step) {
        'cancel' => p.join(windowsPicker.directory, '取消预览 空目录'),
        'broken' => p.join(windowsPicker.directory, '损坏归档 样本'),
        _ => windowsPicker.directory,
      };
      if (step != 'first') {
        final beforeDialog = 'before-$step';
        _marker(sandbox, beforeDialog);
        final control = File(
          p.join(sandbox.root.path, '$beforeDialog.continue'),
        );
        await profileUntil(tester, control.existsSync, timeout: _pickerTimeout);
      }
    }
    await _tap(tester, ReadingArchivePage, _choose);
    _marker(sandbox, 'system-$step');
    await profileUntil(
      tester,
      () => tester.widget<OutlinedButton>(choose).onPressed != null,
      timeout: _pickerTimeout,
    );
    if (windowsPicker != null) {
      expect(
        windowsPicker.selections.last,
        switch (step) {
          'cancel' => null,
          'broken' => p.join(windowsPicker.importDirectory!, '损坏 文件.json'),
          _ => p.join(windowsPicker.directory, '已保存 材料.json'),
        },
        reason: 'Unexpected native dialog selection for $step',
      );
    }
    if (step == 'first' || step == 'cancel') {
      expect(_digest(store), before);
    }
    if (step == 'broken') {
      expect(_shown(_failed), isTrue);
      expect(_shown(_confirm), isFalse);
      expect(store.list(), hasLength(2));
      return;
    }
    expect(_shown(_confirm), isTrue);
    expect(
      find.textContaining('The file contains 1 materials.'),
      findsOneWidget,
    );
    if (step == 'first') continue;
    final previous = _digest(store);
    await _tap(tester, ReadingArchivePage, _confirm);
    await profileUntil(tester, () => _shown(_merged));
    expect(store.list(), hasLength(2));
    expect(store.load(_id)!.title, _localTitle);
    final imported = store.list().singleWhere((row) => row.id != _id);
    expect(imported.title, _exportTitle);
    final progress = store.load(imported.id)!.progress;
    expect(progress.paragraph, 1);
    expect(progress.unfamiliar, {0});
    expect(progress.answers, {0});
    expect(progress.translations, {1});
    if (step == 'same-file') expect(_digest(store), previous);
  }
}

bool _shown(String label) => find.text(label).evaluate().isNotEmpty;

String _digest(ReadingLibraryStore store) =>
    ReadingArchive.digest(store.readAll(maxBytes: ReadingArchive.maxBytes));

void _marker(
  PracticeProcessSandbox sandbox,
  String name, [
  Map<String, Object?> fields = const {},
]) {
  final path = p.join(sandbox.root.path, '$name.json');
  final staging = File('$path.pending')..createSync(exclusive: true);
  staging.writeAsStringSync(jsonEncode({'pid': pid, ...fields}), flush: true);
  staging.renameSync(path);
}

Future<void> _seed(
  PracticeProcessSandbox sandbox, {
  required bool exporting,
}) async {
  expect(File(sandbox.databasePath).existsSync(), isFalse);
  final db = AppDatabaseService(WordbookImportService());
  await db.init();
  try {
    SettingsService(db)
      ..saveUiLanguage('en')
      ..saveStartupPage(AppHomeTab.more)
      ..saveFirstRunSetupCompleted(true)
      ..saveStartupTodoPromptEnabled(false)
      ..saveRemoteResourcePrewarmCompleted(true)
      ..saveWeatherEnabled(false);
    const source = StudySenseSnapshot(
      wordbookId: 7,
      identity: 'archive:platform',
      senseIndex: 1,
      word: 'platform',
      meaning: 'place beside the tracks',
      language: 'en',
      sourceName: 'Rail vocabulary',
    );
    const local = StudySenseSnapshot(
      wordbookId: 9,
      identity: 'archive:station',
      senseIndex: 0,
      word: 'station',
      meaning: 'place to catch a train',
      language: 'en',
      sourceName: 'Local vocabulary',
    );
    final store = db.readingLibrary;
    store.save(
      ReadingMaterial(
        id: _id,
        createdAt: DateTime.utc(2026, 12, 1),
        title: exporting ? 'Departure notice' : _localTitle,
        source: ReadingMaterialSource.template,
        language: 'en',
        targets: [exporting ? source : local],
        paragraphs: [
          ReadingParagraph(const [ReadingSpan('The train departs at nine.')]),
          exporting
              ? ReadingParagraph(const [
                  ReadingSpan('Wait at '),
                  ReadingSpan('platform', target: 0),
                  ReadingSpan(' four.'),
                ], translation: '请在四号站台等候。')
              : ReadingParagraph(const [
                  ReadingSpan('Return to the '),
                  ReadingSpan('station', target: 0),
                  ReadingSpan('.'),
                ]),
        ],
        questions: const [
          ReadingQuestion('Where do you wait?', 'At platform four.', 1),
        ],
      ),
      progress: exporting
          ? ReadingProgress(
              status: ReadingStatus.reading,
              paragraph: 1,
              openedAt: 1500,
              unfamiliar: [0],
              translations: [1],
              answers: [0],
            )
          : ReadingProgress(),
    );
    if (exporting) {
      store.rename(
        _id,
        _exportTitle,
        expectedDigest: store.load(_id)!.material.digest,
      );
    }
    store.saveDraft(
      ReadingDraft(targets: [exporting ? local : source]).encode(),
    );
  } finally {
    db.dispose();
  }
}

Future<void> _tap(
  WidgetTester tester,
  Type routeType,
  String label, {
  bool scroll = false,
}) async {
  final route = find.byType(routeType);
  await profileUntil(tester, () => route.evaluate().isNotEmpty);
  final button = find.descendant(of: route, matching: find.text(label));
  if (scroll && button.evaluate().isEmpty) {
    final list = find.descendant(of: route, matching: find.byType(Scrollable));
    await tester.scrollUntilVisible(button, 170, scrollable: list.first);
  }
  await profileUntil(tester, () => button.evaluate().isNotEmpty);
  await tester.ensureVisible(button);
  await tester.pump();
  expect(button.hitTestable(), findsOneWidget, reason: label);
  await tester.tap(button.hitTestable());
  await tester.pump();
}
