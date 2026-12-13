import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_backup_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_frozen_media_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_runtime_selection_v2.dart';
import '../integration_test/support/lexicon_runtime_session.dart';
import 'support/lexicon_package_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late LexiconRuntimeSession session;
  late String backup;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('lx-select-');
    await File(
      p.join(root.path, '.practice-process-test'),
    ).writeAsString('test');
    final seed = await LexiconPackageFixture.create(p.join(root.path, 'seed'));
    session = await LexiconRuntimeSession.open(
      root.path,
      packagePath: seed.root.path,
    );
    session.database.setSetting('restore-test', 'saved');
    final output = await Directory(p.join(root.path, 'output')).create();
    backup = (await session.catalog.backupApplication(output.path)).directory;
    session.database.setSetting('restore-test', 'current');
  });
  tearDown(() async {
    await session.close();
    await root.delete(recursive: true);
  });

  test(
    'startup reclaims abandoned review work and preserves live and historical restores',
    () async {
      final runtime = session.runtimeSelection;
      final historical = await runtime.prepare(backup, sessionBound: true);
      final request = const Uuid().v4();
      expect(await runtime.confirm(historical, request), 2);
      final selected = await runtime.prepare(backup);
      expect(await runtime.confirm(selected, const Uuid().v4()), 3);

      final abandoned = await runtime.prepare(backup);
      final durable = await runtime.prepare(backup);
      final active = await runtime.prepare(backup, sessionBound: true);
      final stagedToken = 'a' * 32;
      final detachedToken = 'b' * 32;
      String token(String directory) => p.basename(directory).substring(2);
      File registerAbandoned(String token) =>
          File(p.join(runtime.restoreRoot, '.review-$token.lock'))
            ..createSync();
      final markers = [
        registerAbandoned(token(historical.directory)),
        registerAbandoned(token(abandoned.directory)),
        registerAbandoned(stagedToken),
        registerAbandoned(detachedToken),
      ];
      final staged = Directory(
        p.join(runtime.restoreRoot, '.review-$stagedToken.stage'),
      )..createSync();
      final detached = Directory(
        p.join(runtime.restoreRoot, '.review-$detachedToken.discarded'),
      )..createSync();
      File(p.join(staged.path, 'partial.sqlite')).writeAsStringSync('fixture');
      File(
        p.join(detached.path, 'discarded.sqlite'),
      ).writeAsStringSync('fixture');
      try {
        final other = await LexiconRuntimeSelectionV2.open(
          root.path,
          initialDatabasePath: session.database.dbPath,
          initialContentRoot: runtime.current.contentRoot,
        );
        expect((await other.openLocation()).generation, 3);
        expect(
          markers.map((marker) => marker.existsSync()),
          everyElement(false),
        );
        expect(Directory(abandoned.directory).existsSync(), isFalse);
        expect(staged.existsSync(), isFalse);
        expect(detached.existsSync(), isFalse);
        expect(Directory(durable.directory).existsSync(), isTrue);
        expect(Directory(active.directory).existsSync(), isTrue);
        await other.discardPreview(active);
        expect(Directory(active.directory).existsSync(), isTrue);
        expect(await other.confirm(historical, request), 2);
      } finally {
        await runtime.discardPreview(active);
      }
      expect(Directory(active.directory).existsSync(), isFalse);
    },
  );

  test(
    'preview is inert; confirmation reopens selected copy with source and safety snapshot retained',
    () async {
      final runtime = session.runtimeSelection;
      final original = session.database.dbPath;
      final preview = await runtime.prepare(backup);
      expect(runtime.current.generation, 1);
      expect(preview.words, 1);
      expect(preview.packages, 1);
      final checked = await inspectLexiconRestoredApplicationV2(
        preview.directory,
        runtime.current.generation,
      );
      expect(
        (
          preview.databaseSha256,
          preview.expectedGeneration,
          preview.books,
          preview.words,
          preview.packages,
        ),
        (
          checked.databaseSha256,
          checked.expectedGeneration,
          checked.books,
          checked.words,
          checked.packages,
        ),
      );
      // Confirmation uses the reviewed copy even if the source becomes invalid.
      await File(p.join(backup, 'manifest.json')).writeAsString('{}');
      await runtime.ensureSafetyRoot();
      await runtime.confirm(
        preview,
        const Uuid().v4(),
        beforeCommit: () async {
          await session.catalog.backupApplication(runtime.safetyRoot);
        },
      );
      expect(session.database.getSetting('restore-test'), 'current');
      expect(await File(original).exists(), true);
      final safety = (await Directory(
        runtime.safetyRoot,
      ).list().toList()).whereType<Directory>().single;
      await verifyLexiconApplicationBackupV2(safety.path);
      final savedDb = sqlite3.open(
        p.join(safety.path, 'application.sqlite'),
        mode: OpenMode.readOnly,
      );
      expect(
        savedDb
            .select("SELECT value FROM settings WHERE key='restore-test'")
            .single['value'],
        'current',
      );
      savedDb.dispose();
      await session.close();
      session = await LexiconRuntimeSession.open(root.path);
      expect(
        session.database.dbPath,
        p.join(preview.directory, 'application.sqlite'),
      );
      expect(session.database.getSetting('restore-test'), 'saved');
      expect(session.runtimeSelection.current.generation, 2);
    },
  );

  test(
    'failed current safety backup never selects; same request retries exactly once',
    () async {
      final runtime = session.runtimeSelection;
      final preview = await runtime.prepare(backup);
      final request = const Uuid().v4();
      await expectLater(
        runtime.confirm(
          preview,
          request,
          beforeCommit: () async {
            throw StateError('backup failed');
          },
        ),
        throwsStateError,
      );
      expect(runtime.current.generation, 1);
      var backups = 0;
      Future<void> before() async {
        backups++;
      }

      expect(await runtime.confirm(preview, request, beforeCommit: before), 2);
      expect(await runtime.confirm(preview, request, beforeCommit: before), 2);
      expect(backups, 1);
      final other = await runtime.prepare(backup);
      await expectLater(runtime.confirm(other, request), throwsStateError);
      expect(runtime.current.generation, 2);
    },
  );

  test(
    'stale generation and tampered reviewed DB cannot change selection',
    () async {
      final runtime = session.runtimeSelection;
      final first = await runtime.prepare(backup);
      final stale = await runtime.prepare(backup);
      await runtime.confirm(first, const Uuid().v4());
      await expectLater(
        runtime.confirm(stale, const Uuid().v4()),
        throwsStateError,
      );
      final altered = await runtime.prepare(backup);
      final db = sqlite3.open(p.join(altered.directory, 'application.sqlite'));
      db.execute(
        "UPDATE settings SET value='tampered' WHERE key='restore-test'",
      );
      db.dispose();
      await expectLater(
        runtime.confirm(altered, const Uuid().v4()),
        throwsStateError,
      );
      expect(runtime.current.generation, 2);
    },
  );

  test(
    'restored sidecar is refused; selected missing DB never silently falls back',
    () async {
      final runtime = session.runtimeSelection;
      final preview = await runtime.prepare(backup);
      final sidecar = File(p.join(preview.directory, 'application.sqlite-wal'));
      await sidecar.writeAsString('unexpected');
      await expectLater(
        runtime.confirm(preview, const Uuid().v4()),
        throwsStateError,
      );
      await sidecar.delete();
      await runtime.confirm(preview, const Uuid().v4());
      await File(
        p.join(preview.directory, 'application.sqlite'),
      ).rename(p.join(preview.directory, 'retained.sqlite'));
      await expectLater(
        LexiconRuntimeSession.open(root.path),
        throwsA(isA<Exception>()),
      );
      expect(session.database.getSetting('restore-test'), 'current');
    },
  );

  test(
    'copy changed while safety backup runs is rejected before selection',
    () async {
      final runtime = session.runtimeSelection;
      final preview = await runtime.prepare(backup);
      await expectLater(
        runtime.confirm(
          preview,
          const Uuid().v4(),
          beforeCommit: () async {
            final db = sqlite3.open(
              p.join(preview.directory, 'application.sqlite'),
            );
            db.execute(
              "UPDATE settings SET value='late change' WHERE key='restore-test'",
            );
            db.dispose();
          },
        ),
        throwsStateError,
      );
      expect(runtime.current.generation, 1);
    },
  );

  test('same-size shard changes during safety backup are rejected', () async {
    final runtime = session.runtimeSelection;
    final preview = await runtime.prepare(backup);
    final shard = Directory(p.join(preview.directory, 'content'))
        .listSync(recursive: true)
        .whereType<File>()
        .singleWhere((file) => p.basename(file.path) == 'items-00000.jsonl.gz');
    final expected = await shard.readAsBytes();
    final request = const Uuid().v4();
    await expectLater(
      runtime.confirm(
        preview,
        request,
        beforeCommit: () async {
          final different = [...expected];
          different.last ^= 1;
          await shard.writeAsBytes(different);
        },
      ),
      throwsFormatException,
    );
    expect(runtime.current.generation, 1);
    await shard.writeAsBytes(expected);
    expect(await runtime.confirm(preview, request), 2);
  });

  test(
    'same-size frozen bytes changed before selection are rejected',
    () async {
      final directory = session.catalog.installer.root;
      final bytes = [0, 1, 2, 3];
      final digest = sha256.convert(bytes).toString();
      final original = File(lexiconFrozenMediaPathV2(directory, digest));
      await original.parent.create();
      await original.writeAsBytes(bytes);
      final db = session.database.isolatedConnection;
      if (!hasLexiconFrozenMediaV2(db)) createLexiconFrozenMediaSchemaV2(db);
      db.execute('INSERT INTO v2_frozen_media VALUES (?,?,?,?,?,?)', [
        1,
        session.catalog.installedBookVersions().keys.single,
        'file',
        'fixture://portable-backup',
        digest,
        bytes.length,
      ]);
      final withMedia = await session.catalog.backupApplication(
        p.join(root.path, 'output'),
      );
      final runtime = session.runtimeSelection;
      final preview = await runtime.prepare(withMedia.directory);
      final staged = File(
        lexiconFrozenMediaPathV2(p.join(preview.directory, 'content'), digest),
      );
      await expectLater(
        runtime.confirm(
          preview,
          const Uuid().v4(),
          beforeCommit: () async {
            await staged.writeAsBytes(bytes.reversed.toList());
          },
        ),
        throwsStateError,
      );
      expect(runtime.current.generation, 1);
      expect(await original.readAsBytes(), bytes);
    },
  );

  test('ledger escape is refused without touching external database', () async {
    final ledger = sqlite3.open(p.join(root.path, 'lexicon-runtime.sqlite'));
    ledger.execute(
      "UPDATE runtime_selections SET database_path='../outside.sqlite'",
    );
    ledger.dispose();
    await expectLater(LexiconRuntimeSession.open(root.path), throwsStateError);
    expect(session.database.getSetting('restore-test'), 'current');
  });
}
