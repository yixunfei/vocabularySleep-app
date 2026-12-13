import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/repositories/practice_writer_ownership.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_checkpoint_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_historical_application_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_audit_v2.dart';

import '../integration_test/support/lexicon_rollback_process_fixture.dart';
import 'support/lexicon_historical_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root, output;
  late String source;

  Future<LexiconHistoricalApplicationV2> prepare() =>
      prepareLexiconHistoricalApplicationV2(
        rehearsalRoot: root.path,
        sourcePath: source,
        outputRoot: output.path,
      );
  Future<LexiconHistoricalApplicationV2> verify(String directory) =>
      verifyLexiconHistoricalApplicationV2(
        rehearsalRoot: root.path,
        directory: directory,
      );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('lhu-');
    output = await Directory(p.join(root.path, 'out')).create();
    await File(p.join(root.path, '.practice-process-test')).create();
    source = p.join(root.path, 'original.sqlite');
  });
  tearDown(() async => root.delete(recursive: true));

  for (final version in [7, 9]) {
    test('upgrades the release schema $version on a separate copy', () async {
      await createHistoricalReleaseFixture(source, version);
      final before = await lexiconCheckpointEvidenceV2(source);
      await expectLater(
        AppDatabaseService.openIsolated(source),
        throwsStateError,
      );
      final copy = await prepare();
      expect(copy.sourceVersion, version);
      expect(await lexiconCheckpointEvidenceV2(source), before);
      expect(await lexiconCheckpointEvidenceV2(copy.originalPath), before);
      await File(source).rename(p.join(root.path, 'offline.sqlite'));
      expect((await verify(copy.directory)).databasePath, copy.databasePath);
      _sql(copy.databasePath, (db) {
        expect(db.select('PRAGMA user_version').single.values.single, 10);
        expect(db.select('PRAGMA application_id').single.values.single, 1234);
        expect(_opaqueRow(db), [91, 29, '00FF80', 'FEFE']);
        expect(
          db
              .select("SELECT seq FROM sqlite_sequence WHERE name='words'")
              .single['seq'],
          70,
        );
        expect(
          db
              .select('SELECT entry_uid,sort_index FROM words WHERE id=29')
              .single
              .values,
          version == 7 ? [null, 0] : ['tag-nine-29', 1],
        );
        expect(
          db
              .select('SELECT id FROM downloaded_ambient_sounds')
              .map((row) => row['id']),
          version == 7 ? isEmpty : [63],
        );
      });
      final runtime = p.join(root.path, 'runtime.sqlite');
      await File(copy.databasePath).copy(runtime);
      final app = await AppDatabaseService.openIsolated(runtime);
      try {
        expect(
          app.getWordsLite(historicalBookId).map((row) => row.id),
          historicalWordIds,
        );
        expect(app.getWordsLite(historicalBookId).map((row) => row.meaning), [
          'meaning-0',
          'meaning-1',
        ]);
      } finally {
        app.dispose();
      }
    });

    test('tagged schema $version goes through adoption and rollback', () async {
      final fixture = await prepareRollbackProcessFixture(
        root.path,
        historicalVersion: version,
      );
      final history = fixture['historical'] as Map;
      final tagged = history['tagged'] as String;
      expect(
        await lexiconCheckpointEvidenceV2(tagged),
        history['taggedEvidence'],
      );
      final converted = await verifyLexiconHistoricalApplicationV2(
        rehearsalRoot: p.dirname(tagged),
        directory: history['snapshotDirectory'] as String,
      );
      expect(converted.sourceVersion, version);
      final rollback = p.join(
        fixture['candidate'] as String,
        'application.sqlite',
      );
      _sql(rollback, (db) {
        expect(_opaqueRow(db), [91, 29, '00FF80', 'FEFE']);
        expect(
          db
              .select(
                'SELECT id,word FROM words WHERE wordbook_id=41 ORDER BY id',
              )
              .map((row) => row.values),
          [
            [11, 'personal-0'],
            [29, liveSecondWord],
          ],
        );
        expect(
          db
              .select('SELECT id,note FROM user_marks WHERE word_id=11')
              .single
              .values,
          [2, 'historical note'],
        );
        expect(
          db
              .select('SELECT times_played FROM progress WHERE word_id=11')
              .single
              .values
              .single,
          5,
        );
        expect(
          db.select('SELECT 1 FROM practice_answer_receipts'),
          hasLength(1),
        );
      });
    });
  }

  test(
    'rejects unknown version, wrong tagged schema and live ownership',
    () async {
      await createHistoricalReleaseFixture(source, 9);
      _sql(source, (db) => db.execute('PRAGMA user_version=8'));
      await expectLater(prepare(), throwsStateError);
      _sql(source, (db) => db.execute('PRAGMA user_version=7'));
      await expectLater(prepare(), throwsStateError);
      _sql(source, (db) => db.execute('PRAGMA user_version=9'));
      final owner = PracticeWriterOwnership.acquire(source);
      try {
        await expectLater(prepare(), throwsA(isA<SqliteException>()));
      } finally {
        owner.close();
      }
      expect(await output.list().isEmpty, isTrue);
      expect((await prepare()).sourceVersion, 9);
    },
  );

  test(
    'requires both rehearsal and application markers before copying',
    () async {
      await createHistoricalReleaseFixture(source, 7);
      final marker = File(p.join(root.path, '.practice-process-test'));
      final parked = await marker.rename(p.join(root.path, 'test-marker'));
      final original = await lexiconCheckpointEvidenceV2(source);
      await expectLater(prepare(), throwsStateError);
      expect(await lexiconCheckpointEvidenceV2(source), original);
      await parked.rename(marker.path);
      _sql(source, (db) => db.execute('DROP TABLE lexicon_isolation_meta'));
      final unmarked = await lexiconCheckpointEvidenceV2(source);
      await expectLater(prepare(), throwsStateError);
      expect(await lexiconCheckpointEvidenceV2(source), unmarked);
      expect(await output.list().isEmpty, isTrue);
    },
  );

  test(
    'interrupted publication and altered old data both fail closed',
    () async {
      await createHistoricalReleaseFixture(source, 7);
      final before = await lexiconCheckpointEvidenceV2(source);
      await expectLater(
        prepareLexiconHistoricalApplicationInWorkerV2(
          rehearsalRoot: root.path,
          sourcePath: source,
          outputRoot: output.path,
          beforePublish: () async =>
              throw StateError('publication interrupted'),
        ),
        throwsStateError,
      );
      final failed = (await output.list().toList()).single;
      await expectLater(verify(failed.path), throwsStateError);
      expect(await lexiconCheckpointEvidenceV2(source), before);
      final copy = await prepare();
      final recordFile = File(p.join(copy.directory, 'historical.json'));
      final record = jsonDecode(await recordFile.readAsString()) as Map;
      _sql(copy.databasePath, (db) {
        db.execute("UPDATE notes SET content='changed' WHERE id=17; BEGIN");
        record['after'] = auditLexiconShadowInputV2(db);
      });
      (record['files'] as Map)['application'] =
          await lexiconCheckpointEvidenceV2(copy.databasePath);
      await recordFile.writeAsString(jsonEncode(record));
      await expectLater(
        verify(copy.directory),
        throwsA(
          isStateError.having(
            (error) => error.message,
            'message',
            contains('Historical rows'),
          ),
        ),
      );
    },
  );
}

Iterable<Object?> _opaqueRow(Database db) {
  return db
      .select(
        'SELECT rowid,word_id,hex(raw),hex(description) FROM historical_extra',
      )
      .single
      .values;
}

void _sql(String path, void Function(Database) run) {
  final db = sqlite3.open(path, mode: OpenMode.readWrite);
  try {
    run(db);
  } finally {
    db.dispose();
  }
}
