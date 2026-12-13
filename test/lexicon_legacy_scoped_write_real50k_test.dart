import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_entry_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_revision_v2.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_user_store_v2.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_legacy_materialization_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_legacy_write_guard_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_audit_v2.dart';

const _wordCount = 50000;
const _baselineSha =
    'eb93d88a987302b21913cae01b450ef4720c8c97ba007c8f5d5e5bcddeb59152';
const _contentSha =
    'e2e204b9228e0444ebef9ff6dec33efb657281d67a8e228749da1f43da00559b';
const _identitySha =
    '19c49dca32ab37412eae9523d280f01e436473109a0807fea915a6169470ca6a';

void main() {
  final env = Platform.environment;
  final output = env['LEXICON_SCOPED_WRITE_REAL50K_ROOT'];
  test(
    '50k reviewed writes preserve isolated application data',
    () async {
      final baseline = File(env['LEXICON_SHADOW_REAL50K_BASELINE']!);
      final stage = env['LEXICON_SHADOW_REAL50K_CONTENT']!;
      final content = File(p.join(stage, 'application.sqlite'));
      final identity = File(p.join(stage, 'identity.sqlite'));
      await _verifyInput(baseline, _baselineSha);
      await _verifyInput(content, _contentSha);
      await _verifyInput(identity, _identitySha);

      final root = await Directory(output!).createTemp('write-');
      printOnFailure('50k materialization evidence root ${root.path}');
      final target = await baseline.copy(
        p.join(root.path, 'application.sqlite'),
      );
      final before = _audit(baseline.path);
      final timer = Stopwatch()..start();
      final app = await AppDatabaseService.openIsolated(target.path);
      late int reviewUs, writeUs, endReviewUs;
      try {
        final scope = app.prepareLegacyMaterializationScope();
        expect(scope, isNotNull);
        reviewUs = timer.elapsedMicroseconds;
        timer.reset();
        await _writeAll(app, scope!, content, identity, root);
        writeUs = timer.elapsedMicroseconds;
        timer.reset();
        final db = app.isolatedConnection;
        db.execute('BEGIN IMMEDIATE');
        try {
          scope.verifyFinal(db, auditLexiconShadowInputV2(db));
          endReviewUs = timer.elapsedMicroseconds;
        } finally {
          db.execute('ROLLBACK');
        }
      } finally {
        app.dispose();
      }

      timer.reset();
      final after = _audit(target.path);
      final compared = _compareProtectedTables(before, after);
      final finalAuditUs = timer.elapsedMicroseconds;
      await _verifyInput(baseline, _baselineSha);
      await _verifyInput(content, _contentSha);
      await _verifyInput(identity, _identitySha);
      await File(p.join(root.path, 'evidence.json')).writeAsString(
        const JsonEncoder.withIndent('  ').convert({
          'format': 'wordbook.p5-scoped-write-50k.v1',
          'source_baseline_sha256': _baselineSha,
          'staged_content_sha256': _contentSha,
          'staged_identity_sha256': _identitySha,
          'application_sqlite': target.path,
          'application_sha256': await _digest(target),
          'written': _wordCount,
          'protected_tables': compared,
          'scope_review_us': reviewUs,
          'materialization_and_write_us': writeUs,
          'end_of_scope_audit_us': endReviewUs,
          'close_and_reopen_audit_us': finalAuditUs,
        }),
        flush: true,
      );
    },
    skip: output == null
        ? 'requires the fixed P5 50k stage and baseline'
        : false,
    timeout: const Timeout(Duration(minutes: 25)),
  );
}

Future<void> _writeAll(
  AppDatabaseService app,
  LexiconLegacyWriteScopeV2 scope,
  File content,
  File identity,
  Directory root,
) async {
  final db = sqlite3.open(content.path, mode: OpenMode.readOnly);
  final ledger = sqlite3.open(identity.path, mode: OpenMode.readOnly);
  final rows = db.prepare('''
    SELECT old_word_id,old_book_id,study_id,raw_sha,entry_id,
           base_json,ops_json,content_sha,status,media_count
    FROM v2_shadow_content_rows ORDER BY old_word_id
  ''');
  final identities = ledger.prepare('''
    SELECT w.old_word_id,w.study_id,w.item_id,w.entry_id,b.book_id
    FROM words w JOIN books b USING (old_book_id) ORDER BY w.old_word_id
  ''');
  try {
    final source = rows.selectCursor(), bindings = identities.selectCursor();
    var written = 0;
    while (source.moveNext()) {
      if (!bindings.moveNext()) throw StateError('Missing staged identity');
      final row = source.current;
      final binding = bindings.current;
      final ordinal = written + 1;
      if (row['old_word_id'] != ordinal ||
          row['old_word_id'] != binding['old_word_id'] ||
          row['study_id'] != binding['study_id'] ||
          row['entry_id'] != binding['entry_id'] ||
          row['status'] != 'converted' ||
          row['media_count'] != 0) {
        throw StateError('Unexpected fixture identity at ordinal $ordinal');
      }
      final base = LexiconEntryV2.fromJson(
        Map<String, Object?>.from(
          jsonDecode(row['base_json'] as String) as Map,
        ),
      );
      final operations = (jsonDecode(row['ops_json'] as String) as List)
          .map(
            (op) =>
                LexiconOverlayOp.fromJson(Map<String, Object?>.from(op as Map)),
          )
          .toList();
      final entry = LexiconOverlayV2.resolve(
        base: base,
        upstream: base,
        operations: operations,
      ).entry;
      if (lexiconContentRevisionV2(entry.data) != row['content_sha']) {
        throw StateError('Staged content differs at ordinal $ordinal');
      }
      app.writeLegacyMaterialization(
        wordbookId: row['old_book_id'] as int,
        expectedLegacySha256: row['raw_sha'] as String,
        materialized: materializeLexiconLegacyContentV2(
          content: entry,
          binding: LexiconStudyBindingV2(
            ordinal,
            binding['study_id'] as String,
            binding['book_id'] as String,
            binding['item_id'] as String,
            binding['entry_id'] as String,
            ordinal,
          ),
          ordinal: ordinal,
          glossLanguage: 'zh',
          fieldLabel: (key) => key,
        ),
        scope: scope,
      );
      written++;
      if (written % 5000 == 0) {
        await File(
          p.join(root.path, 'progress.txt'),
        ).writeAsString('$written\n', flush: true);
      }
    }
    expect(written, _wordCount);
    expect(bindings.moveNext(), isFalse);
  } finally {
    rows.dispose();
    identities.dispose();
    db.dispose();
    ledger.dispose();
  }
}

Future<String> _digest(File file) async =>
    (await sha256.bind(file.openRead()).first).toString();

Future<void> _verifyInput(File file, String expected) async {
  expect(await _digest(file), expected);
  for (final suffix in ['-wal', '-journal']) {
    final journal = File('${file.path}$suffix');
    if (await journal.exists()) expect(await journal.length(), 0);
  }
}

Map<String, Object?> _audit(String path) {
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    db.execute('BEGIN');
    return auditLexiconShadowInputV2(db);
  } finally {
    db.dispose();
  }
}

List<String> _compareProtectedTables(
  Map<String, Object?> before,
  Map<String, Object?> after,
) {
  final original = before['tables'] as Map, updated = after['tables'] as Map;
  expect(updated.keys, original.keys);
  final unchanged = original.keys
      .cast<String>()
      .where(
        (name) => !const {
          'words',
          'word_fields',
          'word_field_styles',
          'word_field_tags',
          'word_field_media',
          'sqlite_sequence',
        }.contains(name),
      )
      .toList();
  for (final table in unchanged) {
    expect(updated[table], original[table], reason: table);
  }
  expect((updated['words'] as Map)['rows'], _wordCount);
  expect((updated['practice_answer_receipts'] as Map)['rows'], 2);
  expect((updated['word_memory_events'] as Map)['rows'], 2);
  return unchanged;
}
