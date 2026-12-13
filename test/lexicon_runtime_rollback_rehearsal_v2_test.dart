import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_restore_preview_v2.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_session_writer.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_runtime_selection_v2.dart';

import '../integration_test/support/lexicon_rollback_process_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late Map<String, Object?> fixture;
  late LexiconRuntimeSelectionV2 runtime;
  late String canonical, candidate, ledger;

  Future<LexiconRuntimeSelectionV2> reopen() => LexiconRuntimeSelectionV2.open(
    root.path,
    initialDatabasePath: canonical,
    initialContentRoot: p.join(p.dirname(canonical), 'content'),
  );

  void edit(String path, String sql) {
    final database = sqlite3.open(path, mode: OpenMode.readWrite);
    try {
      database.execute(sql);
    } finally {
      database.dispose();
    }
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('lrr-');
    await File(p.join(root.path, '.practice-process-test')).create();
    fixture = await prepareRollbackProcessFixture(root.path);
    canonical = fixture['canonical'] as String;
    candidate = fixture['candidate'] as String;
    ledger = p.join(root.path, 'lexicon-runtime.sqlite');
    runtime = await reopen();
  });
  tearDown(() async => root.delete(recursive: true));

  test(
    'review is inert and one receipt selects a writable rollback on reopen',
    () async {
      final preview = await runtime.prepareRollbackRehearsal(candidate);
      expect(preview.expectedGeneration, 1);
      expect(preview.sourceSha256, fixture['canonicalSha256']);
      expect((await runtime.openLocation()).databasePath, canonical);
      final request = const Uuid().v4();
      expect(await runtime.confirmRollbackRehearsal(preview, request), 2);
      final selected = await reopen();
      final lease = await selected.acquireRehearsalRuntime();
      try {
        final location = await selected.openLocation();
        expect(location.generation, 2);
        expect(location.isRollbackRehearsal, true);
        expect(location.contentRoot, p.join(candidate, 'content'));
        final app = await AppDatabaseService.openIsolated(
          location.databasePath,
        );
        try {
          app.setSetting('rollback-rehearsal-write', 'committed');
        } finally {
          app.dispose();
        }
      } finally {
        lease.close();
      }
      expect(await selected.confirmRollbackRehearsal(preview, request), 2);
      expect((await selected.openLocation()).generation, 2);
      expect(await rollbackFileSha256(canonical), preview.sourceSha256);
      expect(
        await rollbackFileSha256(p.join(candidate, 'canonical.sqlite')),
        preview.sourceSha256,
      );
      final wrong = LexiconRollbackRehearsalPreviewV2(
        directory: candidate,
        expectedGeneration: 1,
        sourceSha256: 'another',
        databaseSha256: preview.databaseSha256,
        manifestSha256: preview.manifestSha256,
      );
      await expectLater(
        selected.confirmRollbackRehearsal(wrong, request),
        throwsStateError,
      );
      await expectLater(selected.prepare(candidate), throwsStateError);
    },
  );

  test(
    'confirmation refuses while a cooperating runtime owns the root',
    () async {
      final preview = await runtime.prepareRollbackRehearsal(candidate);
      final lease = await runtime.acquireRehearsalRuntime();
      try {
        await expectLater(
          runtime.confirmRollbackRehearsal(preview, const Uuid().v4()),
          throwsA(isA<SqliteException>()),
        );
        expect(runtime.current.generation, 1);
      } finally {
        lease.close();
      }
      expect(
        await runtime.confirmRollbackRehearsal(preview, const Uuid().v4()),
        2,
      );
    },
  );

  test('a live writer on the source also prevents confirmation', () async {
    final preview = await runtime.prepareRollbackRehearsal(candidate);
    final writer = await PracticeSessionWriter.open(
      path: canonical,
      backupPath: fixture['legacy'] as String,
    );
    try {
      await expectLater(
        runtime.confirmRollbackRehearsal(preview, const Uuid().v4()),
        throwsA(isA<SqliteException>()),
      );
      expect(runtime.current.generation, 1);
    } finally {
      await writer.close();
    }
  });

  test(
    'changed sealed source and stale generation fail before publication',
    () async {
      final preview = await runtime.prepareRollbackRehearsal(candidate);
      edit(
        canonical,
        "INSERT INTO settings(key,value) VALUES('newer-source','kept')",
      );
      await expectLater(
        runtime.confirmRollbackRehearsal(preview, const Uuid().v4()),
        throwsStateError,
      );
      expect(runtime.current.generation, 1);
      edit(ledger, '''
      INSERT INTO runtime_selections
      SELECT 2,database_path,content_root,NULL,NULL,NULL FROM runtime_selections WHERE generation=1
    ''');
      await expectLater(
        runtime.confirmRollbackRehearsal(preview, const Uuid().v4()),
        throwsA(
          isStateError.having(
            (e) => e.message,
            'message',
            contains('generation changed'),
          ),
        ),
      );
      expect(runtime.current.generation, 2);
      expect(runtime.current.isRollbackRehearsal, false);
    },
  );

  test(
    'failure writing rollback metadata rolls back the pointer and can retry',
    () async {
      final preview = await runtime.prepareRollbackRehearsal(candidate);
      edit(ledger, '''
      CREATE TABLE runtime_rehearsal_rollbacks(
        generation INTEGER PRIMARY KEY REFERENCES runtime_selections(generation),
        source_sha256 TEXT NOT NULL,manifest_sha256 TEXT NOT NULL);
      CREATE TRIGGER fail_metadata BEFORE INSERT ON runtime_rehearsal_rollbacks
      BEGIN SELECT RAISE(ABORT,'metadata write failed'); END;
    ''');
      final request = const Uuid().v4();
      await expectLater(
        runtime.confirmRollbackRehearsal(preview, request),
        throwsA(isA<SqliteException>()),
      );
      expect((await reopen()).current.generation, 1);
      edit(ledger, 'DROP TRIGGER fail_metadata');
      expect(await runtime.confirmRollbackRehearsal(preview, request), 2);
    },
  );

  test(
    'candidate mutation, removed root marker and changed selected manifest fail closed',
    () async {
      final preview = await runtime.prepareRollbackRehearsal(candidate);
      final manifest = File(p.join(candidate, 'rollback.json'));
      final original = await manifest.readAsString();
      final request = const Uuid().v4();
      await manifest.writeAsString('$original\n');
      await expectLater(
        runtime.confirmRollbackRehearsal(preview, request),
        throwsStateError,
      );
      expect(runtime.current.generation, 1);
      await manifest.writeAsString(original);
      final marker = File(p.join(root.path, '.practice-process-test'));
      final savedMarker = await marker.rename(
        p.join(root.path, 'marker-retained'),
      );
      await expectLater(
        runtime.confirmRollbackRehearsal(preview, request),
        throwsA(isA<Exception>()),
      );
      await savedMarker.rename(marker.path);
      expect(await runtime.confirmRollbackRehearsal(preview, request), 2);
      await manifest.writeAsString('$original\n');
      await expectLater(runtime.openLocation(), throwsStateError);
    },
  );
}
