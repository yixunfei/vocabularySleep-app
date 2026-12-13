import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_backup_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_local_media_draft_v2.dart';

import 'support/lexicon_local_media_fixture.dart';
import 'test_support/pinned_practice_ui_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PinnedPracticeUiHarness h;
  setUp(() async {
    h = PinnedPracticeUiHarness();
    await h.setUp();
  });
  tearDown(() => h.tearDown());

  test('invalid content and oversized file cannot stage', () async {
    final file = await File(
      p.join(h.temp.path, 'bad.wav'),
    ).writeAsString('bad');
    await expectLater(
      LexiconLocalMediaDraftV2.stage(file.path, 'bad.wav'),
      throwsFormatException,
    );
    final pcm = await localMediaWave(h.temp.path);
    await expectLater(
      LexiconLocalMediaDraftV2.stage(pcm.path, 'fake.png'),
      throwsFormatException,
    );
    final writer = await file.open(mode: FileMode.append);
    await writer.truncate(64 * 1024 * 1024 + 1);
    await writer.close();
    await expectLater(
      LexiconLocalMediaDraftV2.stage(file.path, 'bad.wav'),
      throwsFormatException,
    );
    expect(h.sql.select('SELECT * FROM v2_local_media'), isEmpty);
  });

  test(
    'PNG and WAV survive failed save, retry, dedup, close and backup restore',
    () async {
      final png = await localMediaPng(h.temp.path);
      final wav = await localMediaWave(h.temp.path);
      final image = await LexiconLocalMediaDraftV2.stage(
        png.path,
        'sample.png',
      );
      addTearDown(image.dispose);
      final audio = await LexiconLocalMediaDraftV2.stage(
        wav.path,
        'sample.wav',
      );
      addTearDown(audio.dispose);
      await png.delete();
      await wav.delete();
      final word = h.words.first;
      final draft = await h.catalog.loadEditDraft(word);
      final operations = [
        ...draft.operations,
        LexiconOverlayOp.set(
          ['media'],
          [image.reference, audio.reference, image.reference],
        ),
      ];
      Future<int> store() => h.catalog.saveOverlay(
        summary: word,
        expectedContentRevision: draft.upstream.revision,
        expectedOverlayVersion: draft.overlayVersion,
        operations: operations,
        eventId: 'local-media-edit',
        localMedia: [image, audio, image],
      );
      final objects = Directory(p.join(h.catalog.installer.root, 'media'));
      h.sql.execute('''
      CREATE TRIGGER deny_media_summary BEFORE UPDATE ON words
      WHEN NEW.id=${word.id}
      BEGIN SELECT RAISE(ABORT,'injected summary write failure'); END
    ''');
      await expectLater(store(), throwsA(anything));
      expect(h.sql.select('SELECT * FROM v2_local_media'), isEmpty);
      expect(objects.listSync(), isEmpty);
      expect(
        (await h.catalog.loadEditDraft(word)).overlayVersion,
        draft.overlayVersion,
      );
      h.sql.execute('DROP TRIGGER deny_media_summary');
      expect(await store(), draft.overlayVersion + 1);
      expect(await store(), draft.overlayVersion + 1);
      expect(objects.listSync(), hasLength(2));
      final output = await Directory(p.join(h.temp.path, 'backup')).create();
      final backup = await h.catalog.backupApplication(output.path);
      final manifest =
          jsonDecode(
                await File(
                  p.join(backup.directory, 'manifest.json'),
                ).readAsString(),
              )
              as Map;
      expect(manifest['format'], 'lexicon.application-backup.v3');
      final destination = await Directory(
        p.join(h.temp.path, 'restored'),
      ).create();
      final restored = await restoreLexiconApplicationBackupV2(
        backupDirectory: backup.directory,
        outputRoot: destination.path,
      );
      await h.catalog.close();
      final reopened = await AppDatabaseService.openIsolated(h.database.dbPath);
      final reopenedCatalog = await LexiconApplicationCatalogV2.open(
        reopened,
        h.catalog.installer.root,
      );
      try {
        final detail = await reopenedCatalog.hydrate(
          word,
          fieldLabel: (key) => key,
        );
        expect(detail!.fields.expand((field) => field.media), hasLength(2));
      } finally {
        await reopenedCatalog.close();
        reopened.dispose();
      }
      final application = await AppDatabaseService.openIsolated(
        restored.databasePath,
      );
      final catalog = await LexiconApplicationCatalogV2.open(
        application,
        restored.contentRoot,
      );
      try {
        final detail = await catalog.hydrate(word, fieldLabel: (key) => key);
        final attachments = detail!.fields
            .expand((field) => field.media)
            .toList();
        expect(attachments.map((item) => item.mimeType), [
          'image/png',
          'audio/wav',
        ]);
        expect(
          attachments.every(
            (item) => p.isWithin(restored.contentRoot, item.source),
          ),
          isTrue,
        );
        expect(
          await File(attachments[0].source).readAsBytes(),
          await File(image.path).readAsBytes(),
        );
        expect(
          await File(attachments[1].source).readAsBytes(),
          await File(audio.path).readAsBytes(),
        );
        final restoredDraft = await catalog.loadEditDraft(word);
        expect(restoredDraft.current.data['media'], [
          image.reference,
          audio.reference,
          image.reference,
        ]);
      } finally {
        await catalog.close();
        application.dispose();
      }
    },
  );
}
