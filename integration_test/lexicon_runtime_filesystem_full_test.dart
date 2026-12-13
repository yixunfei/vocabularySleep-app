import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_legacy_rollback_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_runtime_selection_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_preparation_v2.dart';

import '../test/support/lexicon_shadow_process_fixture.dart';
import 'support/lexicon_rollback_process_fixture.dart';
import 'support/practice_process_sandbox.dart';

const _avd = 'Lexicon_Plan633_Enospc';
const _enospc = 28;
const _mib = 1024 * 1024;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'isolated migration retries after actual filesystem ENOSPC',
    (_) async {
      if (!Platform.isAndroid ||
          await _command('getprop', ['ro.kernel.qemu']) != '1' ||
          await _command('getprop', ['ro.boot.qemu.avd_name']) != _avd) {
        throw StateError('Filesystem pressure requires the dedicated AVD');
      }
      final root = PracticeProcessSandbox.open().root.path;
      final entries = await Directory(root).list().toList();
      expect(entries.map((entry) => p.basename(entry.path)), [
        '.practice-process-test',
      ]);
      final proof = await _exercise(root);
      await File(p.join(root, 'filesystem-full.json')).writeAsString(
        jsonEncode({
          'pid': pid,
          'avd': _avd,
          'sqliteVersion': sqlite3.version.libVersion,
          ...proof,
        }),
        flush: true,
      );
    },
    timeout: const Timeout(Duration(minutes: 16)),
  );
}

Future<Map<String, Object?>> _exercise(String root) async {
  final fixture = await createShadowProcessFixture(root);
  final source = fixture['source'] as String;
  final job = fixture['job'] as String;
  final legacyContent = (await Directory(p.join(root, 'legacy')).create()).path;
  final ledger = p.join(root, 'lexicon-runtime.sqlite');
  sealRollbackProcessDatabase(source);
  final sourceSha = await rollbackFileSha256(source);
  Future<LexiconRuntimeSelectionV2> reopen() => LexiconRuntimeSelectionV2.open(
    root,
    initialDatabasePath: source,
    initialContentRoot: legacyContent,
    initialLegacyRehearsal: true,
  );

  await File(ledger).create(exclusive: true);
  final initializationError = await _withFullFilesystem(root, () async {
    await reopen();
  });
  final empty = sqlite3.open(ledger, mode: OpenMode.readOnly);
  try {
    expect(empty.select('PRAGMA integrity_check').single.values.single, 'ok');
    expect(empty.select('SELECT name FROM sqlite_master'), isEmpty);
  } finally {
    empty.dispose();
  }
  await File(ledger).copy(p.join(root, 'failed-initialization.sqlite'));
  expect(await rollbackFileSha256(source), sourceSha);
  final runtime = await reopen();
  final generation1 = await _selection(runtime, ledger, source, 1, 0);
  final canonical = p.join(job, 'application.sqlite');
  final ids = (fixture['ids'] as List).cast<int>();
  final book = fixture['book'] as int;
  await expectLater(
    adoptLexiconShadowReferencesV2(
      job,
      batchSize: 1,
      onBatch: (_, count) async {
        expect(count, 1);
        throw const _FirstBatchCommitted();
      },
    ),
    throwsA(isA<_FirstBatchCommitted>()),
  );
  final prefixSha = await rollbackFileSha256(canonical);
  final adoptionError = await _withFullFilesystem(root, () async {
    await adoptLexiconShadowReferencesV2(job, batchSize: 1);
  });
  expect(await rollbackFileSha256(canonical), prefixSha);
  expect(await rollbackFileSha256(source), sourceSha);
  final prefix = sqlite3.open(canonical, mode: OpenMode.readOnly);
  try {
    expect(prefix.select('PRAGMA integrity_check').single.values.single, 'ok');
    expect(prefix.select('PRAGMA foreign_key_check'), isEmpty);
    expect(
      prefix
          .select(
            '''SELECT status,processed FROM v2_shadow_adoption_books
      WHERE old_book_id=?''',
            [book],
          )
          .single
          .values,
      ['writing', 1],
    );
    expect(
      prefix.select('SELECT word_id FROM v2_app_word_refs').single['word_id'],
      ids.first,
    );
    expect(prefix.select('SELECT * FROM v2_mutations'), hasLength(2));
    expect(prefix.select('SELECT * FROM v2_active_content'), isEmpty);
  } finally {
    prefix.dispose();
  }
  await File(canonical).copy(p.join(root, 'failed-adoption.sqlite'));
  final resumed = <int>[];
  expect(
    (await adoptLexiconShadowReferencesV2(
      job,
      batchSize: 1,
      onWord: resumed.add,
    )).adoptedWords,
    ids.length,
  );
  expect(resumed, ids.skip(1));
  final forward = await runtime.prepareForwardRehearsal(job);
  final forwardRequest = const Uuid().v4();
  final forwardError = await _withFullFilesystem(
    root,
    () => runtime.confirmForwardRehearsal(forward, forwardRequest),
  );
  final failedForward = await _selection(await reopen(), ledger, source, 1, 0);
  await File(ledger).copy(p.join(root, 'failed-forward.sqlite'));
  expect(await rollbackFileSha256(source), forward.sourceSha256);
  expect(await rollbackFileSha256(canonical), forward.databaseSha256);
  expect(await runtime.confirmForwardRehearsal(forward, forwardRequest), 2);
  expect(await runtime.confirmForwardRehearsal(forward, forwardRequest), 2);
  final generation2 = await _selection(await reopen(), ledger, canonical, 2, 1);
  await File(canonical).copy(p.join(root, 'canonical-at-forward.sqlite'));

  final app = await AppDatabaseService.openIsolated(canonical);
  try {
    app.setSetting('filesystem-full-rehearsal', 'committed-after-forward');
  } finally {
    app.dispose();
  }
  sealRollbackProcessDatabase(canonical);
  final candidate = await createLexiconLegacyRollbackV2(
    legacyCheckpointPath: source,
    currentCheckpointPath: canonical,
    outputRoot: p.join(root, 'jobs'),
    fieldLabel: (key) => key,
  );
  final rollback = await runtime.prepareRollbackRehearsal(candidate.directory);
  final restored = p.join(candidate.directory, 'application.sqlite');
  final rollbackRequest = const Uuid().v4();
  final rollbackError = await _withFullFilesystem(
    root,
    () => runtime.confirmRollbackRehearsal(rollback, rollbackRequest),
  );
  final failedRollback = await _selection(
    await reopen(),
    ledger,
    canonical,
    2,
    1,
  );
  await File(ledger).copy(p.join(root, 'failed-rollback.sqlite'));
  expect(await rollbackFileSha256(source), forward.sourceSha256);
  expect(await rollbackFileSha256(canonical), rollback.sourceSha256);
  expect(await rollbackFileSha256(restored), rollback.databaseSha256);
  expect(await runtime.confirmRollbackRehearsal(rollback, rollbackRequest), 3);
  expect(await runtime.confirmRollbackRehearsal(rollback, rollbackRequest), 3);
  final generation3 = await _selection(await reopen(), ledger, restored, 3, 2);

  final db = sqlite3.open(restored, mode: OpenMode.readOnly);
  try {
    expect(db.select('PRAGMA integrity_check').single.values.single, 'ok');
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
    expect(
      db.select('''SELECT value FROM settings
        WHERE key='filesystem-full-rehearsal' ''').single['value'],
      'committed-after-forward',
    );
    final ids = db
        .select('SELECT id FROM words ORDER BY id')
        .map((row) => row['id']);
    expect(ids, fixture['ids']);
  } finally {
    db.dispose();
  }
  expect(await rollbackFileSha256(source), forward.sourceSha256);
  expect(await rollbackFileSha256(canonical), rollback.sourceSha256);
  expect(await rollbackFileSha256(restored), rollback.databaseSha256);
  return {
    'sourceSha256': forward.sourceSha256,
    'canonicalSha256AtForward': forward.databaseSha256,
    'canonicalSha256': rollback.sourceSha256,
    'restoredSha256': rollback.databaseSha256,
    'restoredWordIds': fixture['ids'],
    'initialization': initializationError,
    'adoption': {
      'prefixSha256': prefixSha,
      'resumedWordIds': resumed,
      'bookId': book,
      ...adoptionError,
    },
    'forward': {'request': forwardRequest, ...forwardError},
    'rollback': {'request': rollbackRequest, ...rollbackError},
    'selections': [
      generation1,
      failedForward,
      generation2,
      failedRollback,
      generation3,
    ],
  };
}

class _FirstBatchCommitted implements Exception {
  const _FirstBatchCommitted();
}

Future<Map<String, Object?>> _selection(
  LexiconRuntimeSelectionV2 runtime,
  String ledger,
  String expected,
  int generation,
  int receipts,
) async {
  final location = await runtime.openLocation();
  expect(location.generation, generation);
  expect(location.databasePath, expected);
  final db = sqlite3.open(ledger, mode: OpenMode.readOnly);
  try {
    expect(db.select('PRAGMA integrity_check').single.values.single, 'ok');
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
    final rows = db.select(
      'SELECT generation,request_id FROM runtime_selections ORDER BY generation',
    );
    expect(
      rows.map((row) => row['generation']),
      List.generate(generation, (i) => i + 1),
    );
    final requests = rows
        .map((row) => row['request_id'])
        .whereType<String>()
        .toList();
    expect(requests, hasLength(receipts));
    return {
      'generation': generation,
      'database': expected,
      'requests': requests,
    };
  } finally {
    db.dispose();
  }
}

Future<Map<String, Object?>> _withFullFilesystem(
  String root,
  Future<void> Function() action,
) async {
  final before = await _space(root);
  if (before.availableBytes < 64 * _mib ||
      before.availableBytes > 8 * 1024 * _mib) {
    throw StateError('Unexpected capacity for the disposable filesystem');
  }
  final filler = await File(
    p.join(root, 'filesystem-filler'),
  ).create(exclusive: true);
  int? errno;
  late int fullBytes, fillerBytes;
  SqliteException? failure;
  try {
    // Allocate extents first, then require a normal write to return ENOSPC.
    for (
      var size = before.availableBytes - 8 * _mib;
      size > 8 * _mib;
      size ~/= 2
    ) {
      final allocation = await Process.run('/system/bin/toybox', [
        'fallocate',
        '-l',
        '$size',
        filler.path,
      ]);
      if (allocation.exitCode == 0) break;
    }
    final chunk = Uint8List(8 * _mib);
    final data = filler.openSync(mode: FileMode.append);
    try {
      for (var tries = 0; tries < 2048; tries++) {
        final space = await _space(root);
        final count = math.max(
          space.blockBytes,
          math.min(chunk.length, space.availableBytes),
        );
        try {
          data.writeFromSync(chunk, 0, count);
          data.flushSync();
        } on FileSystemException catch (error) {
          if (error.osError?.errorCode != _enospc) rethrow;
          if (count == space.blockBytes) {
            errno = error.osError!.errorCode;
            break;
          }
        }
      }
    } finally {
      data.closeSync();
    }
    expect(errno, _enospc);
    fullBytes = (await _space(root)).availableBytes;
    expect(fullBytes, 0);
    fillerBytes = await filler.length();
    try {
      await action();
    } on SqliteException catch (error) {
      failure = error;
    }
    expect(failure?.resultCode, SqlError.SQLITE_FULL);
  } finally {
    await filler.delete();
  }
  final availableAfter = (await _space(root)).availableBytes;
  expect(availableAfter, greaterThan(64 * _mib));
  return {
    'blockBytes': before.blockBytes,
    'availableBeforeBytes': before.availableBytes,
    'availableDuringBytes': fullBytes,
    'availableAfterBytes': availableAfter,
    'fillerBytes': fillerBytes,
    'writeErrno': errno,
    'sqliteResultCode': failure!.resultCode,
    'sqliteExtendedResultCode': failure.extendedResultCode,
    'failedSql': failure.causingStatement,
  };
}

Future<({int blockBytes, int availableBytes})> _space(String path) async {
  final values = (await _command('stat', [
    '-f',
    '-c',
    '%S %a',
    path,
  ])).split(RegExp(r'\s+')).map(int.parse).toList();
  if (values.length != 2 || values.first < 512 || values.last < 0) {
    throw StateError('Unexpected filesystem block count');
  }
  return (blockBytes: values.first, availableBytes: values.first * values.last);
}

Future<String> _command(String name, List<String> args) async {
  final result = await Process.run('/system/bin/$name', args);
  if (result.exitCode != 0) {
    throw StateError('$name failed (${result.exitCode}): ${result.stderr}');
  }
  return (result.stdout as String).trim();
}
