import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/models/reading_draft.dart';
import 'package:vocabulary_sleep_app/src/models/reading_material.dart';
import 'package:vocabulary_sleep_app/src/models/reading_progress.dart';
import 'package:vocabulary_sleep_app/src/models/study_sense_snapshot.dart';
import 'package:vocabulary_sleep_app/src/repositories/reading_library_store.dart';
import 'package:vocabulary_sleep_app/src/services/learning/reading_archive.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/data_management_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_archive_page.dart';

import 'test_support/practice_recovery_harness.dart';

class _ArchivePicker extends FilePicker {
  Uint8List? input;
  Uint8List? exported;

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    expect(fileName, 'reading-materials.json');
    expect(type, FileType.custom);
    expect(allowedExtensions, ['json']);
    exported = bytes;
    return fileName;
  }

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    expect(type, FileType.custom);
    expect(allowedExtensions, ['json']);
    expect(withReadStream, isTrue);
    expect(withData, isFalse);
    expect(allowMultiple, isFalse);
    final bytes = input;
    if (bytes == null) return null;
    final middle = bytes.length ~/ 2;
    return FilePickerResult([
      PlatformFile(
        name: 'reading-materials.json',
        size: bytes.length,
        readStream: Stream.fromIterable([
          bytes.sublist(0, middle),
          bytes.sublist(middle),
        ]),
      ),
    ]);
  }
}

ReadingMaterial _reading(int index, String word, String body) =>
    ReadingMaterial(
      id: '2c8d16d4-7e2f-421c-944e-${index.toString().padLeft(12, '0')}',
      createdAt: DateTime.utc(2026, 12, index),
      source: ReadingMaterialSource.template,
      title: body,
      language: 'en',
      targets: [
        StudySenseSnapshot(
          wordbookId: 12,
          identity: 'fixture:12:$word',
          senseIndex: 0,
          word: word,
          meaning: '$word gloss',
          sourceName: 'Station words',
          language: 'en',
        ),
      ],
      paragraphs: [
        ReadingParagraph([ReadingSpan(body)]),
        ReadingParagraph([ReadingSpan(word, target: 0)], translation: '站台'),
      ],
      questions: const [ReadingQuestion('Which word?', 'See paragraph 2.', 1)],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PracticeRecoveryHarness h;
  late _ArchivePicker picker;
  FilePicker? previousPicker;
  setUpAll(() async {
    try {
      previousPicker = FilePicker.platform;
    } catch (_) {
      // The widget harness has no registered desktop file picker.
    }
    await AppI18nCatalog.loadFromAssets();
  });
  tearDownAll(() {
    if (previousPicker case final previous?) FilePicker.platform = previous;
    AppI18nCatalog.resetForTesting();
  });
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    h = PracticeRecoveryHarness();
    await h.setUp();
    picker = _ArchivePicker();
    FilePicker.platform = picker;
  });
  tearDown(() => h.tearDown());

  final archive = find.text('Import and export reading materials');
  final choose = find.text('Choose a reading materials file');
  final confirm = find.text('Confirm merge');
  final failed = find.text('The action could not be completed. Try again.');

  Future<void> open(WidgetTester tester) async {
    await tester.runAsync(() async {
      await h.state.init();
      h.state.setUiLanguage('en');
    });
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await h.mount(
      tester,
      const DataManagementPage(),
      textScale: 1.4,
      settle: false,
    );
    await tester.scrollUntilVisible(archive, 230);
    await h.tap(tester, archive);
    expect(find.byType(ReadingArchivePage), findsOneWidget);
    expect(tester.takeException(), isNull);
  }

  testWidgets('exports saved progress and keeps preview when picking cancels', (
    tester,
  ) async {
    await open(tester);
    final store = h.database.readingLibrary;
    final source = _reading(1, 'platform', 'Station notice');
    final progress = ReadingProgress(
      status: ReadingStatus.reading,
      paragraph: 1,
      openedAt: 100,
      unfamiliar: [0],
      answers: [0],
      translations: [1],
    );
    store.save(source, progress: progress);
    store.rename(source.id, 'Local title', expectedDigest: source.digest);
    store.saveDraft(ReadingDraft(targets: source.targets).encode());

    await h.tap(tester, find.text('Export saved materials and progress'));
    expect(find.text('Reading materials exported.'), findsOneWidget);
    final bytes = picker.exported!;
    final manifest = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    expect(manifest.keys, unorderedEquals(['format', 'version', 'materials']));
    final exported = (await ReadingArchive.previewStream(
      Stream.value(bytes),
    ))!.single;
    expect(exported.title, 'Local title');
    expect(exported.material.encode(), source.encode());
    expect(exported.progress.encode(), progress.encode());

    picker.input = bytes;
    await h.tap(tester, choose);
    final preview = find.textContaining('The file contains 1 materials.');
    expect(preview, findsOneWidget);
    expect(confirm, findsOneWidget);
    picker.input = null;
    await h.tap(tester, choose);
    expect(preview, findsOneWidget);
    expect(confirm, findsOneWidget);
    await h.tap(tester, confirm);
    expect(store.list().single.id, source.id);
    expect(store.load(source.id)!.progress.encode(), progress.encode());

    picker.input = bytes;
    await h.tap(tester, choose);
    manifest['version'] = 2;
    picker.input = Uint8List.fromList(utf8.encode(jsonEncode(manifest)));
    await h.tap(tester, choose);
    expect(confirm, findsNothing);
    expect(find.text('This reading file version was skipped.'), findsOneWidget);
    expect(store.list().single.id, source.id);
    await h.disposeUi(tester);
  });

  testWidgets('corrupt archives and failed partial writes never change data', (
    tester,
  ) async {
    await open(tester);
    await tester.runAsync(h.seed);
    final store = h.database.readingLibrary;
    final current = _reading(1, 'platform', 'Local timetable');
    final conflicting = _reading(1, 'platform', 'Imported timetable');
    final second = _reading(2, 'delay', 'Late train notice');
    final progress = ReadingProgress(
      status: ReadingStatus.finished,
      paragraph: 1,
      openedAt: 200,
      unfamiliar: [0],
      answers: [0],
      translations: [1],
    );
    store.save(current);
    store.saveDraft(ReadingDraft(targets: current.targets).encode());
    final receipts = h.sql.select('SELECT * FROM practice_answer_receipts');
    final events = h.sql.select('SELECT * FROM word_memory_events');
    expect(receipts, hasLength(1));
    expect(events, hasLength(1));
    final draft = store.draft();
    String digest() =>
        ReadingArchive.digest(store.readAll(maxBytes: ReadingArchive.maxBytes));
    final before = digest();
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    ReadingLibraryStore.createSchema(db);
    final incoming = ReadingLibraryStore(db)
      ..save(conflicting, progress: progress)
      ..save(second);
    final bytes = ReadingArchive.encode(incoming);
    final corrupt = jsonDecode(utf8.decode(bytes)) as Map;
    ((corrupt['materials'] as List).last['progress'] as Map)['paragraph'] = 99;

    picker.input = bytes;
    await h.tap(tester, choose);
    expect(confirm, findsOneWidget);
    expect(digest(), before);
    picker.input = Uint8List.fromList(utf8.encode(jsonEncode(corrupt)));
    await h.tap(tester, choose);
    expect(failed, findsOneWidget);
    expect(confirm, findsNothing);
    expect(digest(), before);

    picker.input = bytes;
    await h.tap(tester, choose);
    final indexTable = ReadingLibraryStore.indexTable;
    h.sql.execute('''
      CREATE TRIGGER reject_archive_index BEFORE INSERT ON $indexTable
      WHEN NEW.word = 'delay'
        AND EXISTS (SELECT 1 FROM $indexTable
                    WHERE word = 'platform' AND material_id != '${current.id}')
      BEGIN SELECT RAISE(ABORT, 'injected reading index write failure'); END
    ''');
    await h.tap(tester, confirm);
    expect(failed, findsOneWidget);
    expect(confirm, findsOneWidget);
    expect(digest(), before);
    expect(h.sql.select('SELECT * FROM $indexTable'), hasLength(1));

    h.sql.execute('DROP TRIGGER reject_archive_index');
    await h.tap(tester, confirm);
    expect(find.text('Reading materials merged.'), findsOneWidget);
    expect(confirm, findsNothing);
    expect(store.load(current.id)!.material.encode(), current.encode());
    final copied = store.list(status: ReadingStatus.finished).single;
    expect(copied.id, isNot(current.id));
    expect(store.load(copied.id)!.progress.encode(), progress.encode());
    expect(
      store.load(copied.id)!.material.withId(current.id).encode(),
      conflicting.encode(),
    );
    expect(store.list(query: 'delay').single.id, second.id);
    final merged = digest();
    await h.tap(tester, choose);
    await h.tap(tester, confirm);
    expect(digest(), merged);
    expect(store.draft(), draft);
    expect(h.sql.select('SELECT * FROM practice_answer_receipts'), receipts);
    expect(h.sql.select('SELECT * FROM word_memory_events'), events);
    expect(tester.takeException(), isNull);
    await h.disposeUi(tester);
  });
}
