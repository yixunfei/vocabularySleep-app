import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_package_manifest_v2.dart';
import 'package:vocabulary_sleep_app/src/models/word_memory_progress.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_local_directory_v2.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/lexicon_book_update_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/lexicon_local_directory_page.dart';

import 'support/lexicon_package_fixture.dart';
import 'support/lexicon_update_fixture.dart';
import 'test_support/pinned_practice_ui_harness.dart';

const _bookId = LexiconPackageFixture.bookId;

Future<LexiconLocalDirectoryV2> _buildDirectory(
  LexiconPackageFixture original,
) async {
  final root = original.root.parent;
  final source = p.join(root.path, 'directory-update');
  await createLexiconUpdateFixture(source, original, [1, 2, 3]);
  final manifest = await LexiconPackageManifestV2.read(source);
  final contents = utf8.encode(
    jsonEncode({
      'format': 'wordbook.local-directory-fixture.v1',
      'governanceSha256': LexiconPackageFixture.revision,
      'releaseAllowed': false,
      'books': [
        {
          'bookId': _bookId,
          'name': 'Pinned book',
          'category': ['A'],
          'path': 'A/Pinned book.xlsx',
          'entries': 1,
          'items': 3,
          'structureComplete': true,
          'sourceLanguage': 'en',
          'glossLanguage': 'zh',
          'sourceSha256': manifest.data['source']['sha256'],
          'stageManifestSha256': LexiconPackageFixture.revision,
          'releaseAllowed': false,
          'package': 'directory-update',
          'packageSha256': manifest.packageId,
          'packageBytes': 1,
        },
      ],
    }),
  );
  final file = File(p.join(root.path, 'catalog.json'));
  await file.writeAsBytes(contents);
  return LexiconLocalDirectoryV2.open(
    file.path,
    expectedSha256: sha256.convert(contents).toString(),
  );
}

Future<void> _waitFor(WidgetTester tester, Finder target) async {
  await tester.runAsync(() async {
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    while (target.evaluate().isEmpty) {
      if (DateTime.now().isAfter(deadline)) {
        fail('Directory action did not finish');
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 100));
    }
  });
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PinnedPracticeUiHarness h;
  setUpAll(AppI18nCatalog.loadFromAssets);
  tearDownAll(AppI18nCatalog.resetForTesting);
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    h = PinnedPracticeUiHarness(buildOfflineDirectory: _buildDirectory);
    await h.setUp();
    await h.state.init();
  });
  tearDown(() => h.tearDown());

  testWidgets(
    'directory previews, cancels and confirms the pinned version for an installed book',
    (tester) async {
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final bookId = h.words.first.wordbookId;
      final previous = h.catalog.installedBookVersions()[_bookId]!.packageId;
      final directory = h.repository.offlineDirectory!;
      final expected = directory.filter().single.packageId;
      final snapshot = await tester.runAsync(h.pin);
      final wordId = h.words.first.id!;
      h.database.upsertWordMemoryProgress(
        WordMemoryProgress(wordId: wordId, timesPlayed: 7),
      );
      await h.mount(tester, LexiconLocalDirectoryPage(directory));
      final update = find.byKey(
        const ValueKey('lexicon-directory-update:$_bookId'),
      );
      final preview = find.byType(LexiconBookUpdatePage);
      final manifest = File(
        p.join(h.temp.path, 'directory-update', 'manifest.json'),
      );
      final pinnedPackage = await tester.runAsync(manifest.readAsBytes);
      final i18n = AppI18n(h.state.uiLanguage);

      await tester.runAsync(() => manifest.writeAsString('{}'));
      await h.tap(tester, update, settle: false);
      await _waitFor(
        tester,
        find.text(i18n.t('lexicon.update.preview_failed')),
      );
      expect(preview, findsNothing);
      expect(h.catalog.bookGeneration(bookId), 1);
      await tester.runAsync(() => manifest.writeAsBytes(pinnedPackage!));

      expect(tester.getSize(update).height, greaterThanOrEqualTo(48));
      await h.tap(tester, update, settle: false);
      await _waitFor(tester, preview);
      expect(find.byKey(const ValueKey('lexicon-update-choose')), findsNothing);
      expect(h.catalog.installedBookVersions()[_bookId]!.packageId, previous);
      await tester.pageBack();
      await _waitFor(tester, update);
      expect(update, findsOneWidget);
      expect(h.catalog.bookGeneration(bookId), 1);

      await h.tap(tester, update, settle: false);
      await _waitFor(tester, preview);
      await tester.runAsync(() => manifest.writeAsString('{}'));
      await h.tap(
        tester,
        find.byKey(const ValueKey('lexicon-update-apply')),
        settle: false,
      );
      final done = find.byKey(const ValueKey('lexicon-update-done'));
      await _waitFor(tester, done);
      await h.tap(tester, done, settle: false);
      await _waitFor(
        tester,
        find.byKey(const ValueKey('lexicon-directory-status:$_bookId')),
      );
      expect(update, findsNothing);
      expect(h.catalog.bookGeneration(bookId), 2);
      expect(h.catalog.installedBookVersions()[_bookId]!.packageId, expected);
      expect(
        h.database.getWordsLite(bookId).map((word) => word.id),
        h.words.map((word) => word.id),
      );
      expect(h.database.getWordMemoryProgress(wordId)!.timesPlayed, 7);
      final draft = await tester.runAsync(
        () => h.state.loadLexiconEditDraft(h.words.first),
      );
      expect(draft!.upstream.lemma, 'updated source');
      expect(draft.current.lemma, 'alpha');
      final fixed = await tester.runAsync(
        () => h.repository.readPracticeContent(
          snapshot!.contentSnapshot.id,
          offset: 0,
          limit: 3,
        ),
      );
      expect(fixed!.map((word) => word.word), ['alpha', 'beta', 'gamma']);
      expect(
        h.sql
            .select('SELECT count(*) FROM v2_app_updates')
            .single
            .values
            .single,
        1,
      );
      await h.disposeUi(tester);
    },
  );
}
