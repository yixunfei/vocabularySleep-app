import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_revision_v2.dart';
import 'package:vocabulary_sleep_app/src/models/practice_question_type.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_backup_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_content_worker_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_legacy_rollback_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_package_verifier_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_rollback_practice_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_preparation_v2.dart';

import 'support/lexicon_package_fixture.dart';
import 'support/lexicon_shadow_process_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  setUp(() async => root = await Directory.systemTemp.createTemp('pkg-media-'));
  tearDown(() => root.delete(recursive: true));

  test(
    'preview, update, pinned practice and restore retain package media',
    () async {
      final first = await _mediaFixture(root, 'first', [1, 2, 3]);
      final next = await _mediaFixture(root, 'next', [4, 5, 6], inField: true);
      final app = await AppDatabaseService.createIsolated(
        p.join(root.path, 'app.sqlite'),
      );
      final catalog = await LexiconApplicationCatalogV2.open(
        app,
        p.join(root.path, 'content'),
      );
      try {
        final book = await catalog.installNewBook(
          first.path,
          name: 'Media',
          glossLanguage: 'zh',
        );
        final row = app.getWordsLite(book).single;
        expect(
          await _bytes((await catalog.hydrate(row, fieldLabel: _label))!),
          [1, 2, 3],
        );
        final pinned = await catalog.capturePracticeContent(
          wordbookId: book,
          orderedIds: [row.id!],
        );
        final preview = await catalog.previewBookUpdate(
          next.path,
          wordbookId: book,
        );
        await first.delete(recursive: true);
        await next.delete(recursive: true);
        await catalog.updateBook(
          preview.directory,
          wordbookId: book,
          expectedGeneration: preview.expectedGeneration,
          expectedPackageId: preview.packageId,
          requestId: const Uuid().v4(),
        );
        expect(
          await _bytes((await catalog.hydrate(row, fieldLabel: _label))!),
          [4, 5, 6],
        );
        final backupRoot = await Directory(
          p.join(root.path, 'backups'),
        ).create();
        final backup = await catalog.backupApplication(backupRoot.path);
        expect(backup.packageCount, 2);
        final restores = await Directory(
          p.join(root.path, 'restores'),
        ).create();
        final restored = await restoreLexiconApplicationBackupV2(
          backupDirectory: backup.directory,
          outputRoot: restores.path,
        );
        final copy = await AppDatabaseService.openIsolated(
          restored.databasePath,
        );
        final reopened = await LexiconApplicationCatalogV2.open(
          copy,
          restored.contentRoot,
        );
        try {
          final word = (await reopened.hydrate(row, fieldLabel: _label))!;
          final fixed = (await reopened.readPracticeContent(
            pinned.id,
            fieldLabel: _label,
          )).single.word;
          expect(await _bytes(word), [4, 5, 6]);
          expect(await _bytes(fixed), [1, 2, 3]);
          expect(_mediaPath(word), startsWith(restored.contentRoot));
          expect(_mediaPath(fixed), startsWith(restored.contentRoot));
          expect(reopened.bookGeneration(book), 2);
          expect(
            copy.isolatedConnection
                .select('SELECT count(*) FROM v2_app_updates')
                .single
                .values
                .single,
            1,
          );
        } finally {
          await reopened.close();
          copy.dispose();
        }
      } finally {
        await catalog.close();
        app.dispose();
      }
    },
  );

  test(
    'bad, missing and unreferenced media are rejected before activation',
    () async {
      final package = await _mediaFixture(root, 'untrusted', [1, 2, 3]);
      final manifestFile = File(p.join(package.path, 'manifest.json'));
      final raw = jsonDecode(await manifestFile.readAsString()) as Map;
      final member = (raw['files'] as List).cast<Map>().singleWhere(
        (file) => file['kind'] == 'media',
      );
      final object = File(p.join(package.path, member['path'] as String));
      await object.writeAsBytes([3, 2, 1]);
      await expectLater(
        LexiconPackageVerifierV2.verify(package.path),
        throwsFormatException,
      );
      await object.delete();
      await expectLater(
        LexiconPackageVerifierV2.verify(package.path),
        throwsFormatException,
      );
      await object.writeAsBytes([1, 2, 3]);
      final extra = sha256.convert([10]).toString();
      final name = 'media-$extra.bin';
      await File(p.join(package.path, name)).writeAsBytes([10]);
      (raw['files'] as List).add({
        'path': name,
        'kind': 'media',
        'sha256': extra,
        'bytes': 1,
      });
      await manifestFile.writeAsString(jsonEncode(raw));
      await expectLater(
        LexiconPackageVerifierV2.verify(package.path),
        throwsFormatException,
      );
    },
  );

  test('missing or changed media only fails reads that reference it', () async {
    const bytes = [1, 2, 3];
    final source = await _mediaFixture(
      root,
      'localized',
      bytes,
      withPlain: true,
    );
    final app = await AppDatabaseService.createIsolated(
      p.join(root.path, 'local.sqlite'),
    );
    final catalog = await LexiconApplicationCatalogV2.open(
      app,
      p.join(root.path, 'content'),
    );
    try {
      final book = await catalog.installNewBook(
        source.path,
        name: 'Media',
        glossLanguage: 'zh',
      );
      final (attached, plain) = switch (app.getWordsLite(book)) {
        [final attached, final plain] => (attached, plain),
        _ => throw StateError('Fixture membership mismatch'),
      };
      final pinned = await catalog.capturePracticeContent(
        wordbookId: book,
        orderedIds: [plain.id!, attached.id!],
      );
      final name = 'media-${sha256.convert(bytes)}.bin';
      final installed = File(
        p.join(
          catalog.installer.active(LexiconPackageFixture.bookId)!.directory,
          name,
        ),
      );
      await installed.delete();
      Future<WordEntry?> detail(WordEntry row) =>
          catalog.hydrate(row, fieldLabel: _label);
      Future<WordEntry> pinnedWord(int offset) async =>
          (await catalog.readPracticeContent(
            pinned.id,
            offset: offset,
            limit: 1,
            fieldLabel: _label,
          )).single.word;
      final unavailable = throwsA(isA<LexiconReadExceptionV2>());
      expect((await detail(plain))!.id, plain.id);
      expect((await pinnedWord(0)).id, plain.id);
      await expectLater(detail(attached), unavailable);
      await expectLater(pinnedWord(1), unavailable);

      await installed.writeAsBytes(bytes, flush: true);
      expect(await _bytes((await detail(attached))!), bytes);
      final window = await catalog.readPracticeContent(
        pinned.id,
        fieldLabel: _label,
        rememberForQuestions: true,
      );
      expect(await _bytes(window.last.word), bytes);
      await installed.writeAsBytes([3, 2, 1], flush: true);
      await installed.setLastModified(DateTime.utc(2001));
      await expectLater(detail(attached), unavailable);
      await expectLater(
        catalog.preparePracticeQuestion(
          pinned.id,
          1,
          PracticeQuestionType.flashcard,
          presentationRevision: 'media',
          fieldLabel: _label,
        ),
        unavailable,
      );
      expect((await detail(plain))!.id, plain.id);

      final draft = await catalog.loadEditDraft(plain);
      await catalog.saveOverlay(
        summary: plain,
        expectedContentRevision: draft.upstream.revision,
        expectedOverlayVersion: draft.overlayVersion,
        operations: [
          LexiconOverlayOp.set(
            ['media'],
            [
              {'source': 'package-media:$name', 'type': 'file'},
            ],
          ),
        ],
        eventId: 'add-reference',
      );
      await expectLater(detail(plain), unavailable);
      expect((await pinnedWord(0)).id, plain.id);
      await installed.writeAsBytes(bytes, flush: true);
      expect(await _bytes((await detail(plain))!), bytes);
      expect(await _bytes(await pinnedWord(1)), bytes);
    } finally {
      await catalog.close();
      app.dispose();
    }
  });

  test(
    'isolated rollback copies both current and pinned media versions',
    () async {
      final shadow = await createShadowProcessFixture(root.path);
      final legacy = shadow['source']! as String;
      final job = shadow['job']! as String;
      await resumeLexiconShadowAdoptionV2(job);
      final current = p.join(job, 'application.sqlite');
      final content = p.join(job, 'content');
      const bookId = '88888888-8888-4888-8888-888888888888';
      final first = await _mediaFixture(root, 'version1', [
        10,
      ], sourceBookId: bookId);
      final next = await _mediaFixture(root, 'version2', [
        20,
      ], sourceBookId: bookId);
      final app = await AppDatabaseService.openIsolated(current);
      final catalog = await LexiconApplicationCatalogV2.open(app, content);
      late final int localId;
      late final int book;
      late final String snapshot;
      try {
        book = await catalog.installNewBook(
          first.path,
          name: 'Attachments',
          glossLanguage: 'zh',
        );
        localId = app.getWordsLite(book).single.id!;
        snapshot = (await catalog.capturePracticeContent(
          wordbookId: book,
          orderedIds: [localId],
        )).id;
        await catalog.updateBook(
          next.path,
          wordbookId: book,
          expectedGeneration: 1,
          requestId: const Uuid().v4(),
        );
      } finally {
        await catalog.close();
        app.dispose();
      }
      for (final path in [legacy, current]) {
        final db = sqlite3.open(path);
        try {
          db.execute('PRAGMA journal_mode=DELETE');
        } finally {
          db.dispose();
        }
      }
      final result = await createLexiconLegacyRollbackInWorkerV2(
        legacyCheckpointPath: legacy,
        currentCheckpointPath: current,
        outputRoot: root.path,
        fieldLabel: _label,
      );
      await first.delete(recursive: true);
      await next.delete(recursive: true);
      await Directory(content).rename(p.join(job, 'offline-content'));
      await verifyLexiconLegacyRollbackV2(result.directory);
      final practice = await LexiconRollbackPracticeV2.open(result.directory);
      final copy = await AppDatabaseService.openIsolated(result.databasePath);
      try {
        final reopened = copy.hydrateWordEntry(copy.getWordsLite(book).single)!;
        final pinned = practice
            .page(snapshot, offset: 0, limit: 1, fieldLabel: _label)
            .single
            .word;
        expect([reopened.id, pinned.id], [localId, localId]);
        expect(await _bytes(reopened), [20]);
        expect(await _bytes(pinned), [10]);
        for (final word in [reopened, pinned]) {
          expect(p.isWithin(result.directory, _mediaPath(word)), isTrue);
        }
      } finally {
        copy.dispose();
        practice.close();
      }
    },
  );
}

String _label(String key) => key;

String _mediaPath(WordEntry word) =>
    word.fields.expand((field) => field.media).single.source;

Future<List<int>> _bytes(WordEntry word) async =>
    File(_mediaPath(word)).readAsBytes();

Future<Directory> _mediaFixture(
  Directory root,
  String version,
  List<int> payload, {
  bool inField = false,
  bool withPlain = false,
  String sourceBookId = LexiconPackageFixture.bookId,
}) async {
  final fixture = await LexiconPackageFixture.create(
    p.join(root.path, version),
    sourceBookId: sourceBookId,
  );
  final digest = sha256.convert(payload).toString();
  final name = 'media-$digest.bin';
  final attachment = {'source': 'package-media:$name', 'type': 'file'};
  final entry = fixture.entries.single;
  if (inField) {
    entry['extensions']['source']['fields'] = [
      {
        'key': 'usage',
        'value': 'sample',
        'media': [attachment],
      },
    ];
  } else {
    entry['media'] = [attachment];
  }
  entry['revision'] = lexiconContentRevisionV2(entry);
  final db = sqlite3.open(p.join(fixture.root.path, 'content.sqlite'));
  try {
    db.execute('UPDATE entries SET detail=?,revision=?', [
      jsonEncode({
        for (final key in ['senses', 'extensions', 'media'])
          if (entry.containsKey(key)) key: entry[key],
      }),
      entry['revision'],
    ]);
    if (withPlain) {
      final plain = <String, dynamic>{
        'entry_id': '55555555-5555-4555-8555-555555555555',
        'lemma': 'plain',
        'language': entry['language'],
        'senses': entry['senses'],
      };
      plain['revision'] = lexiconContentRevisionV2(plain);
      final item = <String, dynamic>{
        ...fixture.items.single,
        'item_id': '66666666-6666-4666-8666-666666666666',
        'entry_id': plain['entry_id'],
        'ordinal': 2,
      };
      db.execute('INSERT INTO entries VALUES (?,?,?,?,?)', [
        plain['entry_id'],
        plain['revision'],
        plain['lemma'],
        plain['language'],
        jsonEncode({'senses': plain['senses']}),
      ]);
      db.execute('INSERT INTO book_items VALUES (?,?,?,?,?)', [
        item['item_id'],
        sourceBookId,
        plain['entry_id'],
        2,
        jsonEncode(item['source_ref']),
      ]);
      fixture.entries.add(plain);
      fixture.items.add(item);
      fixture.manifest['entries'] = 2;
      fixture.manifest['items'] = 2;
    }
  } finally {
    db.dispose();
  }
  fixture.manifest['schema'] = 'pipeline.v2.1';
  await File(p.join(fixture.root.path, name)).writeAsBytes(payload);
  (fixture.manifest['files'] as List).add({
    'path': name,
    'kind': 'media',
    'sha256': digest,
    'bytes': payload.length,
  });
  await fixture.writeShard('entries', fixture.entries);
  if (withPlain) await fixture.writeShard('items', fixture.items);
  await fixture.resignDatabase();
  return fixture.root;
}
