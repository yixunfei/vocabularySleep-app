import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/lexicon_book_update_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/lexicon_editor_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/wordbook_editor_page.dart';

import 'support/lexicon_update_fixture.dart';
import 'test_support/pinned_practice_ui_harness.dart';

class _UpdatePicker extends FilePicker {
  String? directory;
  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    bool lockParentWindow = false,
    String? initialDirectory,
  }) async => directory;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PinnedPracticeUiHarness h;
  late _UpdatePicker picker;
  FilePicker? previous;
  setUpAll(() async {
    try {
      previous = FilePicker.platform;
    } catch (_) {
      /* No native picker. */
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
    final f = await createLexiconUpdateFixture(
      p.join(h.temp.path, 'updated'),
      h.fixture,
      [1, 4],
      lemma: 'new source',
    );
    picker = _UpdatePicker()..directory = f.root.path;
    FilePicker.platform = picker;
  });
  tearDown(() async {
    final gate = h.repository.updatePreviewGate;
    if (gate != null && !gate.isCompleted) gate.complete();
    await h.tearDown();
  });
  Finder key(String value) => find.byKey(ValueKey(value));
  int book() => h.words.first.wordbookId;
  Future<void> wait(WidgetTester tester, {bool Function()? until}) async {
    await tester.runAsync(() async {
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      do {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump(const Duration(milliseconds: 100));
        if (DateTime.now().isAfter(deadline)) fail('Update UI did not settle');
      } while (until != null
          ? !until()
          : find.byType(LinearProgressIndicator).evaluate().isNotEmpty);
    });
    if (until == null) await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await h.mount(tester, WordbookEditorPage(wordbookId: book()));
    await h.tap(tester, key('lexicon-update'));
    expect(find.byType(LexiconBookUpdatePage), findsOneWidget);
  }

  Future<void> choose(WidgetTester tester) async {
    await h.tap(tester, key('lexicon-update-choose'), settle: false);
    await wait(tester);
  }

  Future<void> apply(WidgetTester tester) async {
    await h.tap(tester, key('lexicon-update-apply'), settle: false);
    await wait(tester);
  }

  testWidgets(
    '375dp management preview updates frozen package and resolves real conflict',
    (tester) async {
      await open(tester);
      await choose(tester);
      expect(h.catalog.bookGeneration(book()), 1);
      expect(tester.widget<Text>(key('lexicon.update.conflicts')).data, '1');
      // The original source is no longer valid after review; confirmation still
      // applies the reviewed immutable copy rather than reopening this source.
      await tester.runAsync(
        () => File(
          p.join(picker.directory!, 'manifest.json'),
        ).writeAsString('{}'),
      );
      await apply(tester);
      expect(key('lexicon-update-done'), findsOneWidget);
      expect(h.catalog.bookGeneration(book()), 2);
      await h.tap(tester, key('lexicon-update-done'));
      expect(find.byType(LexiconBookUpdatePage), findsNothing);
      final tile = find
          .ancestor(of: find.text('alpha'), matching: find.byType(ListTile))
          .first;
      await h.tap(
        tester,
        find
            .descendant(
              of: tile,
              matching: find.byWidgetPredicate((w) => w is PopupMenuButton),
            )
            .first,
      );
      await h.tap(
        tester,
        find.text(AppI18n(h.state.uiLanguage).t('edit')).last,
        settle: false,
      );
      await wait(tester);
      expect(find.byType(LexiconEditorPage), findsOneWidget);
      expect(tester.widget<TextField>(key('lexicon-lemma')).enabled, isFalse);
      await tester.tap(find.byType(ExpansionTile).first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(key('lexicon-conflict-choice-0'));
      await tester.pumpAndSettle();
      await tester.tap(key('lexicon-conflict-choice-0'));
      await tester.pumpAndSettle();
      await tester.tap(
        find
            .text(AppI18n(h.state.uiLanguage).t('lexicon.editor.use_source'))
            .last,
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(key('lexicon-accept-conflicts'));
      await tester.pumpAndSettle();
      await tester.tap(key('lexicon-accept-conflicts'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(key('lexicon-lemma')).controller!.text,
        'new source',
      );
      await h.tap(tester, key('lexicon-save'), settle: false);
      await wait(tester);
      final draft = await tester.runAsync(
        () => h.state.loadLexiconEditDraft(h.words.first),
      );
      expect(draft!.conflicts, isEmpty);
      expect(draft.current.lemma, 'new source');
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'cancel and invalid package never activate; valid reselection recovers',
    (tester) async {
      await open(tester);
      final valid = picker.directory;
      picker.directory = null;
      await choose(tester);
      expect(key('lexicon-update-summary'), findsNothing);
      picker.directory = h.temp.path;
      await choose(tester);
      expect(key('lexicon-update-error'), findsOneWidget);
      expect(key('lexicon-update-apply'), findsNothing);
      picker.directory = valid;
      await choose(tester);
      expect(key('lexicon-update-error'), findsNothing);
      picker.directory = null;
      await choose(tester);
      expect(key('lexicon-update-summary'), findsOneWidget);
      expect(h.catalog.bookGeneration(book()), 1);
      await h.disposeUi(tester);
    },
  );

  testWidgets('lost confirmation retries original request exactly once', (
    tester,
  ) async {
    await open(tester);
    await choose(tester);
    h.repository.loseUpdateReply = true;
    await apply(tester);
    expect(key('lexicon-update-error'), findsOneWidget);
    expect(h.catalog.bookGeneration(book()), 2);
    await apply(tester);
    expect(key('lexicon-update-done'), findsOneWidget);
    expect(h.repository.updateRequests, hasLength(2));
    expect(h.repository.updateRequests.toSet(), hasLength(1));
    expect(h.sql.select('SELECT * FROM v2_app_updates'), hasLength(1));
    expect(h.catalog.bookGeneration(book()), 2);
    await h.disposeUi(tester);
  });

  testWidgets('stale preview requires new review and request', (tester) async {
    await open(tester);
    await choose(tester);
    await tester.runAsync(
      () => h.state.updateLexiconBook(
        h.fixture.root.path,
        wordbookId: book(),
        expectedGeneration: 1,
        requestId: const Uuid().v4(),
      ),
    );
    await apply(tester);
    expect(key('lexicon-update-error'), findsOneWidget);
    expect(h.catalog.bookGeneration(book()), 2);
    await choose(tester);
    await apply(tester);
    expect(key('lexicon-update-done'), findsOneWidget);
    expect(h.catalog.bookGeneration(book()), 3);
    expect(h.repository.updateRequests.toSet(), hasLength(3));
    await h.disposeUi(tester);
  });

  testWidgets('leaving during preview never activates its completed package', (
    tester,
  ) async {
    await open(tester);
    final gate = Completer<void>();
    h.repository.updatePreviewGate = gate;
    await h.tap(tester, key('lexicon-update-choose'), settle: false);
    await wait(tester, until: () => h.repository.updatePreviews.isNotEmpty);
    await tester.tap(find.byType(BackButton));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(LexiconBookUpdatePage), findsNothing);
    gate.complete();
    await wait(tester);
    expect(h.catalog.bookGeneration(book()), 1);
    expect(h.repository.updateRequests, isEmpty);
    await h.disposeUi(tester);
  });

  testWidgets('submission prevents route exit until confirmation settles', (
    tester,
  ) async {
    await open(tester);
    await choose(tester);
    final gate = Completer<void>();
    h.repository.updateGate = gate;
    // Do not use h.tap here: it deliberately waits for the submission barrier.
    await tester.runAsync(() => tester.tap(key('lexicon-update-apply')));
    await wait(tester, until: () => h.repository.updateRequests.isNotEmpty);
    await tester.tap(find.byType(BackButton));
    await tester.pump();
    expect(find.byType(LexiconBookUpdatePage), findsOneWidget);
    gate.complete();
    await wait(tester);
    expect(key('lexicon-update-done'), findsOneWidget);
    await h.disposeUi(tester);
  });

  for (final locale in ['zh', 'en', 'ja', 'de', 'fr', 'es', 'ru']) {
    testWidgets('$locale preview and failure fit 375dp at enlarged text', (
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
      await h.mount(
        tester,
        LexiconBookUpdatePage(wordbookId: book()),
        textScale: 1.4,
      );
      await choose(tester);
      expect(
        tester.getSize(key('lexicon-update-apply')).height,
        greaterThanOrEqualTo(48),
      );
      if (locale == 'en' || locale == 'de') {
        await tester.runAsync(() async {
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            key('practice-recovery-capture'),
          );
          final picture = await boundary.toImage(pixelRatio: 1.5);
          try {
            final bytes = await picture.toByteData(
              format: ui.ImageByteFormat.png,
            );
            await File(
              'build/lexicon-update-$locale.png',
            ).writeAsBytes(bytes!.buffer.asUint8List());
          } finally {
            picture.dispose();
          }
        });
      }
      h.repository.loseUpdateReply = true;
      await apply(tester);
      expect(key('lexicon-update-error'), findsOneWidget);
      expect(
        tester.getRect(key('lexicon-update-apply')).bottom,
        lessThanOrEqualTo(812),
      );
      expect(tester.takeException(), isNull);
      await apply(tester);
      expect(key('lexicon-update-done'), findsOneWidget);
      await h.disposeUi(tester);
    });
  }

  testWidgets('reference collections have no package update action', (
    tester,
  ) async {
    final collection = h.database.getSpecialWordbook('favorites')!;
    await h.mount(tester, WordbookEditorPage(wordbookId: collection.id));
    expect(key('lexicon-update'), findsNothing);
    await h.disposeUi(tester);
  });
}
