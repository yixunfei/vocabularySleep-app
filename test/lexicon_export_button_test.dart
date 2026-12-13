import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/wordbook_editor_page.dart';
import 'test_support/pinned_practice_ui_harness.dart';

class _DirectoryPicker extends FilePicker {
  String? destination;
  int calls = 0;
  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    bool lockParentWindow = false,
    String? initialDirectory,
  }) async {
    calls++;
    return destination;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PinnedPracticeUiHarness h;
  late Directory output;
  late _DirectoryPicker picker;
  FilePicker? previous;
  setUpAll(() async {
    try {
      previous = FilePicker.platform;
    } catch (_) {
      /* Not registered in widget tests. */
    }
    await AppI18nCatalog.loadFromAssets();
  });
  tearDownAll(() {
    if (previous != null) FilePicker.platform = previous!;
    AppI18nCatalog.resetForTesting();
  });
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    h = PinnedPracticeUiHarness();
    await h.setUp();
    await h.state.init();
    await h.state.selectWordbook(
      h.database.getWordbooks().firstWhere(
        (b) => b.id == h.words.first.wordbookId,
      ),
    );
    output = await Directory(p.join(h.temp.path, 'export')).create();
    picker = _DirectoryPicker()..destination = output.path;
    FilePicker.platform = picker;
  });
  tearDown(() => h.tearDown());
  Finder key(String value) => find.byKey(ValueKey(value));
  Future<void> start(WidgetTester tester) async {
    await h.tap(tester, key('lexicon-export'), settle: false);
    await tester.pump(const Duration(milliseconds: 350));
    expect(
      find.text(AppI18n(h.state.uiLanguage).t('lexicon.export.scope')),
      findsOneWidget,
    );
    await h.tap(tester, key('lexicon-export-confirm'), settle: false);
  }

  Future<void> wait(WidgetTester tester) async {
    await tester.runAsync(() async {
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      do {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump(const Duration(milliseconds: 100));
        if (DateTime.now().isAfter(deadline)) fail('Export UI did not settle');
      } while (key('lexicon-export-loading').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
    });
    expect(tester.takeException(), isNull);
  }

  testWidgets('real book management action writes full content at 375dp', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await h.mount(
      tester,
      WordbookEditorPage(wordbookId: h.words.first.wordbookId),
    );
    await start(tester);
    await wait(tester);
    expect(picker.calls, 1);
    final files = output.listSync().whereType<Directory>().toList();
    expect(files, hasLength(1));
    final rows = await tester.runAsync(
      () => File(p.join(files.single.path, 'items.jsonl')).readAsLines(),
    );
    expect(rows, hasLength(3));
    expect((jsonDecode(rows!.first) as Map)['entry']['lemma'], 'alpha');
    expect(find.byType(SnackBar), findsOneWidget);
    await h.disposeUi(tester);
  });

  testWidgets(
    'directory cancellation produces no export and allows another attempt',
    (tester) async {
      picker.destination = null;
      await h.mount(
        tester,
        WordbookEditorPage(wordbookId: h.words.first.wordbookId),
      );
      await start(tester);
      await wait(tester);
      expect(output.listSync(), isEmpty);
      expect(key('lexicon-export'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'failed destination shows failure and retry publishes one complete artifact',
    (tester) async {
      picker.destination = p.join(output.path, 'missing');
      await h.mount(
        tester,
        WordbookEditorPage(wordbookId: h.words.first.wordbookId),
      );
      await start(tester);
      await wait(tester);
      expect(
        find.text(AppI18n(h.state.uiLanguage).t('lexicon.export.failed')),
        findsOneWidget,
      );
      expect(output.listSync(), isEmpty);
      picker.destination = output.path;
      await start(tester);
      await wait(tester);
      expect(output.listSync(), hasLength(1));
      expect(picker.calls, 2);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'reference collection management exports full source identities',
    (tester) async {
      final book = h.database.getSpecialWordbook('task')!;
      for (final word in h.words) {
        h.database.upsertWord(book.id, word.toPayload());
      }
      await h.mount(tester, WordbookEditorPage(wordbookId: book.id));
      await start(tester);
      await wait(tester);
      final directory = output.listSync().whereType<Directory>().single;
      final records = await tester.runAsync(
        () => File(p.join(directory.path, 'items.jsonl')).readAsLines(),
      );
      expect(
        records!.map((line) => (jsonDecode(line) as Map)['study']['study_id']),
        h.words.map((w) => w.entryUid),
      );
      expect(File(p.join(directory.path, 'packages.jsonl')).existsSync(), true);
      expect(picker.calls, 1);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'mixed copied collection explains required reconciliation without publishing',
    (tester) async {
      final book = h.database.getSpecialWordbook('task')!;
      h.database.upsertWord(book.id, h.words.first.toPayload());
      h.database.upsertWord(
        book.id,
        const WordEntryPayload(word: 'legacy', fields: []),
      );
      await h.mount(tester, WordbookEditorPage(wordbookId: book.id));
      await start(tester);
      await wait(tester);
      expect(
        find.text(
          AppI18n(h.state.uiLanguage).t('lexicon.export.reconcile_required'),
        ),
        findsOneWidget,
      );
      expect(output.listSync(), isEmpty);
      await h.disposeUi(tester);
    },
  );

  for (final locale in ['zh', 'en', 'ja', 'de', 'fr', 'es', 'ru']) {
    testWidgets('$locale collection export scope fits 375dp enlarged text', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      h.state.setUiLanguage(locale);
      if (locale == 'en' || locale == 'de') {
        await tester.runAsync(h.loadPreviewFont);
      }
      final book = h.database.getSpecialWordbook('favorites')!;
      await h.mount(
        tester,
        WordbookEditorPage(wordbookId: book.id),
        textScale: 1.4,
      );
      await h.tap(tester, key('lexicon-export'), settle: false);
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        find.text(AppI18n(locale).t('lexicon.export.scope')),
        findsOneWidget,
      );
      expect(
        tester.getSize(key('lexicon-export-confirm')).height,
        greaterThanOrEqualTo(48),
      );
      if (locale == 'en' || locale == 'de') {
        await tester.runAsync(() async {
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(const ValueKey('practice-recovery-capture')),
          );
          final image = await boundary.toImage(pixelRatio: 1.5);
          try {
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            await File(
              'build/lexicon-collection-$locale.png',
            ).writeAsBytes(data!.buffer.asUint8List());
          } finally {
            image.dispose();
          }
        });
      }
      await h.tap(tester, key('lexicon-export-confirm'), settle: false);
      await wait(tester);
      expect(output.listSync(), hasLength(1));
      await h.disposeUi(tester);
    });
  }
}
