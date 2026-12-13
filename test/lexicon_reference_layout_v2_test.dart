import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_backup_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_delta_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_reference_layout_v2.dart';

import 'support/lexicon_update_fixture.dart';
import 'test_support/pinned_practice_ui_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'projected references survive editing, retirement and portable restore',
    () async {
      final h = PinnedPracticeUiHarness(compactReferences: true);
      await h.setUp();
      addTearDown(h.tearDown);
      expect(usesLexiconProjectedReferences(h.sql), isTrue);
      final book = h.words.first.wordbookId;
      final first = h.words.first.id!;
      final retired = h.words[1].id!;
      final oldRef = await _assertReferences(h.database, h.catalog, [
        first,
        retired,
      ]);
      final favorites = h.database.getSpecialWordbook('favorites')!.id;
      h.database.upsertWord(favorites, h.words[1].toPayload());
      final pinned = await h.pin();

      final edited = await h.catalog.saveOverlay(
        summary: h.words.first,
        expectedContentRevision: h.fixture.entries.single['revision'] as String,
        expectedOverlayVersion: 1,
        operations: [
          LexiconOverlayOp.set(['lemma'], 'revised study entry'),
        ],
        eventId: 'projection-edit',
      );
      expect(edited, 2);
      final editedRef = await _assertReferences(h.database, h.catalog, [first]);
      expect(
        jsonDecode(editedRef[first]!)['overlay_revision'],
        isNot(jsonDecode(oldRef[first]!)['overlay_revision']),
      );

      final replacement = await createLexiconUpdateFixture(
        p.join(h.temp.path, 'projection-next'),
        h.fixture,
        [1, 4],
      );
      final updated = await h.catalog.updateBook(
        replacement.root.path,
        wordbookId: book,
        expectedGeneration: 1,
        requestId: const Uuid().v4(),
      );
      final references = await _assertReferences(h.database, h.catalog, [
        first,
        retired,
      ]);
      expect(jsonDecode(references[first]!)['package_id'], updated.packageId);
      expect(references[retired], oldRef[retired]);
      expect(
        h.database.getWords(favorites).single.sourcePayloadJson,
        references[retired],
      );
      expect(
        h.database.getWords(book).first.sourcePayloadJson,
        references[first],
      );
      final exported = await h.catalog.exportWordbookContent(book, h.temp.path);
      final items = await File(
        p.join(exported.directory, 'items.jsonl'),
      ).readAsLines();
      expect(items, hasLength(2));
      expect(
        h.sql.select('''
        SELECT 1 FROM words w JOIN v2_app_word_refs r ON r.word_id=w.id
        WHERE w.source_payload_json IS NOT NULL
      '''),
        isEmpty,
      );
      final frozen = await h.repository.readPracticeContent(
        pinned.contentSnapshot.id,
        offset: 0,
        limit: 3,
      );
      expect(frozen.first.word, 'alpha');
      expect(
        jsonDecode(frozen.first.sourcePayloadJson!)['package_id'],
        jsonDecode(oldRef[first]!)['package_id'],
      );
      await h.state.closePracticePersistence();

      final backups = await Directory(p.join(h.temp.path, 'backup')).create();
      final restores = await Directory(p.join(h.temp.path, 'restore')).create();
      final backup = await h.catalog.backupApplication(backups.path);
      final restored = await restoreLexiconApplicationBackupV2(
        backupDirectory: backup.directory,
        outputRoot: restores.path,
      );
      final db = await AppDatabaseService.openIsolated(restored.databasePath);
      final catalog = await LexiconApplicationCatalogV2.open(
        db,
        restored.contentRoot,
      );
      try {
        expect(usesLexiconProjectedReferences(db.isolatedConnection), isTrue);
        expect(
          await _assertReferences(db, catalog, [first, retired]),
          references,
        );
        expect(db.getWords(book).first.word, 'revised study entry');
        expect(catalog.bookGeneration(book), 2);
      } finally {
        await catalog.close();
        db.dispose();
      }
    },
  );

  test('explicit opt-in rejects an existing materialized catalog', () async {
    final h = PinnedPracticeUiHarness();
    await h.setUp();
    addTearDown(h.tearDown);
    final before = h.sql.select(
      'SELECT source_payload_json FROM words ORDER BY id',
    );
    expect(before.every((row) => row['source_payload_json'] is String), isTrue);
    await expectLater(
      LexiconApplicationCatalogV2.open(
        h.database,
        h.catalog.installer.root,
        compactReferences: true,
      ),
      throwsStateError,
    );
    expect(usesLexiconProjectedReferences(h.sql), isFalse);
    expect(
      h.sql.select('SELECT source_payload_json FROM words ORDER BY id'),
      before,
    );
  });

  test(
    'forward and reverse checkpoint replay preserves projected references',
    () async {
      final h = PinnedPracticeUiHarness(compactReferences: true);
      await h.setUp();
      addTearDown(h.tearDown);
      final word = h.words.first;
      final id = word.id!;
      final oldReference = h.database.getFullWordsByIds([
        id,
      ])[id]!.sourcePayloadJson;
      final output = await Directory(
        p.join(h.temp.path, 'checkpoints'),
      ).create();
      final before = await h.catalog.backupApplication(output.path);
      await h.catalog.saveOverlay(
        summary: word,
        expectedContentRevision: h.fixture.entries.single['revision'] as String,
        expectedOverlayVersion: 1,
        operations: [
          LexiconOverlayOp.set(['lemma'], 'replayed edit'),
        ],
        eventId: 'projected-replay-edit',
      );
      final newReference = h.database.getFullWordsByIds([
        id,
      ])[id]!.sourcePayloadJson;
      final after = await h.catalog.backupApplication(output.path);
      expect(newReference, isNot(oldReference));
      final delta = await createLexiconApplicationDeltaV2(
        beforePath: before.databasePath,
        afterPath: after.databasePath,
        outputRoot: output.path,
      );
      for (final (source, reverse, expected) in [
        (before.databasePath, false, newReference),
        (after.databasePath, true, oldReference),
      ]) {
        final result = await replayLexiconApplicationDeltaV2(
          deltaDirectory: delta.directory,
          sourcePath: source,
          outputRoot: output.path,
          reverse: reverse,
        );
        final db = sqlite3.open(
          p.join(result, 'application.sqlite'),
          mode: OpenMode.readOnly,
        );
        try {
          expect(usesLexiconProjectedReferences(db), isTrue);
          final row = db
              .select(
                '''
          SELECT source_payload_json,payload FROM words
          JOIN v2_app_reference_payload ON word_id=id WHERE id=?
        ''',
                [id],
              )
              .single;
          expect(row['source_payload_json'], isNull);
          expect(row['payload'], expected);
        } finally {
          db.dispose();
        }
      }
    },
  );
}

Future<Map<int, String>> _assertReferences(
  AppDatabaseService database,
  LexiconApplicationCatalogV2 catalog,
  List<int> ids,
) async {
  final entries = database.getFullWordsByIds(ids);
  expect(entries.keys, unorderedEquals(ids));
  final references = <int, String>{};
  for (final id in ids) {
    final summary = entries[id]!;
    final hydrated = (await catalog.hydrate(summary, fieldLabel: (s) => s))!;
    expect(summary.sourcePayloadJson, hydrated.sourcePayloadJson);
    references[id] = summary.sourcePayloadJson!;
  }
  return references;
}
