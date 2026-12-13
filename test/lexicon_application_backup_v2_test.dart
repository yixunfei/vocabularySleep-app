import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_application_backup_v2.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/reading_material.dart';
import 'package:vocabulary_sleep_app/src/models/reading_progress.dart';
import 'package:vocabulary_sleep_app/src/models/study_sense_snapshot.dart';
import 'package:vocabulary_sleep_app/src/repositories/reading_library_store.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_session_writer.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_backup_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/utils/play_config_api_key_persistence.dart';

import 'support/lexicon_package_fixture.dart';
import 'support/lexicon_update_fixture.dart';
import 'test_support/pinned_practice_ui_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PinnedPracticeUiHarness h;
  late Directory output;
  late Directory restores;
  setUp(() async {
    h = PinnedPracticeUiHarness();
    await h.setUp();
    output = await Directory(p.join(h.temp.path, 'backups')).create();
    restores = await Directory(p.join(h.temp.path, 'restores')).create();
  });
  tearDown(() => h.tearDown());
  int book() => h.words.first.wordbookId;
  Future<void> update() async {
    final f = await createLexiconUpdateFixture(
      p.join(h.temp.path, 'next'),
      h.fixture,
      [1, 4],
    );
    await h.catalog.updateBook(
      f.root.path,
      wordbookId: book(),
      expectedGeneration: 1,
      requestId: const Uuid().v4(),
    );
  }

  Future<LexiconApplicationBackupV2> backup() =>
      h.catalog.backupApplication(output.path);
  Future<String> digest(String path) async =>
      (await sha256.bind(File(path).openRead()).first).toString();
  Map<String, List<String>> allRows(Database db) => {
    for (final row in db.select(
      "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' AND name<>'v2_content_meta' ORDER BY name",
    ))
      row['name'] as String:
          db
              .select('SELECT * FROM "${row['name']}"')
              .map((r) => jsonEncode(Map.of(r)))
              .toList()
            ..sort(),
  };
  Future<void> resignDb(LexiconApplicationBackupV2 value) async {
    final file = File(p.join(value.directory, 'manifest.json'));
    final raw = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    raw['database']['sha256'] = await digest(value.databasePath);
    raw['database']['bytes'] = await File(value.databasePath).length();
    await file.writeAsString(jsonEncode(raw));
  }

  test('restore preview rejects triggers on content-root metadata', () async {
    final value = await backup();
    final db = sqlite3.open(value.databasePath);
    try {
      db.execute('''
        CREATE TRIGGER rewrite_setting AFTER UPDATE OF root ON v2_content_meta
        BEGIN
          INSERT INTO settings(key,value) VALUES ('unexpected-setting','modified');
        END
      ''');
    } finally {
      db.dispose();
    }
    await resignDb(value);
    await expectLater(
      prepareLexiconApplicationRestoreV2(
        backupDirectory: value.directory,
        outputRoot: restores.path,
        expectedGeneration: 1,
      ),
      throwsFormatException,
    );
    expect(
      restores.listSync().where((e) => p.basename(e.path).startsWith('r-')),
      isEmpty,
    );
  });

  test(
    'portable preview preserves local reading with a pre-reading backup',
    () async {
      final old = await backup();
      final legacy = sqlite3.open(old.databasePath);
      try {
        legacy.execute('DROP TABLE ${ReadingLibraryStore.indexTable}');
        legacy.execute('DROP TABLE ${ReadingLibraryStore.table}');
        legacy.execute('DROP TABLE ${ReadingLibraryStore.draftTable}');
      } finally {
        legacy.dispose();
      }
      await resignDb(old);
      final material = ReadingMaterial(
        id: const Uuid().v4(),
        createdAt: DateTime.now(),
        source: ReadingMaterialSource.template,
        title: 'Train notice',
        language: 'en',
        targets: const [
          StudySenseSnapshot(
            wordbookId: 1,
            identity: 'local',
            senseIndex: 0,
            word: 'train',
            meaning: '火车',
          ),
        ],
        paragraphs: [
          ReadingParagraph(const [
            ReadingSpan('The '),
            ReadingSpan('train', target: 0),
            ReadingSpan(' is here.'),
          ]),
        ],
      );
      h.database.readingLibrary.save(
        material,
        progress: ReadingProgress(status: ReadingStatus.finished),
      );
      final drafts = h.database.readingLibrary;
      final first = drafts.saveDraft('test uncommitted draft');
      final second = drafts.saveDraft('another uncommitted draft');
      final full = await backup();
      expect(drafts.loadDraft(id: first.id)?.payload, 'test uncommitted draft');
      expect(
        drafts.loadDraft(id: second.id)?.payload,
        'another uncommitted draft',
      );
      final saved = sqlite3.open(full.databasePath, mode: OpenMode.readOnly);
      try {
        expect(
          ReadingLibraryStore(saved).load(material.id)!.progress.status,
          ReadingStatus.finished,
        );
        expect(ReadingLibraryStore(saved).draft(), isNull);
        expect(ReadingLibraryStore(saved).draftCount, 0);
      } finally {
        saved.dispose();
      }
      final preview = await prepareLexiconApplicationRestoreV2(
        backupDirectory: old.directory,
        outputRoot: restores.path,
        expectedGeneration: 1,
        currentDatabasePath: h.database.dbPath,
      );
      expect(preview.readings, 1);
      expect(preview.currentReadingDigest, isNotNull);
      final reopened = await AppDatabaseService.openIsolated(
        p.join(preview.directory, 'application.sqlite'),
      );
      try {
        expect(
          reopened.readingLibrary.load(material.id)!.progress.status,
          ReadingStatus.finished,
        );
      } finally {
        reopened.dispose();
      }
    },
  );

  test(
    'whole database and retained packages restore independently with history and current content',
    () async {
      final saved = await h.pin();
      final controller = await h.state.openPinnedPracticeSession(
        saved.sessionId,
      );
      await controller.prepare();
      await controller.submit(
        PracticeSessionSubmission(
          question: controller.question!,
          entry: controller.currentWord!,
          remembered: true,
          createdAt: DateTime.now(),
          recoveryView: saved.view,
          contentSnapshotId: saved.contentSnapshot.id,
        ),
      );
      await controller.close();
      await h.state.closePracticePersistence();
      h.database.upsertWord(
        h.database.getSpecialWordbook('favorites')!.id,
        h.words[1].toPayload(),
      );
      await update();
      h.database.setSetting('backup-round-trip', 'WAL state');
      final before = allRows(h.sql);
      final originalRoot = h.catalog.installer.root;
      final originalManifest = await digest(
        p.join(
          originalRoot,
          'versions',
          h.fixture.manifest['book']['book_id'] as String,
          h.sql
                  .select('SELECT package_id FROM v2_app_books')
                  .single['package_id']
              as String,
          'manifest.json',
        ),
      );
      final value = await backup();
      expect(value.packageCount, 2);
      expect(allRows(h.sql), before);
      final restored = await restoreLexiconApplicationBackupV2(
        backupDirectory: value.directory,
        outputRoot: restores.path,
      );
      final copy = sqlite3.open(restored.databasePath, mode: OpenMode.readOnly);
      expect(allRows(copy), before);
      expect(
        copy.select('SELECT root FROM v2_content_meta').single['root'],
        restored.contentRoot,
      );
      expect(copy.select('PRAGMA foreign_key_check'), isEmpty);
      copy.dispose();
      final db = await AppDatabaseService.openIsolated(restored.databasePath);
      final catalog = await LexiconApplicationCatalogV2.open(
        db,
        restored.contentRoot,
      );
      try {
        expect(db.getSetting('backup-round-trip'), 'WAL state');
        expect(db.getWordsLite(book()), hasLength(2));
        expect(
          (await catalog.hydrate(h.words[1], fieldLabel: (s) => s))!.word,
          'beta',
        );
        final history = await catalog.readPracticeContent(
          saved.contentSnapshot.id,
          offset: 0,
          limit: 3,
          fieldLabel: (s) => s,
        );
        expect(history.map((x) => x.word.word), ['alpha', 'beta', 'gamma']);
        expect(db.getWordMemoryProgress(h.words.first.id!)!.timesCorrect, 1);
        expect(catalog.bookGeneration(book()), 2);
        expect(
          h.sql.select('SELECT root FROM v2_content_meta').single['root'],
          originalRoot,
        );
        expect(
          await digest(
            p.join(
              originalRoot,
              'versions',
              h.fixture.manifest['book']['book_id'] as String,
              h.sql
                      .select('SELECT package_id FROM v2_app_books')
                      .single['package_id']
                  as String,
              'manifest.json',
            ),
          ),
          originalManifest,
        );
      } finally {
        await catalog.close();
        db.dispose();
      }
      expect(
        (await verifyLexiconApplicationBackupV2(
          value.directory,
        )).databaseSha256,
        value.databaseSha256,
      );
    },
  );

  test(
    'concurrent update after snapshot cannot mix its database and package inventory',
    () async {
      final value = await createLexiconApplicationBackupInWorkerV2(
        databasePath: h.database.dbPath,
        contentRoot: h.catalog.installer.root,
        outputRoot: output.path,
        onSnapshot: update,
      );
      expect(value.packageCount, 1);
      expect(h.catalog.bookGeneration(book()), 2);
      final db = sqlite3.open(value.databasePath, mode: OpenMode.readOnly);
      expect(
        db.select('SELECT generation FROM v2_app_books').single['generation'],
        1,
      );
      expect(
        db.select('SELECT word_count FROM wordbooks WHERE id=?', [
          book(),
        ]).single['word_count'],
        3,
      );
      db.dispose();
      expect(
        (await verifyLexiconApplicationBackupV2(value.directory)).packageCount,
        1,
      );
    },
  );

  test(
    'database tampering and unsupported schema fail before restore publication',
    () async {
      final value = await backup();
      final db = sqlite3.open(value.databasePath);
      db.execute('UPDATE v2_app_catalog_meta SET version=999');
      db.dispose();
      await expectLater(
        restoreLexiconApplicationBackupV2(
          backupDirectory: value.directory,
          outputRoot: restores.path,
        ),
        throwsA(isA<FormatException>()),
      );
      expect(restores.listSync(), isEmpty);
      await resignDb(value);
      await expectLater(
        verifyLexiconApplicationBackupV2(value.directory),
        throwsStateError,
      );
    },
  );

  test(
    'a database with a trigger that suppresses the root change is not published',
    () async {
      final value = await backup();
      final db = sqlite3.open(value.databasePath);
      try {
        db.execute('''
          CREATE TRIGGER keep_original_root BEFORE UPDATE OF root
          ON v2_content_meta BEGIN SELECT RAISE(IGNORE); END
        ''');
      } finally {
        db.dispose();
      }
      await resignDb(value);
      await expectLater(
        restoreLexiconApplicationBackupV2(
          backupDirectory: value.directory,
          outputRoot: restores.path,
        ),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            'Unsafe restore content metadata',
          ),
        ),
      );
      expect(
        restores.listSync().map((entity) => p.basename(entity.path)),
        everyElement(startsWith('.r-')),
      );
    },
  );

  test(
    'missing or corrupted retained package blocks publication even if active content is intact',
    () async {
      await update();
      final packages = h.sql.select(
        'SELECT * FROM v2_content_packages ORDER BY package_id',
      );
      final active = h.sql
          .select('SELECT package_id FROM v2_app_books')
          .single['package_id'];
      final old = packages.firstWhere((r) => r['package_id'] != active);
      final oldFile = File(
        p.join(
          h.catalog.installer.root,
          'versions',
          old['book_id'] as String,
          old['package_id'] as String,
          'content.sqlite',
        ),
      );
      final bytes = await oldFile.readAsBytes();
      await oldFile.writeAsString('corrupted');
      await expectLater(backup(), throwsA(isA<FormatException>()));
      expect(output.listSync().where((e) => e.path.endsWith('.lxb')), isEmpty);
      await oldFile.writeAsBytes(bytes);

      final shard = oldFile.parent.listSync().whereType<File>().firstWhere(
        (file) => file.path.endsWith('.jsonl.gz'),
      );
      final original = await shard.readAsBytes();
      final corrupt = [...original];
      corrupt[corrupt.length - 1] ^= 1;
      await shard.writeAsBytes(corrupt);
      await expectLater(backup(), throwsA(isA<FormatException>()));
      expect(output.listSync().where((e) => e.path.endsWith('.lxb')), isEmpty);
      await shard.writeAsBytes(original);
      expect((await backup()).packageCount, 2);
    },
  );

  test(
    'manifest cannot omit packages, escape paths or change format',
    () async {
      final value = await backup();
      final file = File(p.join(value.directory, 'manifest.json'));
      final original = await file.readAsString();
      for (final mutation in <void Function(Map<String, dynamic>)>[
        (m) => m['packages'] = [],
        (m) => m['database']['path'] = '../app.sqlite',
        (m) => m['format'] = 'unknown',
      ]) {
        final raw = jsonDecode(original) as Map<String, dynamic>;
        mutation(raw);
        await file.writeAsString(jsonEncode(raw));
        await expectLater(
          verifyLexiconApplicationBackupV2(value.directory),
          throwsA(isA<FormatException>()),
        );
      }
    },
  );

  test(
    'active practice writer rejects backup and closing it permits retry',
    () async {
      final safety = await h.database.createSafetyBackup();
      final writer = await PracticeSessionWriter.open(
        path: h.database.dbPath,
        backupPath: safety,
      );
      try {
        expect(
          h.sql.select('SELECT * FROM practice_writer_lease'),
          hasLength(1),
        );
        await expectLater(backup(), throwsStateError);
        expect(
          output.listSync().where((e) => e.path.endsWith('.lxb')),
          isEmpty,
        );
      } finally {
        await writer.close();
      }
      expect((await backup()).packageCount, 1);
    },
  );

  test(
    'credential policy matches safety snapshots and malformed settings fail closed',
    () async {
      final config = jsonEncode({
        'tts': {'apiKey': 'secret-for-backup-test', 'voice': 'preserved'},
        'asr': {'apiKey': 'asr-secret'},
        'voiceInput': {'apiKey': 'voice-secret'},
      });
      h.database.setSetting(playConfigSettingKey, config);
      final value = await backup();
      final db = sqlite3.open(value.databasePath, mode: OpenMode.readOnly);
      expect(
        db.select('SELECT value FROM settings WHERE key=?', [
          playConfigSettingKey,
        ]).single['value'],
        stripPlayConfigApiKeysFromRaw(config),
      );
      db.dispose();
      expect(
        utf8.decode(
          await File(value.databasePath).readAsBytes(),
          allowMalformed: true,
        ),
        isNot(contains('secret-for-backup-test')),
      );
      expect(h.database.getSetting(playConfigSettingKey), config);
      h.database.setSetting(playConfigSettingKey, 'malformed');
      await expectLater(backup(), throwsStateError);
    },
  );

  test('catalog close waits for backup and subsequent calls reject', () async {
    final pending = backup();
    final closing = h.catalog.close();
    final value = await pending;
    await closing;
    expect(
      (await verifyLexiconApplicationBackupV2(value.directory)).packageCount,
      1,
    );
    await expectLater(backup(), throwsStateError);
  });

  test(
    'portable restore does not read the original package root or replace earlier restores',
    () async {
      final value = await backup();
      await h.catalog.close();
      final source = Directory(h.catalog.installer.root);
      final unavailable = p.join(h.temp.path, 'offline-content');
      expect(p.isWithin(h.temp.path, source.path), isTrue);
      expect(p.isWithin(h.temp.path, unavailable), isTrue);
      await source.rename(unavailable);
      final first = await restoreLexiconApplicationBackupV2(
        backupDirectory: value.directory,
        outputRoot: restores.path,
      );
      final originalHash = await digest(first.databasePath);
      final second = await restoreLexiconApplicationBackupV2(
        backupDirectory: value.directory,
        outputRoot: restores.path,
      );
      expect(second.directory, isNot(first.directory));
      expect(await digest(first.databasePath), originalHash);
      final db = await AppDatabaseService.openIsolated(first.databasePath);
      final catalog = await LexiconApplicationCatalogV2.open(
        db,
        first.contentRoot,
      );
      try {
        expect(
          (await catalog.hydrate(h.words.first, fieldLabel: (s) => s))!.word,
          'alpha',
        );
      } finally {
        await catalog.close();
        db.dispose();
      }
    },
  );

  test(
    'content references are checked across files instead of trusting only SQLite FKs',
    () async {
      final revision = h.sql.select(
        'SELECT revision FROM v2_app_word_refs WHERE word_id=?',
        [h.words.first.id],
      ).single['revision'];
      h.sql.execute('UPDATE v2_app_word_refs SET revision=? WHERE word_id=?', [
        '0' * 64,
        h.words.first.id,
      ]);
      expect(h.sql.select('PRAGMA foreign_key_check'), isEmpty);
      await expectLater(backup(), throwsStateError);
      expect(output.listSync().where((e) => e.path.endsWith('.lxb')), isEmpty);
      h.sql.execute('UPDATE v2_app_word_refs SET revision=? WHERE word_id=?', [
        revision,
        h.words.first.id,
      ]);
      await h.pin();
      await h.state.closePracticePersistence();
      h.sql.execute('UPDATE v2_practice_content_items SET revision=?', [
        '0' * 64,
      ]);
      expect(h.sql.select('PRAGMA foreign_key_check'), isEmpty);
      await expectLater(backup(), throwsStateError);
    },
  );

  test('a retained package for a different book cannot own a word', () async {
    final other = await LexiconPackageFixture.create(
      p.join(h.temp.path, 'other-book'),
      sourceBookId: '99999999-9999-4999-8999-999999999999',
    );
    final otherBook = await h.catalog.installNewBook(
      other.root.path,
      name: 'Other book',
      glossLanguage: 'zh',
    );
    final valid = await backup();
    final restored = await restoreLexiconApplicationBackupV2(
      backupDirectory: valid.directory,
      outputRoot: restores.path,
    );
    for (final path in [valid.databasePath, restored.databasePath]) {
      final db = sqlite3.open(path);
      try {
        db.execute('PRAGMA foreign_keys=ON');
        db.execute(
          '''UPDATE v2_app_word_refs SET package_id=(
          SELECT package_id FROM v2_app_books WHERE wordbook_id=?
        ) WHERE word_id=?''',
          [otherBook, h.words.first.id],
        );
        expect(db.select('PRAGMA foreign_key_check'), isEmpty);
      } finally {
        db.dispose();
      }
    }
    await resignDb(valid);
    final crossBookMismatch = throwsA(
      isA<StateError>().having(
        (error) => error.message,
        'message',
        'Backup application content reference mismatch',
      ),
    );
    await expectLater(
      verifyLexiconApplicationBackupV2(valid.directory),
      crossBookMismatch,
    );
    await expectLater(
      inspectLexiconRestoredApplicationV2(restored.directory, 0),
      crossBookMismatch,
    );
  });

  test('backup checks ordinals in a path containing URI punctuation', () async {
    output = await Directory(p.join(h.temp.path, 'backups # %')).create();
    await h.pin();
    await h.state.closePracticePersistence();
    final value = await backup();
    expect(
      (await verifyLexiconApplicationBackupV2(value.directory)).packageCount,
      1,
    );

    final db = sqlite3.open(value.databasePath);
    try {
      db.execute(
        'UPDATE v2_practice_content_items SET ordinal=ordinal+1 '
        'WHERE question_index=0',
      );
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
    } finally {
      db.dispose();
    }
    await resignDb(value);
    await expectLater(
      restoreLexiconApplicationBackupV2(
        backupDirectory: value.directory,
        outputRoot: restores.path,
      ),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          'Backup application content reference mismatch',
        ),
      ),
    );
    expect(restores.listSync(), isEmpty);
  });

  test(
    'verification rejects a rehashed database with credentials or sidecar state',
    () async {
      final value = await backup();
      final db = sqlite3.open(value.databasePath);
      db.execute('INSERT OR REPLACE INTO settings(key,value) VALUES (?,?)', [
        playConfigSettingKey,
        jsonEncode({
          'tts': {'apiKey': 'injected-secret'},
        }),
      ]);
      db.dispose();
      await resignDb(value);
      await expectLater(
        verifyLexiconApplicationBackupV2(value.directory),
        throwsStateError,
      );
      await File('${value.databasePath}-wal').writeAsBytes([0]);
      await expectLater(
        verifyLexiconApplicationBackupV2(value.directory),
        throwsA(isA<FormatException>()),
      );
    },
  );

  test(
    'unmarked databases are rejected without publishing any files',
    () async {
      final path = p.join(h.temp.path, 'unmarked.sqlite');
      sqlite3.open(path).dispose();
      await expectLater(
        createLexiconApplicationBackupV2(
          databasePath: path,
          contentRoot: h.catalog.installer.root,
          outputRoot: output.path,
        ),
        throwsStateError,
      );
      expect(output.listSync(), isEmpty);
    },
  );
}
