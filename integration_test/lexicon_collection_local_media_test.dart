import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/word_detail_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/word_editor_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/wordbook_editor_page.dart';

import '../test/support/lexicon_fixture_picker.dart';
import '../test/support/lexicon_local_media_fixture.dart';
import '../test/test_support/pinned_practice_ui_harness.dart';
import 'support/learning_page_profile_support.dart';

const _nativePickers = bool.fromEnvironment('LEXICON_NATIVE_PICKERS');
const _collections = ['favorites', 'task'];

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  WidgetController.hitTestWarningShouldBeFatal = true;
  testWidgets('isolated collection and local media UI round trip', _accept);
}

Finder _key(String value) => find.byKey(ValueKey(value));

void _push(WidgetTester tester, Widget page) {
  Navigator.of(
    tester.element(_key('p4-root')),
  ).push(MaterialPageRoute<void>(builder: (_) => page));
}

Future<void> _tap(WidgetTester tester, String target) async {
  final finder = _key(target);
  await profileUntil(tester, () => finder.evaluate().isNotEmpty);
  await tester.ensureVisible(finder);
  await tester.pump(const Duration(milliseconds: 350));
  await profileUntil(tester, () => finder.hitTestable().evaluate().isNotEmpty);
  await tester.tap(finder.hitTestable());
  await tester.pump();
}

Future<void> _accept(WidgetTester tester) async {
  await AppI18nCatalog.loadFromAssets();
  FlutterSecureStorage.setMockInitialValues({});
  final platformPicker = FilePicker.platform;
  final originalNetwork = HttpOverrides.current;
  HttpOverrides.global = ProfileOfflineHttp();
  final picker = LexiconFixturePicker();
  if (!_nativePickers) FilePicker.platform = picker;
  final source = PinnedPracticeUiHarness();
  final target = PinnedPracticeUiHarness();
  await source.setUp();
  try {
    await source.state.init();
    await source.mount(tester, const Scaffold(key: ValueKey('p4-root')));
    final output = await Directory(p.join(source.temp.path, 'export')).create();
    final exports = <String, String>{};
    for (final collection in _collections) {
      final book = source.database.getSpecialWordbook(collection)!;
      for (final word in source.words) {
        source.database.upsertWord(book.id, word.toPayload());
      }
      await source.state.selectWordbook(book);
      _push(tester, WordbookEditorPage(wordbookId: book.id));
      picker.directory = output.path;
      await _tap(tester, 'lexicon-export');
      debugPrint('P4_UI export-$collection ${output.path}');
      await _tap(tester, 'lexicon-export-confirm');
      await profileUntil(
        tester,
        () => find.byType(SnackBar).evaluate().isNotEmpty,
      );
      final message =
          tester.widget<SnackBar>(find.byType(SnackBar)).content as Text;
      final folder = RegExp(
        r'lexicon-[a-f0-9-]{36}\.lexicon-export',
      ).firstMatch(message.data!)?.group(0);
      expect(folder, isNotNull, reason: message.data);
      exports[collection] = p.join(output.path, folder!);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      ScaffoldMessenger.of(tester.element(_key('p4-root'))).clearSnackBars();
    }
    await source.disposeUi(tester);
    await target.setUp();
    try {
      await target.state.init();
      await target.mount(tester, const Scaffold(key: ValueKey('p4-root')));
      for (final collection in _collections) {
        final book = target.database.getSpecialWordbook(collection)!;
        await target.state.selectWordbook(book);
        _push(tester, WordbookEditorPage(wordbookId: book.id));
        await _tap(tester, 'lexicon-collection-import');
        picker.directory = exports[collection];
        debugPrint('P4_UI import-$collection ${exports[collection]}');
        await _tap(tester, 'lexicon-collection-choose');
        await profileUntil(
          tester,
          () => _key('lexicon-collection-confirm').evaluate().isNotEmpty,
        );
        expect(target.database.getWordsLite(book.id), isEmpty);
        await _tap(tester, 'lexicon-collection-confirm');
        await profileUntil(
          tester,
          () =>
              (collection == 'favorites'
                      ? target.state.favorites
                      : target.state.taskWords)
                  .length ==
              3,
        );
        expect(
          target.database.getWordsLite(book.id).map((word) => word.entryUid),
          unorderedEquals(target.words.map((word) => word.entryUid)),
        );
        final navigator = tester.state<NavigatorState>(find.byType(Navigator));
        navigator.popUntil((route) => route.isFirst);
        await tester.pumpAndSettle();
      }
      await _editAndPlay(tester, target, picker);
    } finally {
      await target.tearDown();
    }
  } finally {
    FilePicker.platform = platformPicker;
    HttpOverrides.global = originalNetwork;
    await source.tearDown();
  }
}

Future<void> _editAndPlay(
  WidgetTester tester,
  PinnedPracticeUiHarness target,
  LexiconFixturePicker picker,
) async {
  final png = await localMediaPng(target.temp.path);
  final wav = await localMediaWave(target.temp.path);
  final summary = target.words.first;
  final book = target.database.getWordbooks().singleWhere(
    (b) => b.id == summary.wordbookId,
  );
  await target.state.selectWordbook(book);
  _push(tester, WordEditorPage(original: summary));
  await _tap(tester, 'lexicon-rich-fields');
  await tester.pumpAndSettle();
  debugPrint('P4_UI media-cancel');
  await _tap(tester, 'lexicon-add-local-media');
  await profileUntil(tester, () {
    final add = _key('lexicon-add-local-media');
    return add.evaluate().isNotEmpty &&
        tester.widget<OutlinedButton>(add).onPressed != null;
  });
  expect(_key('lexicon-package-media-open'), findsNothing);
  for (final file in [png, wav]) {
    picker.file = file;
    debugPrint('P4_UI media-${p.basename(file.path)} ${file.path}');
    await _tap(tester, 'lexicon-add-local-media');
    await profileUntil(
      tester,
      () => find.text(p.basename(file.path)).evaluate().isNotEmpty,
    );
  }
  debugPrint('P4_UI originals-offline');
  await png.delete();
  await wav.delete();
  await _tap(tester, 'lexicon-save');
  await profileUntil(tester, () => _key('p4-root').evaluate().isNotEmpty);
  expect(target.sql.select('SELECT * FROM v2_local_media'), hasLength(2));
  _push(tester, WordDetailPage(initialWord: summary));
  await _tap(tester, 'lexicon-package-media-open');
  final image = find.descendant(
    of: _key('lexicon-package-media-image'),
    matching: find.byType(RawImage),
  );
  await profileUntil(
    tester,
    () =>
        image.evaluate().isNotEmpty &&
        tester.widget<RawImage>(image).image != null,
  );
  final playback = Stopwatch()..start();
  await _tap(tester, 'lexicon-package-media-play');
  await profileUntil(
    tester,
    () => _key('lexicon-package-media-stop').evaluate().isNotEmpty,
  );
  await profileUntil(
    tester,
    () => _key('lexicon-package-media-play').evaluate().isNotEmpty,
  );
  expect(playback.elapsed, greaterThan(const Duration(seconds: 2)));
  expect(
    find.text(
      AppI18n(target.state.uiLanguage).t('lexicon.package_media.unavailable'),
    ),
    findsNothing,
  );
  await target.disposeUi(tester);
  debugPrint('P4_UI passed ${Platform.operatingSystem}');
}
