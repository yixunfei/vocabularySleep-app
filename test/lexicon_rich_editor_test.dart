import 'dart:io';
import 'dart:ui' as ui;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_value_draft_v2.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/lexicon_editor_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/lexicon_value_editor_page.dart';
import 'support/lexicon_fixture_picker.dart';
import 'support/lexicon_local_media_fixture.dart';
import 'test_support/pinned_practice_ui_harness.dart';

const fields = [
  'pronunciations',
  'examples',
  'forms',
  'relations',
  'media',
  'style',
  'extensions',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PinnedPracticeUiHarness h;
  setUpAll(AppI18nCatalog.loadFromAssets);
  tearDownAll(AppI18nCatalog.resetForTesting);
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    h = PinnedPracticeUiHarness();
    await h.setUp();
    await h.state.init();
  });
  tearDown(() => h.tearDown());
  Finder key(String name) => find.byKey(ValueKey(name));
  Future<void> tap(WidgetTester tester, String name) async {
    await tester.pumpAndSettle();
    await h.tap(tester, key(name));
  }

  Future<void> enter(WidgetTester tester, String name, String value) async {
    await tester.ensureVisible(key(name));
    await tester.pumpAndSettle();
    await tester.enterText(key(name), value);
    await tester.pumpAndSettle();
  }

  Future<void> wait(WidgetTester tester) async {
    await tester.runAsync(() async {
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      do {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump(const Duration(milliseconds: 100));
        if (DateTime.now().isAfter(deadline)) fail('Editor did not settle');
      } while (find.byType(LinearProgressIndicator).evaluate().isNotEmpty);
    });
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> launch(
    WidgetTester tester,
    Widget page, {
    ValueChanged<LexiconValueSlot?>? result,
    double scale = 1,
  }) async {
    await h.mount(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            key: const ValueKey('open'),
            onPressed: () async {
              final value = await Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => page),
              );
              result?.call(value as LexiconValueSlot?);
            },
            child: const Text('Open'),
          ),
        ),
      ),
      textScale: scale,
    );
    await h.tap(tester, key('open'), settle: false);
    await wait(tester);
  }

  Future<void> seed() async {
    final draft = await h.state.loadLexiconEditDraft(h.words.first);
    await h.state.saveLexiconEditDraft(draft, [
      ...draft.operations,
      for (final field in fields)
        LexiconOverlayOp.set(
          [field],
          {
            'value': 'before',
            'retain': [
              null,
              false,
              0,
              9007199254740993,
              {'spaced': '  text  '},
            ],
          },
        ),
    ], eventId: 'rich-field-seed');
  }

  Future<void> openField(WidgetTester tester, String field) async {
    if (key('lexicon-rich-$field').evaluate().isEmpty) {
      await tap(tester, 'lexicon-rich-fields');
    }
    await tap(tester, 'lexicon-rich-$field');
  }

  Future<void> saveEntry(WidgetTester tester) async {
    await h.tap(tester, key('lexicon-save'), settle: false);
    await wait(tester);
  }

  Future<void> chooseType(
    WidgetTester tester,
    LexiconValueKind kind, {
    bool confirm = true,
  }) async {
    final dropdown = find
        .byType(DropdownButtonFormField<LexiconValueKind>)
        .first;
    await tester.ensureVisible(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    final text = AppI18n(h.state.uiLanguage).t(
      'lexicon.value.type.${kind == LexiconValueKind.nullValue ? 'null' : kind.name}',
    );
    await tester.tap(find.text(text).last);
    await tester.pumpAndSettle();
    if (key('lexicon-value-confirm').evaluate().isNotEmpty) {
      if (confirm) {
        await tap(tester, 'lexicon-value-confirm');
      } else {
        await tester.tap(
          find.text(AppI18n(h.state.uiLanguage).t('cancel')).last,
        );
        await tester.pumpAndSettle();
      }
    }
  }

  testWidgets(
    'local media picker cancels, rejects corrupt bytes, and replaces a draft',
    (tester) async {
      FilePicker? original;
      try {
        original = FilePicker.platform;
      } on Error {
        // The platform picker is absent in widget tests.
      }
      final picker = LexiconFixturePicker();
      FilePicker.platform = picker;
      if (original != null) addTearDown(() => FilePicker.platform = original!);
      await launch(tester, LexiconEditorPage(original: h.words.first));
      await tap(tester, 'lexicon-rich-fields');
      Future<void> choose(String button) async {
        await h.tap(tester, key(button), settle: false);
        await tester.runAsync(() async {
          final add = key('lexicon-add-local-media');
          final deadline = DateTime.now().add(const Duration(seconds: 15));
          do {
            if (DateTime.now().isAfter(deadline)) {
              fail('Media picker did not settle');
            }
            await Future<void>.delayed(const Duration(milliseconds: 20));
            await tester.pump();
          } while (add.evaluate().isEmpty ||
              tester.widget<OutlinedButton>(add).onPressed == null);
        });
        await tester.pumpAndSettle();
      }

      await choose('lexicon-add-local-media');
      expect(key('lexicon-package-media-open'), findsNothing);
      picker.file = await tester.runAsync(
        () => File('${h.temp.path}/broken.wav').writeAsString('wrong'),
      );
      await choose('lexicon-add-local-media');
      expect(
        find.text(AppI18n(h.state.uiLanguage).t('lexicon.local_media.failed')),
        findsOneWidget,
      );
      picker.file = await tester.runAsync(() => localMediaWave(h.temp.path));
      await choose('lexicon-add-local-media');
      expect(find.text('sample.wav'), findsOneWidget);
      picker.file = await tester.runAsync(() => localMediaPng(h.temp.path));
      await choose('lexicon-replace-local-media-0');
      expect(find.text('sample.wav'), findsNothing);
      expect(find.text('sample.png'), findsOneWidget);
      await saveEntry(tester);
      expect(
        h.sql
            .select('SELECT mime_type FROM v2_local_media')
            .map((row) => row['mime_type']),
        ['image/png'],
      );
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'all seven rich roots persist nested content without losing identity or unknown values',
    (tester) async {
      await tester.runAsync(seed);
      final before = await tester.runAsync(
        () => h.state.loadLexiconEditDraft(h.words.first),
      );
      await launch(tester, LexiconEditorPage(original: h.words.first));
      for (final field in fields) {
        await openField(tester, field);
        await tap(tester, 'lexicon-value-child-value');
        await enter(tester, 'lexicon-value-scalar', 'after $field');
        await tap(tester, 'lexicon-value-apply');
        await tap(tester, 'lexicon-value-apply');
      }
      expect(
        (await tester.runAsync(
          () => h.state.loadLexiconEditDraft(h.words.first),
        ))!.overlayVersion,
        before!.overlayVersion,
      );
      await saveEntry(tester);
      final after = (await tester.runAsync(
        () => h.state.loadLexiconEditDraft(h.words.first),
      ))!;
      expect(after.current.entryId, before.current.entryId);
      for (final field in fields) {
        expect((after.current.data[field] as Map)['value'], 'after $field');
        expect(
          (after.current.data[field] as Map)['retain'],
          (before.current.data[field] as Map)['retain'],
        );
      }
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'root removal differs from explicit null and frozen retry applies exactly once',
    (tester) async {
      await tester.runAsync(seed);
      await launch(tester, LexiconEditorPage(original: h.words.first));
      await openField(tester, 'media');
      await chooseType(tester, LexiconValueKind.missing);
      await tap(tester, 'lexicon-value-apply');
      await openField(tester, 'style');
      await chooseType(tester, LexiconValueKind.nullValue);
      await tap(tester, 'lexicon-value-apply');
      h.repository.loseEditReply = true;
      await saveEntry(tester);
      expect(key('lexicon-edit-error'), findsOneWidget);
      expect(tester.widget<ListTile>(key('lexicon-rich-media')).enabled, false);
      final saved = (await tester.runAsync(
        () => h.state.loadLexiconEditDraft(h.words.first),
      ))!;
      expect(saved.current.data.containsKey('media'), false);
      expect(saved.current.data.containsKey('style'), true);
      expect(saved.current.data['style'], null);
      await saveEntry(tester);
      expect(
        (await tester.runAsync(
          () => h.state.loadLexiconEditDraft(h.words.first),
        ))!.overlayVersion,
        saved.overlayVersion,
      );
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'sense and gloss extras edit independently and reject protected names',
    (tester) async {
      await launch(tester, LexiconEditorPage(original: h.words.first));
      await tap(tester, 'lexicon-sense-extra-0');
      await chooseType(tester, LexiconValueKind.object);
      await tap(tester, 'lexicon-value-add');
      await enter(tester, 'lexicon-value-key', 'note');
      await tap(tester, 'lexicon-value-key-apply');
      await tap(tester, 'lexicon-value-child-note');
      await enter(tester, 'lexicon-value-scalar', 'sense note');
      await tap(tester, 'lexicon-value-apply');
      await tap(tester, 'lexicon-value-apply');
      await tap(tester, 'lexicon-gloss-extra-0-0');
      await tap(tester, 'lexicon-value-add');
      await enter(tester, 'lexicon-value-key', 'language');
      await tap(tester, 'lexicon-value-key-apply');
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        tester
            .widget<TextField>(key('lexicon-value-key'))
            .decoration!
            .errorText,
        isNotNull,
      );
      await enter(tester, 'lexicon-value-key', 'source');
      await tap(tester, 'lexicon-value-key-apply');
      await tap(tester, 'lexicon-value-child-source');
      await enter(tester, 'lexicon-value-scalar', 'personal');
      await tap(tester, 'lexicon-value-apply');
      await tap(tester, 'lexicon-value-apply');
      await saveEntry(tester);
      final draft = (await tester.runAsync(
        () => h.state.loadLexiconEditDraft(h.words.first),
      ))!;
      final sense = draft.current.senses.single! as Map;
      expect(sense['extensions'], {'note': 'sense note'});
      expect((sense['glosses'] as List).single['source'], 'personal');
      expect(draft.current.glossesFor('zh'), ['first']);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'cancelled type change and invalid number retain original draft; discard returns no value',
    (tester) async {
      LexiconValueSlot? result;
      await launch(
        tester,
        LexiconValueEditorPage(
          title: 'Number',
          initial: LexiconValueSlot(true, 12),
        ),
        result: (v) => result = v,
      );
      await chooseType(tester, LexiconValueKind.text, confirm: false);
      expect(
        tester
            .widget<DropdownButtonFormField<LexiconValueKind>>(
              find.byType(DropdownButtonFormField<LexiconValueKind>),
            )
            .initialValue,
        LexiconValueKind.number,
      );
      await enter(tester, 'lexicon-value-scalar', '1e999');
      await tap(tester, 'lexicon-value-apply');
      expect(key('lexicon-value-error'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(tester, 'lexicon-value-confirm');
      expect(result, isNull);
      expect(find.byType(LexiconValueEditorPage), findsNothing);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'paged lists reorder across boundaries and delete only the reviewed item',
    (tester) async {
      LexiconValueSlot? result;
      await launch(
        tester,
        LexiconValueEditorPage(
          title: 'List',
          initial: LexiconValueSlot(true, List.generate(21, (i) => i)),
        ),
        result: (v) => result = v,
      );
      expect(key('lexicon-value-child-20'), findsNothing);
      await tap(tester, 'lexicon-value-next');
      expect(key('lexicon-value-child-20'), findsOneWidget);
      await tap(tester, 'lexicon-value-up-20');
      await tap(tester, 'lexicon-value-remove-20');
      await tap(tester, 'lexicon-value-confirm');
      await tap(tester, 'lexicon-value-apply');
      expect(result!.value, [...List.generate(19, (i) => i), 20]);
      await h.disposeUi(tester);
    },
  );

  testWidgets('rename rejects collisions and preserves the edited boolean', (
    tester,
  ) async {
    LexiconValueSlot? result;
    await launch(
      tester,
      LexiconValueEditorPage(
        title: 'Object',
        initial: LexiconValueSlot(true, {'flag': false, 'keep': 0}),
      ),
      result: (v) => result = v,
    );
    await tap(tester, 'lexicon-value-rename-flag');
    await enter(tester, 'lexicon-value-key', 'keep');
    await tap(tester, 'lexicon-value-key-apply');
    expect(
      tester.widget<TextField>(key('lexicon-value-key')).decoration!.errorText,
      isNotNull,
    );
    await enter(tester, 'lexicon-value-key', 'renamed');
    await tap(tester, 'lexicon-value-key-apply');
    await tap(tester, 'lexicon-value-child-renamed');
    await tap(tester, 'lexicon-value-boolean');
    await tap(tester, 'lexicon-value-apply');
    await tap(tester, 'lexicon-value-apply');
    expect(result!.value, {'renamed': true, 'keep': 0});
    await h.disposeUi(tester);
  });

  testWidgets('discarding a parent also discards an applied nested draft', (
    tester,
  ) async {
    LexiconValueSlot? result;
    final original = LexiconValueSlot(true, {'text': 'original'});
    await launch(
      tester,
      LexiconValueEditorPage(title: 'Object', initial: original),
      result: (v) => result = v,
    );
    await tap(tester, 'lexicon-value-child-text');
    await enter(tester, 'lexicon-value-scalar', 'changed');
    await tap(tester, 'lexicon-value-apply');
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(tester, 'lexicon-value-confirm');
    expect(result, isNull);
    expect(original.value, {'text': 'original'});
    expect(find.byType(LexiconValueEditorPage), findsNothing);
    await h.disposeUi(tester);
  });

  for (final locale in ['zh', 'en', 'ja', 'de', 'fr', 'es', 'ru']) {
    testWidgets('$locale structure controls fit narrow large text', (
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
      await launch(
        tester,
        LexiconValueEditorPage(
          title: AppI18n(locale).t('lexicon.rich.examples'),
          initial: LexiconValueSlot(true, {
            'sentence': 'A short example',
            'translations': {'de': 'Ein Beispiel'},
            'enabled': false,
          }),
        ),
        scale: 1.4,
      );
      expect(
        tester.getSize(key('lexicon-value-apply')).height,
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
              'build/lexicon-rich-$locale.png',
            ).writeAsBytes(data!.buffer.asUint8List());
          } finally {
            image.dispose();
          }
        });
      }
      await tap(tester, 'lexicon-value-add');
      await enter(tester, 'lexicon-value-key', 'sentence');
      await tap(tester, 'lexicon-value-key-apply');
      expect(
        tester
            .widget<TextField>(key('lexicon-value-key'))
            .decoration!
            .errorText,
        isNotNull,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.text(AppI18n(locale).t('cancel')).last);
      await tester.pumpAndSettle();
      await h.disposeUi(tester);
    });
  }
}
