import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/core/module_system/module_id.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/models/reading_draft.dart';
import 'package:vocabulary_sleep_app/src/models/reading_material.dart';
import 'package:vocabulary_sleep_app/src/models/reading_progress.dart';
import 'package:vocabulary_sleep_app/src/models/study_sense_snapshot.dart';
import 'package:vocabulary_sleep_app/src/repositories/reading_library_store.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/data_management_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_library_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_reader_page.dart';

import 'test_support/practice_recovery_harness.dart';

ReadingMaterial _reading(
  int index,
  String title,
  String word, {
  ReadingGenre? genre,
}) => ReadingMaterial(
  id: 'e8577a17-4705-4985-9dd3-${index.toString().padLeft(12, '0')}',
  createdAt: DateTime.utc(2026, 11, 1).add(Duration(hours: index)),
  source: ReadingMaterialSource.template,
  title: title,
  language: 'en',
  genre: genre,
  targets: [
    StudySenseSnapshot(
      wordbookId: 5,
      identity: 'fixture:$word',
      senseIndex: 0,
      word: word,
      meaning: '$word gloss',
      language: 'en',
    ),
  ],
  paragraphs: [
    ReadingParagraph([
      const ReadingSpan('Recall '),
      ReadingSpan(word, target: 0),
      const ReadingSpan('.'),
    ]),
    ReadingParagraph([ReadingSpan('Second paragraph in $title.')]),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PracticeRecoveryHarness h;
  setUpAll(AppI18nCatalog.loadFromAssets);
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    h = PracticeRecoveryHarness();
    await h.setUp();
  });
  tearDown(() => h.tearDown());

  Finder tile(String title) => find.widgetWithText(ListTile, title);
  final dialog = find.byType(AlertDialog);
  Finder inDialog(Finder child) => find.descendant(of: dialog, matching: child);
  Finder actionsFor(String title) => find.descendant(
    of: tile(title),
    matching: find.byType(PopupMenuButton<bool>),
  );

  Future<void> tap(WidgetTester tester, Finder finder) async {
    if (finder.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        finder,
        185,
        scrollable: find.byType(Scrollable).first,
      );
    }
    await h.tap(tester, finder);
  }

  Future<void> menu(WidgetTester tester, String title, String action) async {
    await tap(tester, actionsFor(title));
    await tap(tester, find.text(action));
  }

  List<String> titles(WidgetTester tester) => [
    for (final row in tester.widgetList<ListTile>(find.byType(ListTile)))
      (row.title! as Text).data!,
  ];

  testWidgets('library search stays visible when reading is enabled again', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(h.state.init);
    final store = h.database.readingLibrary;
    final river = _reading(1, 'River crossing', 'river');
    final station = _reading(2, 'Station map', 'platform');
    for (final material in [river, station]) {
      store.save(
        material,
        progress: ReadingProgress(status: ReadingStatus.finished),
      );
    }

    await h.mount(tester, const ReadingLibraryPage(), textScale: 1.4);
    final search = find.byType(TextField);
    final finished = find.widgetWithText(ChoiceChip, 'Finished');
    await tap(tester, finished);
    expect(tester.widget<ChoiceChip>(finished).selected, isTrue);
    await tester.enterText(search, 'RiVeR');
    await tester.pumpAndSettle();
    expect(titles(tester), ['River crossing']);

    await h.drive(
      tester,
      () => h.state.setModuleEnabled(ModuleIds.studyReading, false),
    );
    expect(search, findsNothing);
    await h.drive(
      tester,
      () => h.state.setModuleEnabled(ModuleIds.studyReading, true),
    );
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).controller.text,
      'RiVeR',
    );
    expect(tester.widget<ChoiceChip>(finished).selected, isTrue);
    expect(titles(tester), ['River crossing']);

    await tester.enterText(search, '');
    await tester.pumpAndSettle();
    expect(titles(tester), ['Station map', 'River crossing']);
    expect(store.load(river.id)!.progress.status, ReadingStatus.finished);
    await h.disposeUi(tester);
  });

  testWidgets(
    'library sorts and filters material without altering other progress when renaming and deleting',
    (tester) async {
      await tester.runAsync(() async {
        await h.state.init();
        h.state.setUiLanguage('en');
        await h.seed();
      });
      final store = h.database.readingLibrary;
      final oldest = _reading(1, 'River crossing', 'river');
      final finished = _reading(2, 'Rain warning', 'river');
      final newest = _reading(
        3,
        'Station map',
        'Platform',
        genre: ReadingGenre.instructions,
      );
      store.save(
        oldest,
        progress: ReadingProgress(
          status: ReadingStatus.reading,
          paragraph: 1,
          openedAt: DateTime.utc(2026, 12, 1, 14).millisecondsSinceEpoch,
        ),
      );
      store.save(
        finished,
        progress: ReadingProgress(
          status: ReadingStatus.finished,
          openedAt: DateTime.utc(2026, 12, 1, 11).millisecondsSinceEpoch,
        ),
      );
      store.save(newest);
      final draft = ReadingDraft(targets: oldest.targets).encode();
      store.saveDraft(draft);
      final receipts = h.sql.select('SELECT * FROM practice_answer_receipts');
      final events = h.sql.select('SELECT * FROM word_memory_events');

      await h.mount(tester, const ReadingLibraryPage());
      expect(titles(tester), ['Station map', 'Rain warning', 'River crossing']);
      expect(
        find.descendant(
          of: tile('Station map'),
          matching: find.text(
            'Unread · English · Short instructions · Local template passage',
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: tile('Station map'),
          matching: find.text('Target words · Platform'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: tile('Rain warning'),
          matching: find.text('Finished · English · Local template passage'),
        ),
        findsOneWidget,
      );
      await tap(tester, find.byTooltip('Sort materials'));
      await tap(
        tester,
        find.widgetWithText(
          CheckedPopupMenuItem<ReadingLibraryOrder>,
          'Recently opened',
        ),
      );
      expect(titles(tester), ['River crossing', 'Rain warning', 'Station map']);
      await tap(tester, find.text('Continue reading River crossing'));
      expect(find.byType(ReadingReaderPage), findsOneWidget);
      expect(store.load(oldest.id)!.progress.paragraph, 1);
      await h.drive(tester, tester.binding.handlePopRoute);

      final search = find.byType(TextField);
      await tester.enterText(search, '  RiVeR  ');
      await tester.pumpAndSettle();
      expect(titles(tester), ['River crossing', 'Rain warning']);
      await tap(tester, find.widgetWithText(ChoiceChip, 'Finished'));
      expect(titles(tester), ['Rain warning']);
      await tap(tester, find.widgetWithText(ChoiceChip, 'In progress'));
      expect(titles(tester), ['River crossing']);
      await tap(tester, find.widgetWithText(ChoiceChip, 'Unread'));
      expect(titles(tester), isEmpty);
      await tester.enterText(search, '');
      await tester.pumpAndSettle();
      expect(titles(tester), ['Station map']);

      await menu(tester, 'Station map', 'Rename material');
      await tester.enterText(
        inDialog(find.byType(TextField)),
        'Map to the station',
      );
      await tap(tester, inDialog(find.widgetWithText(FilledButton, 'OK')));
      expect(titles(tester), ['Map to the station']);
      expect(store.load(newest.id)!.title, 'Map to the station');
      expect(store.load(newest.id)!.material.encode(), newest.encode());
      expect(store.load(newest.id)!.progress.status, ReadingStatus.unread);
      await tap(tester, tile('Map to the station'));
      expect(store.load(newest.id)!.progress.status, ReadingStatus.reading);
      await tap(tester, find.text('Mark as finished'));
      expect(store.load(newest.id)!.progress.status, ReadingStatus.finished);
      await h.drive(tester, tester.binding.handlePopRoute);
      expect(titles(tester), isEmpty);
      await tap(tester, find.widgetWithText(ChoiceChip, 'All'));
      expect(titles(tester), [
        'Map to the station',
        'River crossing',
        'Rain warning',
      ]);
      final materials = ReadingLibraryStore.table;
      final targets = ReadingLibraryStore.indexTable;
      final preserved = h.sql.select(
        'SELECT * FROM $materials WHERE id!=? ORDER BY id',
        [oldest.id],
      );
      final preservedIndex = h.sql.select(
        'SELECT * FROM $targets WHERE material_id!=? ORDER BY material_id,target_index',
        [oldest.id],
      );

      await menu(tester, 'River crossing', 'Delete');
      expect(
        find.text('Delete River crossing and its reading progress?'),
        findsOneWidget,
      );
      await tap(tester, inDialog(find.text('Cancel')));
      expect(store.load(oldest.id), isNotNull);
      await menu(tester, 'River crossing', 'Delete');
      await tap(tester, inDialog(find.widgetWithText(FilledButton, 'Delete')));
      expect(titles(tester), ['Map to the station', 'Rain warning']);
      expect(store.load(oldest.id), isNull);
      expect(h.sql.select('SELECT * FROM $materials ORDER BY id'), preserved);
      expect(
        h.sql.select(
          'SELECT * FROM $targets ORDER BY material_id,target_index',
        ),
        preservedIndex,
      );
      expect(h.sql.select('SELECT * FROM practice_answer_receipts'), receipts);
      expect(h.sql.select('SELECT * FROM word_memory_events'), events);
      expect(store.draft(), draft);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'deleting the last item on page two returns to the previous page without an empty next page',
    (tester) async {
      final store = h.database.readingLibrary;
      for (var index = 0; index < 31; index++) {
        store.save(_reading(index, 'Library entry $index', 'word$index'));
      }
      await h.mount(tester, const ReadingLibraryPage());
      await tap(tester, find.text('Next page'));
      expect(titles(tester), ['Library entry 0']);
      expect(find.text('Previous page'), findsOneWidget);
      expect(find.text('Next page'), findsNothing);
      await menu(tester, 'Library entry 0', 'Delete');
      await tap(tester, inDialog(find.widgetWithText(FilledButton, 'Delete')));
      expect(tile('Library entry 30').hitTestable(), findsOneWidget);
      expect(find.text('No materials match this view.'), findsNothing);

      await tester.scrollUntilVisible(
        tile('Library entry 1'),
        245,
        scrollable: find.byType(Scrollable).first,
      );
      final scroll = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      scroll.position.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.text('Next page'), findsNothing);
      expect(find.text('Previous page'), findsNothing);
      expect(store.list().length, 30);
      await h.disposeUi(tester);
    },
  );

  for (final action in ['Rename material', 'Delete']) {
    testWidgets('$action confirms the displayed passage across a restore', (
      tester,
    ) async {
      final original = _reading(1, 'Walk beside the river', 'river');
      final restored = _reading(1, 'Station transfer', 'platform');
      final expectedProgress = ReadingProgress(
        status: ReadingStatus.reading,
        paragraph: 1,
        unfamiliar: [0],
        openedAt: 42,
      );
      late String backupPath;
      await h.drive(tester, () async {
        await h.state.init();
        h.state.setUiLanguage('en');
        final store = h.database.readingLibrary;
        store.save(restored, progress: expectedProgress);
        backupPath = await h.database.createSafetyBackup(reason: 'reading');
        store.delete(restored.id, expectedDigest: restored.digest);
        store.save(original);
      });
      await h.mount(tester, const ReadingLibraryPage());
      await menu(tester, original.title, action);
      if (action != 'Delete') {
        await tester.enterText(inDialog(find.byType(TextField)), 'Old edit');
      }
      await h.drive(tester, () async {
        h.database.readingLibrary.delete(
          original.id,
          expectedDigest: original.digest,
        );
        final backups = await h.state.listDatabaseBackups();
        final backup = backups.singleWhere((entry) => entry.path == backupPath);
        // The restore replaces the database file and needs all old handles closed.
        h.sql.dispose();
        try {
          expect(await h.state.restoreDatabaseBackup(backup), isTrue);
        } finally {
          h.sql = sqlite3.open(h.database.dbPath);
        }
      });
      final store = h.database.readingLibrary;
      final before = store.load(restored.id);
      expect(before?.material.digest, restored.digest);
      expect(before?.progress.encode(), expectedProgress.encode());

      final button = action == 'Delete' ? action : 'OK';
      await tap(tester, inDialog(find.widgetWithText(FilledButton, button)));
      final after = store.load(restored.id);
      expect(after?.title, restored.title);
      expect(after?.material.encode(), before?.material.encode());
      expect(after?.progress.encode(), before?.progress.encode());
      expect(store.list(query: 'platform').single.id, restored.id);
      expect(store.list(query: 'river'), isEmpty);
      expect(tile(restored.title), findsOneWidget);
      expect(
        find.text('The action could not be completed. Try again.'),
        findsOneWidget,
      );

      await menu(tester, restored.title, 'Rename material');
      await tester.enterText(inDialog(find.byType(TextField)), 'Current edit');
      await tap(tester, inDialog(find.widgetWithText(FilledButton, 'OK')));
      expect(store.load(restored.id)?.title, 'Current edit');
      expect(
        store.load(restored.id)?.progress.encode(),
        expectedProgress.encode(),
      );
      await h.disposeUi(tester);
    });
  }

  testWidgets('continue reading cannot open different content at the same ID', (
    tester,
  ) async {
    final prior = _reading(1, 'Walk beside the river', 'river');
    final incoming = _reading(1, 'Station transfer', 'platform');
    final store = h.database.readingLibrary;
    store.save(prior, progress: ReadingProgress(openedAt: 42));
    await h.mount(tester, const ReadingLibraryPage());
    final continueReading = find.text('Continue reading Walk beside the river');
    expect(continueReading, findsOneWidget);
    store.delete(prior.id, expectedDigest: prior.digest);
    store.save(incoming);
    await tap(tester, continueReading);
    expect(find.byType(ReadingReaderPage), findsNothing);
    expect(store.load(incoming.id)!.progress.status, ReadingStatus.unread);
    expect(store.load(incoming.id)!.progress.openedAt, 0);

    await tap(tester, tile(incoming.title));
    expect(find.byType(ReadingReaderPage), findsOneWidget);
    expect(store.load(incoming.id)!.progress.status, ReadingStatus.reading);
    await h.disposeUi(tester);
  });

  testWidgets('an open material menu cannot switch to a replacement row', (
    tester,
  ) async {
    final prior = _reading(1, 'Walk beside the river', 'river');
    final incoming = _reading(1, 'Station transfer', 'platform');
    final store = h.database.readingLibrary;
    store.save(prior);
    await h.mount(tester, const ReadingLibraryPage());
    await tap(tester, actionsFor(prior.title));
    expect(find.text('Delete'), findsOneWidget);
    await h.drive(tester, () {
      store.delete(prior.id, expectedDigest: prior.digest);
      store.save(incoming);
      h.state.updateConfig(h.state.config);
    });
    await tap(tester, find.text('Delete'));
    expect(dialog, findsNothing);
    expect(tile(incoming.title), findsOneWidget);
    expect(store.load(incoming.id)!.material.digest, incoming.digest);
    await h.disposeUi(tester);
  });

  testWidgets('ordinary restore applies the backup shown in its preview', (
    tester,
  ) async {
    final original = _reading(1, 'Station departure', 'platform');
    final substitute = _reading(2, 'Different backup', 'river');
    final local = _reading(3, 'Local notice', 'ticket');
    final readingProgress = ReadingProgress(
      status: ReadingStatus.reading,
      paragraph: 1,
      unfamiliar: [0],
    );
    late String selectedPath;
    late String replacementPath;
    await h.drive(tester, () async {
      await h.state.init();
      h.state.setUiLanguage('en');
      final store = h.database.readingLibrary;
      store.save(original, progress: readingProgress);
      h.database.setSetting('restore_trial_origin', 'selected');
      selectedPath = await h.database.createSafetyBackup(reason: 'selected');
      store.delete(original.id, expectedDigest: original.digest);
      store.save(substitute);
      h.database.setSetting('restore_trial_origin', 'other');
      replacementPath = await h.database.createSafetyBackup(reason: 'other');
      store.delete(substitute.id, expectedDigest: substitute.digest);
    });
    await h.mount(tester, const DataManagementPage(), settle: false);
    await tester.scrollUntilVisible(find.text('Restore backup'), 250);
    Future<void> eventually(bool Function() check) async {
      await tester.runAsync(() async {
        final deadline = Stopwatch()..start();
        while (!check() && deadline.elapsed < const Duration(seconds: 6)) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump(const Duration(milliseconds: 50));
        }
      });
    }

    Future<void> visible(Finder finder) async {
      await eventually(() => finder.evaluate().isNotEmpty);
      expect(finder, findsOneWidget);
    }

    Iterable<FileSystemEntity> previews() => h.temp.listSync().where(
      (entry) => entry.uri.pathSegments.any(
        (part) => part.startsWith('restore_preview_'),
      ),
    );

    Future<void> cancelPreview() async {
      await h.tap(tester, inDialog(find.text('Cancel')), settle: false);
      await eventually(() => previews().isEmpty && dialog.evaluate().isEmpty);
      expect(previews(), isEmpty);
      expect(dialog, findsNothing);
    }

    final backupPath = find.text(selectedPath);
    await visible(backupPath);
    final row = find
        .ancestor(of: backupPath, matching: find.byType(Column))
        .first;
    final restore = find.descendant(
      of: row,
      matching: find.widgetWithText(OutlinedButton, 'Restore this backup'),
    );
    await h.tap(tester, restore, settle: false);
    await visible(find.textContaining('1 reading material'));
    expect(previews(), hasLength(1));
    await cancelPreview();
    expect(h.database.getSetting('restore_trial_origin'), 'other');
    await h.tap(tester, restore, settle: false);
    await visible(find.textContaining('1 reading material'));

    final draft = ReadingDraft(targets: original.targets, topic: 'Local draft');
    await h.drive(tester, () async {
      await File(replacementPath).copy(selectedPath);
      h.database.readingLibrary.saveDraft(draft.encode());
      h.database.readingLibrary.save(local);
    });
    h.sql.dispose();
    try {
      await h.tap(
        tester,
        inDialog(find.widgetWithText(FilledButton, 'Restore')),
        settle: false,
      );
      await visible(find.text('Backup restored and app data reloaded.'));
      await eventually(() => previews().isEmpty);
    } finally {
      h.sql = sqlite3.open(h.database.dbPath);
    }
    final restored = h.database.readingLibrary;
    expect(restored.list().map((row) => row.id), [local.id, original.id]);
    expect(h.database.getSetting('restore_trial_origin'), 'selected');
    expect(
      restored.load(original.id)?.progress.encode(),
      readingProgress.encode(),
    );
    expect(restored.list(query: 'platform').single.id, original.id);
    expect(restored.load(substitute.id), isNull);
    expect(restored.draft(), draft.encode());
    expect(previews(), isEmpty);
    await h.disposeUi(tester);
  });
}
