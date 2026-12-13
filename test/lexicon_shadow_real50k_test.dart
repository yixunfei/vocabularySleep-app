import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_revision_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_shadow_mapping_v2.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_content_repository_v2.dart';
import 'package:vocabulary_sleep_app/src/repositories/practice_legacy_recovery_reader.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_legacy_write_guard_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_audit_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_preparation_v2.dart';

const _count = 50000;
const _inputSha =
    '33232279d8ba053f8e4668da909702cedccf6038441e96f8db737474b77cdc5d';
const _closedDatabaseSha =
    '01464f2d675aac8e4b49352d2b53282b5634db9e776fa9926ca9c3d6f290ffb6';
const _packageId =
    '8e2865f7d0fdd8e27cf43a919e9563252a25d93f667f933a5fc6593bb1e66537';

void main() {
  final environment = Platform.environment;
  final output = environment['LEXICON_SHADOW_REAL50K_ROOT'];
  final baseline = environment['LEXICON_SHADOW_REAL50K_BASELINE'];
  final contentJob = environment['LEXICON_SHADOW_REAL50K_CONTENT'];
  final adoption = environment['LEXICON_SHADOW_REAL50K_ADOPTION'];
  final skip = output == null
      ? 'requires the fixed local P6 50k evidence'
      : false;
  test(
    'closed 50k application copy preserves relations and resumes staging',
    () async {
      final original = File(environment['LEXICON_SHADOW_REAL50K_LEGACY']!);
      final package = environment['LEXICON_SHADOW_REAL50K_PACKAGE']!;
      final manifest = File(p.join(package, 'manifest.json'));
      await _checkClosedSource(original);
      expect(await _digest(manifest), _packageId);

      final root = await Directory(output!).createTemp('r-');
      final jobs = await Directory(p.join(root.path, 'jobs')).create();
      final copy = await original.copy(p.join(root.path, 'legacy.sqlite'));
      expect(await _digest(copy), _closedDatabaseSha);
      final report = <String, Object?>{
        'format': 'wordbook.shadow-real50k.v1',
        'root': root.path,
        'source_sha256': _closedDatabaseSha,
        'package_id': _packageId,
      };
      printOnFailure('Isolated evidence root ${root.path}');
      Future<void> record(String phase, Map<String, Object?> evidence) async {
        report[phase] = evidence;
        await File(p.join(root.path, 'evidence.json')).writeAsString(
          const JsonEncoder.withIndent('  ').convert(report),
          flush: true,
        );
      }

      final timer = Stopwatch()..start();
      final prepared = await runLexiconShadowPreparationV2(
        sourcePath: copy.path,
        outputRoot: jobs.path,
      );
      expect(prepared.wordCount, _count);
      await record('preparation', {
        'directory': prepared.directory,
        'fingerprint': prepared.sourceFingerprint,
        'tables': prepared.tableCount,
        'elapsed_us': timer.elapsedMicroseconds,
      });

      timer.reset();
      final claims = File(p.join(root.path, 'claims.jsonl'));
      final bookId = await _writeClaims(
        p.join(prepared.directory, 'baseline.sqlite'),
        package,
        claims,
      );
      final mapped = await runLexiconShadowMappingV2(
        preparationDirectory: prepared.directory,
        outputRoot: jobs.path,
        claimsPath: claims.path,
        books: [
          LexiconShadowBookSelectionV2(
            oldBookId: bookId,
            directory: package,
            packageId: _packageId,
          ),
        ],
      );
      expect(mapped.wordCount, _count);
      expect(mapped.boundCount, _count);
      expect(mapped.quarantineCount, 0);
      await record('mapping', {
        'directory': mapped.directory,
        'bound': mapped.boundCount,
        'claims_sha256': await _digest(claims),
        'elapsed_us': timer.elapsedMicroseconds,
      });

      timer.reset();
      final staged = await createLexiconShadowContentV2(
        mappingDirectory: mapped.directory,
        outputRoot: jobs.path,
      );
      await record('content_job', {'directory': staged.directory});
      expect(staged.processed, 0);
      final interruption = StateError(
        'interrupt after the first content batch',
      );
      await expectLater(
        stageLexiconShadowContentV2(
          staged.directory,
          batchSize: 200,
          onCheckpoint: (processed) async {
            expect(processed, 200);
            throw interruption;
          },
        ),
        throwsA(same(interruption)),
      );
      final resumed = await resumeLexiconShadowContentV2(
        staged.directory,
        batchSize: 200,
      );
      expect(resumed.processed, _count);
      expect(resumed.converted + resumed.quarantined, _count);
      await record('content', {
        'directory': resumed.directory,
        'phase': resumed.phase,
        'interrupted_after': 200,
        'processed': resumed.processed,
        'converted': resumed.converted,
        'quarantined': resumed.quarantined,
        ..._contentProof(resumed.directory),
        'elapsed_us': timer.elapsedMicroseconds,
      });
      expect(await _digest(copy), _closedDatabaseSha);
      await _checkClosedSource(original);
      expect(await _digest(manifest), _packageId);
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 25)),
  );

  test(
    'fixed rollback reads match when a package connection is reused',
    () async {
      final package = environment['LEXICON_SHADOW_REAL50K_PACKAGE']!;
      expect(await _digest(File(p.join(package, 'manifest.json'))), _packageId);
      const positions = [0, 4999, 9999, 19999, 29999, 39999, 44999, 49999];
      String readRow(LexiconContentRepositoryV2 repo, int position) {
        final item = repo.page(afterOrdinal: position, limit: 1).single;
        final reference = repo.sourceReference(
          itemId: item.itemId,
          entryId: item.entryId,
          ordinal: position + 1,
        );
        final entry = repo.detail(item.entryId, revision: item.revision)!;
        if (lexiconContentRevisionV2(entry.data) != entry.revision) {
          throw StateError('Package detail is damaged');
        }
        return jsonEncode([reference, entry.toJson()]);
      }

      final timer = Stopwatch()..start();
      final repeated = <String>[];
      for (final position in positions) {
        final repo = await LexiconContentRepositoryV2.openPackage(package);
        try {
          repeated.add(readRow(repo, position));
        } finally {
          repo.dispose();
        }
      }
      final repeatedUs = timer.elapsedMicroseconds;
      timer.reset();
      final repo = await LexiconContentRepositoryV2.openPackage(package);
      late List<String> reused;
      try {
        reused = positions.map((position) => readRow(repo, position)).toList();
      } finally {
        repo.dispose();
      }
      final reusedUs = timer.elapsedMicroseconds;
      expect(reused, repeated);
      final root = await Directory(output!).createTemp('reader-');
      await File(p.join(root.path, 'evidence.json')).writeAsString(
        const JsonEncoder.withIndent('  ').convert({
          'format': 'wordbook.rollback-reader-comparison.v1',
          'package_id': _packageId,
          'package_sqlite_bytes': await File(
            p.join(package, 'content.sqlite'),
          ).length(),
          'source_indexes': positions,
          'repeated_open_count': positions.length,
          'shared_open_count': 1,
          'repeated_us': repeatedUs,
          'shared_us': reusedUs,
          'identical_result_sha256': sha256
              .convert(utf8.encode(jsonEncode(reused)))
              .toString(),
        }),
        flush: true,
      );
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    'measure one guarded write boundary on the 50k baseline',
    () async {
      final db = sqlite3.open(baseline!, mode: OpenMode.readOnly);
      final timer = Stopwatch();
      late int captureUs, verifyUs;
      try {
        db.execute('BEGIN');
        expect(
          db.select('SELECT count(*) AS n FROM words').single['n'],
          _count,
        );
        final wordId =
            db.select('SELECT min(id) AS id FROM words').single['id'] as int;
        timer.start();
        final guard = LexiconLegacyWriteGuardV2.capture(db, wordId);
        captureUs = timer.elapsedMicroseconds;
        timer.reset();
        guard.verify(db);
        verifyUs = timer.elapsedMicroseconds;
      } finally {
        db.dispose();
      }
      final root = await Directory(output!).createTemp('guard-');
      await File(p.join(root.path, 'evidence.json')).writeAsString(
        const JsonEncoder.withIndent('  ').convert({
          'format': 'wordbook.rollback-write-guard-observation.v1',
          'baseline_sha256': await _digest(File(baseline)),
          'word_count': _count,
          'capture_us': captureUs,
          'verify_us': verifyUs,
        }),
        flush: true,
      );
    },
    skip: baseline == null || output == null
        ? 'requires the prepared 50k baseline'
        : false,
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    '50k adoption prepares the retained paused session',
    () async {
      final root = await Directory(output!).createTemp('paused-');
      final stage = File(p.join(contentJob!, 'application.sqlite'));
      final before = await _digest(stage);
      final timer = Stopwatch()..start();
      final candidate = await createLexiconShadowAdoptionV2(
        contentDirectory: contentJob,
        outputRoot: root.path,
      );
      final preparationUs = timer.elapsedMicroseconds;
      expect(candidate.phase, 'prepared');
      final target = File(p.join(candidate.directory, 'application.sqlite'));
      final db = sqlite3.open(target.path, mode: OpenMode.readOnly);
      late String id;
      try {
        db.execute('BEGIN');
        id =
            db
                    .select(
                      'SELECT session_id FROM legacy_adoption_practice_sessions',
                    )
                    .single['session_id']
                as String;
        expect(
          db
              .select(
                'SELECT count(*) AS n FROM legacy_adoption_practice_words',
              )
              .single['n'],
          _count,
        );
        var positions = 0;
        PracticeLegacyRecoveryReader(
          db,
          (_) => throw StateError('Unexpected live word read'),
        ).validate(id, onWord: (_) => positions++);
        expect(positions, _count);
        expect(
          db.select('SELECT cursor FROM practice_sessions').single['cursor'],
          2,
        );
        expect(
          db
              .select('SELECT count(*) AS n FROM practice_answer_receipts')
              .single['n'],
          2,
        );
        expect(db.select('PRAGMA foreign_key_check'), isEmpty);
      } finally {
        db.dispose();
      }
      expect(await _digest(stage), before);
      await File(p.join(root.path, 'evidence.json')).writeAsString(
        const JsonEncoder.withIndent('  ').convert({
          'format': 'wordbook.shadow-real50k-paused-adoption-prepared.v1',
          'staged_sha256': before,
          'prepared_directory': candidate.directory,
          'prepared_sha256': await _digest(target),
          'session_id': id,
          'archived_words': _count,
          'preserved_receipts': 2,
          'preparation_us': preparationUs,
          'elapsed_us': timer.elapsedMicroseconds,
        }),
        flush: true,
      );
    },
    skip: contentJob == null || output == null
        ? 'requires the staged 50k copy'
        : false,
    timeout: const Timeout(Duration(minutes: 18)),
  );
  test(
    '50k paused adoption commits a bounded prefix before interruption',
    () async {
      final database = File(p.join(adoption!, 'application.sqlite'));
      final before = await _digest(database);
      final stop = StateError('interrupt after committed batch');
      final timer = Stopwatch()..start();
      await expectLater(
        adoptLexiconShadowReferencesV2(
          adoption,
          batchSize: 200,
          onBatch: (_, processed) async {
            expect(processed, 200);
            throw stop;
          },
        ),
        throwsA(same(stop)),
      );
      final elapsed = timer.elapsedMicroseconds;
      final db = sqlite3.open(database.path, mode: OpenMode.readOnly);
      try {
        db.execute('BEGIN');
        expect(
          db.select('SELECT cursor FROM practice_sessions').single['cursor'],
          2,
        );
        final session =
            db
                    .select(
                      'SELECT session_id FROM legacy_adoption_practice_sessions',
                    )
                    .single['session_id']
                as String;
        final receipts = db.select(
          'SELECT payload FROM practice_answer_receipts ORDER BY question_index',
        );
        expect(receipts, hasLength(2));
        expect(
          db
              .select('SELECT phase FROM v2_shadow_adoption_meta')
              .single['phase'],
          'adopting',
        );
        final references = db.select(
          'SELECT word_id FROM v2_app_word_refs ORDER BY word_id',
        );
        expect(references, hasLength(200));
        expect(
          db.select('SELECT count(*) AS n FROM v2_mutations').single['n'],
          400,
        );
        expect(db.select('SELECT book_id FROM v2_app_books'), isEmpty);
        expect(db.select('PRAGMA foreign_key_check'), isEmpty);
        await File(p.join(output!, 'adoption-prefix.json')).writeAsString(
          const JsonEncoder.withIndent('  ').convert({
            'format': 'wordbook.shadow-real50k-adoption-prefix.v1',
            'directory': adoption,
            'prepared_sha256': before,
            'committed_sha256': await _digest(database),
            'elapsed_us': elapsed,
            'session_id': session,
            'cursor': 2,
            'committed_references': references.length,
            'switch_allowed': false,
          }),
          flush: true,
        );
      } finally {
        db.dispose();
      }
    },
    skip: adoption == null || output == null
        ? 'requires a prepared, disposable 50k adoption candidate'
        : false,
    timeout: const Timeout(Duration(minutes: 18)),
  );
  test(
    '50k paused adoption resumes and publishes all references',
    () => _resumeAdoption50k(adoption!, output!),
    skip: adoption == null || output == null
        ? 'requires an interrupted disposable 50k adoption candidate'
        : false,
    timeout: const Timeout(Duration(minutes: 50)),
  );
}

Future<void> _resumeAdoption50k(String directory, String output) async {
  final database = File(p.join(directory, 'application.sqlite'));
  final before = await _digest(database);
  final starting = sqlite3.open(database.path, mode: OpenMode.readOnly);
  late int first;
  try {
    final book = starting
        .select("SELECT * FROM v2_shadow_adoption_books WHERE status='writing'")
        .single;
    expect(book['package_id'], _packageId);
    expect(book['expected'], _count);
    first = book['processed'] as int;
    expect(first, inInclusiveRange(200, _count));
    expect(starting.select('SELECT * FROM v2_active_content'), isEmpty);
    expect(
      starting.select('SELECT cursor FROM practice_sessions').single['cursor'],
      2,
    );
  } finally {
    starting.dispose();
  }
  final watch = Stopwatch()..start();
  final batches = <Map<String, int>>[];
  int? publicationUs;
  var processed = first;
  final result = await adoptLexiconShadowReferencesV2(
    directory,
    batchSize: 200,
    onBatch: (_, n) async {
      expect(n, greaterThan(processed));
      expect(n - processed, lessThanOrEqualTo(200));
      processed = n;
      final elapsed = watch.elapsedMicroseconds;
      batches.add({'references': n, 'elapsed_us': elapsed});
      if (batches.length == 1 || n % 5000 == 0 || n == _count) {
        stdout.writeln(
          '50k adoption batch $n/$_count at ${elapsed ~/ 1000} ms',
        );
      }
    },
    onBook: (_) async {
      publicationUs = watch.elapsedMicroseconds;
      stdout.writeln(
        '50k reference book published at ${publicationUs! ~/ 1000} ms',
      );
    },
  );
  final elapsedUs = watch.elapsedMicroseconds;
  expect(processed, _count);
  expect(result.phase, 'references_ready');
  expect(result.adoptedWords, _count);
  expect(result.adoptedBooks, 1);
  expect(publicationUs, isNotNull);
  await File(p.join(output, 'adoption-ready.json')).writeAsString(
    const JsonEncoder.withIndent('  ').convert({
      'format': 'wordbook.shadow-real50k-adoption-ready.v1',
      'directory': directory,
      'started_from_sha256': before,
      'ready_sha256': await _digest(database),
      'started_from_references': first,
      'adopted_references': result.adoptedWords,
      'adopted_books': result.adoptedBooks,
      'elapsed_us': elapsedUs,
      'book_published_us': publicationUs,
      'batch_checkpoints': batches,
      'switch_allowed': false,
    }),
    flush: true,
  );
}

Future<String> _digest(File file) async =>
    (await sha256.bind(file.openRead()).first).toString();

Future<void> _checkClosedSource(File file) async {
  expect(await _digest(file), _closedDatabaseSha);
  final wal = File('${file.path}-wal');
  if (await wal.exists()) expect(await wal.length(), 0);
  expect(await File('${file.path}-journal').exists(), isFalse);
}

Future<int> _writeClaims(String baseline, String package, File claims) async {
  final content = await LexiconContentRepositoryV2.openPackage(package);
  final db = sqlite3.open(baseline, mode: OpenMode.readOnly);
  try {
    db.execute('BEGIN');
    final book = db.select('SELECT DISTINCT wordbook_id FROM words').single;
    final bookId = book['wordbook_id'] as int;
    final source = db.prepare(
      'SELECT id,word,sort_index FROM words WHERE wordbook_id=? ORDER BY sort_index,id',
    );
    final sink = claims.openWrite();
    try {
      final cursor = source.selectCursor([bookId]);
      var index = 0;
      while (index < _count) {
        final page = content.page(afterOrdinal: index, limit: 200);
        if (page.isEmpty) throw StateError('Package ended early at $index');
        final lines = StringBuffer();
        for (final item in page) {
          if (!cursor.moveNext()) throw StateError('Missing legacy row $index');
          final row = cursor.current;
          final sourceRef = content.sourceReference(
            itemId: item.itemId,
            entryId: item.entryId,
            ordinal: index + 1,
          );
          if (row['sort_index'] != index ||
              row['word'] != item.lemma ||
              sourceRef['sha256'] != _inputSha ||
              sourceRef['location'] != '/entries/$index') {
            throw StateError('Source identity differs at input row $index');
          }
          final id = row['id'] as int;
          lines.writeln(
            jsonEncode({
              'old_word_id': id,
              'legacy_sha256': archiveShadowLegacyWordV2(db, id, (_) {}),
              'item_id': item.itemId,
              'evidence': 'p6-ecdict-sha256:$_inputSha#/entries/$index',
            }),
          );
          index++;
        }
        sink.write(lines.toString());
        await sink.flush();
      }
      expect(content.itemCount, _count);
      expect(cursor.moveNext(), isFalse);
      return bookId;
    } finally {
      source.dispose();
      await sink.close();
    }
  } finally {
    db.dispose();
    content.dispose();
  }
}

Map<String, Object?> _contentProof(String directory) {
  final db = sqlite3.open(
    p.join(directory, 'application.sqlite'),
    mode: OpenMode.readOnly,
  );
  try {
    expect(db.select('PRAGMA integrity_check').single.values.single, 'ok');
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
    final session = db
        .select('SELECT total,cursor FROM practice_sessions')
        .single;
    final receipts = db
        .select('SELECT count(*) AS n FROM practice_answer_receipts')
        .single['n'];
    expect(session['total'], _count);
    expect(session['cursor'], 2);
    expect(receipts, 2);
    return {
      'practice_total': session['total'],
      'practice_cursor': session['cursor'],
      'practice_receipts': receipts,
      'dispositions': db
          .select('''
        SELECT status,reason,count(*) AS rows
        FROM v2_shadow_content_rows GROUP BY status,reason ORDER BY status,reason
      ''')
          .map((row) => Map<String, Object?>.from(row))
          .toList(),
    };
  } finally {
    db.dispose();
  }
}
