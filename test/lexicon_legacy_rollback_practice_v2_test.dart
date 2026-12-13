import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_practice_content_snapshot_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_revision_v2.dart';
import 'package:vocabulary_sleep_app/src/repositories/practice_session_ledger_schema.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_legacy_rollback_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_rollback_practice_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_preparation_v2.dart';

import 'support/lexicon_package_fixture.dart';
import 'support/lexicon_shadow_process_fixture.dart';
import 'support/lexicon_update_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late String legacy, current, content;
  late int book;
  late LexiconPracticeContentSnapshotV2 original, edited;
  void change(String path, void Function(Database) action) {
    final db = sqlite3.open(path);
    try {
      action(db);
    } finally {
      db.dispose();
    }
  }

  void seal(String path) =>
      change(path, (db) => db.execute('PRAGMA journal_mode=DELETE'));
  String digest(String path) =>
      sha256.convert(File(path).readAsBytesSync()).toString();
  Future<String> create() async => (await createLexiconLegacyRollbackV2(
    legacyCheckpointPath: legacy,
    currentCheckpointPath: current,
    outputRoot: root.path,
    fieldLabel: (k) => k,
  )).directory;
  Future<void> editWord(
    AppDatabaseService app,
    LexiconApplicationCatalogV2 catalog,
    String lemma,
  ) async {
    final word = app.getWordsLiteByIds(book, [1]).single;
    final draft = await catalog.loadEditDraft(word);
    await catalog.saveOverlay(
      summary: word,
      expectedContentRevision: draft.upstream.revision,
      expectedOverlayVersion: draft.overlayVersion,
      operations: [
        LexiconOverlayOp.set(['lemma'], lemma),
        LexiconOverlayOp.set(
          ['extensions', 'frozen'],
          {
            'enabled': false,
            'large': 9007199254740993,
            'nil': null,
            'text': r'a\nb',
          },
        ),
      ],
      eventId: 'edit-$lemma',
    );
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('lrpin-');
    final fixture = await createShadowProcessFixture(root.path);
    legacy = fixture['source'] as String;
    book = fixture['book'] as int;
    final job = fixture['job'] as String;
    await resumeLexiconShadowAdoptionV2(job);
    current = p.join(job, 'application.sqlite');
    content = p.join(job, 'content');
    final app = await AppDatabaseService.openIsolated(current);
    final catalog = await LexiconApplicationCatalogV2.open(app, content);
    try {
      original = await catalog.capturePracticeContent(
        wordbookId: book,
        orderedIds: [2, 1, 1],
      );
      await editWord(app, catalog, 'pinned');
      edited = await catalog.capturePracticeContent(
        wordbookId: book,
        orderedIds: [1, 2, 1],
        scope: PracticeContentScopeV2.explicitQueue,
      );
      await editWord(app, catalog, 'latest');
      app.isolatedConnection.execute(
        'UPDATE v2_practice_content_items SET rowid=rowid+20',
      );
      app.isolatedConnection.execute(
        'UPDATE v2_practice_content_snapshots SET rowid=rowid+10',
      );
    } finally {
      await catalog.close();
      app.dispose();
    }
    seal(legacy);
    seal(current);
  });
  tearDown(() async {
    await root.delete(recursive: true);
  });

  test(
    'fixed historical overlays, duplicate positions and typed content survive independently',
    () async {
      final oldSha = digest(legacy), newSha = digest(current);
      final directory = await create();
      await Directory(content).rename('$content.offline');
      await verifyLexiconLegacyRollbackV2(directory);
      final store = await LexiconRollbackPracticeV2.open(directory);
      try {
        expect(
          store.snapshot(edited.id).scope,
          PracticeContentScopeV2.explicitQueue,
        );
        final before = store.page(
          original.id,
          offset: 0,
          limit: 60,
          fieldLabel: (k) => 'label-$k',
        );
        expect(before.map((p) => p.word.id), [2, 1, 1]);
        expect(before.map((p) => p.word.word), [
          'personal-1',
          'personal-0',
          'personal-0',
        ]);
        final pinned = store.positions(edited.id, [
          2,
          0,
          1,
          2,
        ], fieldLabel: (k) => k);
        expect(pinned.map((p) => p.word.id), [1, 1, 2, 1]);
        expect(pinned.map((p) => p.word.word), [
          'pinned',
          'pinned',
          'personal-1',
          'pinned',
        ]);
        expect((pinned.first.content.data['extensions'] as Map)['frozen'], {
          'enabled': false,
          'large': 9007199254740993,
          'nil': null,
          'text': r'a\nb',
        });
        final refs = pinned
            .map((r) => jsonDecode(r.word.sourcePayloadJson!) as Map)
            .toList();
        expect(refs[0], refs[1]);
        expect(refs[0]['overlay_revision'], isNotNull);
        expect(before.first.word.fields.first.label, 'Meaning');
        expect(
          store.page(original.id, offset: 3, limit: 1, fieldLabel: (k) => k),
          isEmpty,
        );
        expect(
          () => store.positions(original.id, [3], fieldLabel: (k) => k),
          throwsArgumentError,
        );
        expect(
          () => store.page(
            original.id,
            offset: 0,
            limit: 61,
            fieldLabel: (k) => k,
          ),
          throwsArgumentError,
        );
      } finally {
        store.close();
      }
      final app = await AppDatabaseService.openIsolated(
        p.join(directory, 'application.sqlite'),
      );
      try {
        expect(app.getWordsLiteByIds(book, [1]).single.word, 'latest');
      } finally {
        app.dispose();
      }
      change(p.join(directory, 'practice.sqlite'), (db) {
        expect(
          db
              .select('SELECT rowid FROM items ORDER BY rowid')
              .map((r) => r['rowid']),
          [21, 22, 23, 24, 25, 26],
        );
        expect(
          db
              .select('SELECT rowid FROM snapshots ORDER BY rowid')
              .map((r) => r['rowid']),
          [11, 12],
        );
      });
      expect(digest(legacy), oldSha);
      expect(digest(current), newSha);
    },
  );

  test(
    'package retirement keeps its earlier fixed question while current scope hides it',
    () async {
      final app = await AppDatabaseService.openIsolated(current);
      final catalog = await LexiconApplicationCatalogV2.open(app, content);
      try {
        final template = await LexiconPackageFixture.create(
          p.join(root.path, 'template'),
        );
        final update = await createLexiconUpdateFixture(
          p.join(root.path, 'update'),
          template,
          [1],
        );
        await catalog.updateBook(
          update.root.path,
          wordbookId: book,
          expectedGeneration: 1,
          requestId: '55555555-5555-4555-8555-555555555555',
        );
      } finally {
        await catalog.close();
        app.dispose();
      }
      seal(current);
      final directory = await create();
      final store = await LexiconRollbackPracticeV2.open(directory);
      try {
        expect(
          store
              .page(original.id, offset: 0, limit: 1, fieldLabel: (k) => k)
              .single
              .word
              .word,
          'personal-1',
        );
      } finally {
        store.close();
      }
      final restored = await AppDatabaseService.openIsolated(
        p.join(directory, 'application.sqlite'),
      );
      try {
        expect(restored.getWordsLite(book).map((w) => w.id), [1]);
      } finally {
        restored.dispose();
      }
    },
  );

  test('wrong historical event identity fails without changing input', () async {
    change(
      current,
      (db) => db.execute(
        "UPDATE v2_mutations SET payload=json_set(payload,'\$.expected_version',999) WHERE event_id='edit-pinned'",
      ),
    );
    final before = digest(current);
    await expectLater(create(), throwsFormatException);
    expect(digest(current), before);
  });

  test('orphan completed pinned session without its binding is refused', () async {
    change(current, (db) {
      preparePracticeSessionLedger(db);
      db.execute(
        "INSERT INTO practice_sessions VALUES('completed','fixed','[2,1,1]',3,3,0)",
      );
      db.execute(
        "INSERT INTO practice_session_recovery VALUES('completed',3,'{}','{}','completed','before','before')",
      );
    });
    final before = digest(current);
    await expectLater(create(), throwsStateError);
    expect(digest(current), before);
  });

  test(
    'historical ordinal drift cannot select another source occurrence',
    () async {
      change(
        current,
        (db) => db.execute(
          'UPDATE v2_practice_content_items SET ordinal=99 WHERE snapshot_id=? AND question_index=0',
          [original.id],
        ),
      );
      await expectLater(
        create(),
        throwsA(anyOf(isA<StateError>(), isA<FormatException>())),
      );
    },
  );

  test(
    'page byte budget rejects an oversized repeated projection without partial results',
    () async {
      final app = await AppDatabaseService.openIsolated(current);
      final catalog = await LexiconApplicationCatalogV2.open(app, content);
      late LexiconPracticeContentSnapshotV2 large;
      try {
        final word = app.getWordsLiteByIds(book, [1]).single;
        final draft = await catalog.loadEditDraft(word);
        await catalog.saveOverlay(
          summary: word,
          expectedContentRevision: draft.upstream.revision,
          expectedOverlayVersion: draft.overlayVersion,
          operations: [
            LexiconOverlayOp.set(['extensions', 'padding'], 'x' * 300000),
          ],
          eventId: 'large-pinned',
        );
        large = await catalog.capturePracticeContent(
          wordbookId: book,
          orderedIds: [1],
        );
      } finally {
        await catalog.close();
        app.dispose();
      }
      seal(current);
      final store = await LexiconRollbackPracticeV2.open(await create());
      try {
        expect(
          store.page(large.id, offset: 0, limit: 1, fieldLabel: (k) => k),
          hasLength(1),
        );
        expect(
          () => store.positions(
            large.id,
            List.filled(60, 0),
            fieldLabel: (k) => k,
          ),
          throwsA(isA<PracticeContentPageLimitException>()),
        );
        expect(
          store.page(large.id, offset: 0, limit: 1, fieldLabel: (k) => k),
          hasLength(1),
        );
      } finally {
        store.close();
      }
    },
  );

  test('missing question and unsupported source columns are refused', () async {
    change(
      current,
      (db) => db.execute(
        'DELETE FROM v2_practice_content_items WHERE snapshot_id=? AND question_index=1',
        [original.id],
      ),
    );
    await expectLater(create(), throwsStateError);
    change(
      current,
      (db) => db.execute(
        'ALTER TABLE v2_practice_content_snapshots ADD COLUMN opaque BLOB',
      ),
    );
    await expectLater(create(), throwsStateError);
  });

  test(
    'sidecar change during conversion prevents publishing a ready candidate',
    () async {
      await expectLater(
        createLexiconLegacyRollbackInWorkerV2(
          legacyCheckpointPath: legacy,
          currentCheckpointPath: current,
          outputRoot: root.path,
          fieldLabel: (key) => key,
          onWord: (count) async {
            if (count != 1) return;
            final staged = root.listSync().whereType<Directory>().singleWhere(
              (d) => p.basename(d.path).startsWith('.lr-'),
            );
            change(
              p.join(staged.path, 'practice.sqlite'),
              (db) => db.execute('DELETE FROM items'),
            );
          },
        ),
        throwsStateError,
      );
      expect(
        root.listSync().whereType<Directory>().where(
          (d) => p.basename(d.path).startsWith('lr-'),
        ),
        isEmpty,
      );
    },
  );

  test('tampered or absent frozen file cannot be opened or verified', () async {
    final directory = await create();
    final file = p.join(directory, 'practice.sqlite');
    change(file, (db) => db.execute("UPDATE items SET content_json='{}'"));
    await expectLater(
      LexiconRollbackPracticeV2.open(directory),
      throwsStateError,
    );
    await expectLater(
      verifyLexiconLegacyRollbackV2(directory),
      throwsStateError,
    );
    await File(file).rename('$file.offline');
    await expectLater(
      LexiconRollbackPracticeV2.open(directory),
      throwsStateError,
    );
  });

  test(
    'recomputed sidecar file hash cannot hide changed historical canonical content',
    () async {
      final directory = await create();
      final file = p.join(directory, 'practice.sqlite');
      change(file, (db) {
        for (final row in db.select('SELECT rowid,content_json FROM items')) {
          final entry = Map<String, Object?>.from(
            jsonDecode(row['content_json'] as String) as Map,
          );
          entry['lemma'] = 'forged';
          db.execute(
            'UPDATE items SET content_json=?,content_sha256=? WHERE rowid=?',
            [jsonEncode(entry), lexiconContentRevisionV2(entry), row['rowid']],
          );
        }
      });
      final manifestFile = File(p.join(directory, 'rollback.json'));
      final manifest = jsonDecode(manifestFile.readAsStringSync()) as Map;
      final evidence =
          ((manifest['dependencies'] as Map)['practice'] as Map)['file'] as Map;
      evidence['sha256'] = digest(file);
      evidence['bytes'] = File(file).lengthSync();
      manifestFile.writeAsStringSync(jsonEncode(manifest));
      await expectLater(
        verifyLexiconLegacyRollbackV2(directory),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'source revalidation',
            contains('Frozen practice projection changed'),
          ),
        ),
      );
    },
  );
}
