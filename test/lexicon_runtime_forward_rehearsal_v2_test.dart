import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_runtime_selection_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_preparation_v2.dart';

import 'support/lexicon_shadow_process_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late LexiconRuntimeSelectionV2 runtime;
  late String source, legacyContent, job, candidate, ledger;

  Future<LexiconRuntimeSelectionV2> reopen() => LexiconRuntimeSelectionV2.open(
    root.path,
    initialDatabasePath: source,
    initialContentRoot: legacyContent,
    initialLegacyRehearsal: true,
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('lrf-');
    await File(p.join(root.path, '.practice-process-test')).create();
    legacyContent = (await Directory(
      p.join(root.path, 'legacy'),
    ).create()).path;
    final fixture = await createShadowProcessFixture(root.path);
    source = fixture['source'] as String;
    job = fixture['job'] as String;
    candidate = p.join(job, 'application.sqlite');
    ledger = p.join(root.path, 'lexicon-runtime.sqlite');
    _edit(source, 'PRAGMA journal_mode=DELETE');
    runtime = await reopen();
  });
  tearDown(() async => root.delete(recursive: true));

  test(
    'requires completion and replays a selection after canonical writes',
    () async {
      await expectLater(runtime.prepareForwardRehearsal(job), throwsStateError);
      final initial = await runtime.openLocation();
      expect(initial.databasePath, source);
      expect(initial.isLegacyRehearsal, isTrue);
      await resumeLexiconShadowAdoptionV2(job);
      final preview = await runtime.prepareForwardRehearsal(job);
      expect(preview.expectedGeneration, 1);
      expect(runtime.current.generation, 1);
      final request = const Uuid().v4();
      expect(await runtime.confirmForwardRehearsal(preview, request), 2);
      final selected = await reopen();
      final location = await selected.openLocation();
      expect(location.isLegacyRehearsal, isFalse);
      expect(location.isRollbackRehearsal, isFalse);
      expect(location.databasePath, candidate);
      final lease = await selected.acquireRehearsalRuntime();
      try {
        final database = await AppDatabaseService.openIsolated(candidate);
        try {
          database.setSetting('forward-rehearsal-write', 'committed');
        } finally {
          database.dispose();
        }
      } finally {
        lease.close();
      }
      expect(await selected.confirmForwardRehearsal(preview, request), 2);
      expect((await selected.openLocation()).generation, 2);
      await expectLater(
        selected.confirmForwardRehearsal(preview, const Uuid().v4()),
        throwsA(
          isStateError.having(
            (error) => error.message,
            'message',
            contains('generation changed'),
          ),
        ),
      );
      final manifest = File(p.join(job, 'adoption.json'));
      await manifest.writeAsString('\n', mode: FileMode.append);
      await expectLater(selected.openLocation(), throwsStateError);
    },
  );

  test(
    'changed source fails the lineage check without replacing the pointer',
    () async {
      await resumeLexiconShadowAdoptionV2(job);
      final preview = await runtime.prepareForwardRehearsal(job);
      _edit(source, "UPDATE process_sentinel SET value=x'11'");
      await expectLater(
        runtime.confirmForwardRehearsal(preview, const Uuid().v4()),
        throwsA(
          isStateError.having(
            (error) => error.message,
            'message',
            contains('Shadow input changed'),
          ),
        ),
      );
      expect((await runtime.openLocation()).databasePath, source);
    },
  );

  test('unrelated candidate data cannot pass even at first review', () async {
    await resumeLexiconShadowAdoptionV2(job);
    _edit(candidate, "UPDATE process_sentinel SET value=x'22'");
    await expectLater(
      runtime.prepareForwardRehearsal(job),
      throwsA(
        isStateError.having(
          (error) => error.message,
          'message',
          contains('Unrelated application data'),
        ),
      ),
    );
    expect(runtime.current.generation, 1);
  });

  test(
    'a byte-identical copy cannot replace the reviewed source path',
    () async {
      await resumeLexiconShadowAdoptionV2(job);
      final copy = await File(source).copy(p.join(root.path, 'other.sqlite'));
      _edit(
        ledger,
        "UPDATE runtime_selections SET database_path='other.sqlite'",
      );
      await expectLater(
        runtime.prepareForwardRehearsal(job),
        throwsA(
          isStateError.having(
            (error) => error.message,
            'message',
            contains('belongs to another source'),
          ),
        ),
      );
      expect((await runtime.openLocation()).databasePath, copy.path);
      expect(runtime.current.generation, 1);
    },
  );

  test(
    'live runtime and failed receipt insert preserve the legacy generation',
    () async {
      await resumeLexiconShadowAdoptionV2(job);
      final preview = await runtime.prepareForwardRehearsal(job);
      final request = const Uuid().v4();
      final lease = await runtime.acquireRehearsalRuntime();
      try {
        await expectLater(
          runtime.confirmForwardRehearsal(preview, request),
          throwsA(isA<SqliteException>()),
        );
      } finally {
        lease.close();
      }
      _edit(ledger, '''
      CREATE TABLE runtime_rehearsal_forwards(
        generation INTEGER PRIMARY KEY REFERENCES runtime_selections(generation),
        source_sha256 TEXT NOT NULL,manifest_sha256 TEXT NOT NULL);
      CREATE TRIGGER fail_forward BEFORE INSERT ON runtime_rehearsal_forwards
      BEGIN SELECT RAISE(ABORT,'forward receipt failed'); END;
    ''');
      await expectLater(
        runtime.confirmForwardRehearsal(preview, request),
        throwsA(isA<SqliteException>()),
      );
      expect((await (await reopen()).openLocation()).generation, 1);
      _edit(ledger, 'DROP TRIGGER fail_forward');
      expect(await runtime.confirmForwardRehearsal(preview, request), 2);
    },
  );
}

void _edit(String path, String sql) {
  final db = sqlite3.open(path, mode: OpenMode.readWrite);
  try {
    db.execute(sql);
  } finally {
    db.dispose();
  }
}
