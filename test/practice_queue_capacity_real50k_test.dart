import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:path/path.dart' as p;
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_session_writer.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry_lite_decoder.dart';

void main() {
  final path = Platform.environment['REAL_50K_DATABASE'];
  test(
    'real50k full queue fits the recovery definition without truncation',
    () async {
      final file = File(path!);
      final before = (await sha256.bind(file.openRead()).first).toString();
      final sql = sqlite3.open(path, mode: OpenMode.readOnly);
      try {
        final words = sql
            .select(
              'SELECT id,wordbook_id,word,meaning,entry_uid,primary_gloss FROM words ORDER BY sort_index,id',
            )
            .map(wordEntryFromLiteRow)
            .toList();
        expect(words, hasLength(50000));
        final report = <String, Object?>{
          'rows': words.length,
          'sourceSha256': before,
        };
        final probe = jsonEncode({
          'format': 2,
          'sessionId': 'full-real50k',
          'title': 'Full queue',
          'subtitle': null,
          'shuffled': false,
          'sourceKind': 'explicit_queue',
          'rotationKey': null,
          'rotationSource': null,
          'rotationSourceCount': null,
          'rotationBatchSize': null,
          'rotationCursorAdvance': null,
          'wordbookIds': words.map((w) => w.wordbookId).toSet().toList()
            ..sort(),
          'queue': [
            for (final w in words)
              {
                'id': w.id,
                'wordbookId': w.wordbookId,
                'uid': w.entryUid,
                'word': w.word,
                'reference': w.collectionReferenceKey,
              },
          ],
        });
        report['definitionBytes'] = utf8.encode(probe).length;
        final watch = Stopwatch()..start();
        try {
          final context = PracticeRecoveryContext(
            sessionId: 'full-real50k',
            title: 'Full queue',
            words: words,
          );
          expect(context.definition, probe);
          final decoded = PracticeRecoveryContext.validateDefinition(
            context.definition,
          );
          expect(
            (decoded['queue'] as List).map((v) => (v as Map)['id']),
            words.map((w) => w.id),
          );
          report['accepted'] = true;
          final rootPath = Platform.environment['QUEUE_WRITER_TEST_ROOT'];
          if (rootPath != null) {
            if (!p.isAbsolute(rootPath) ||
                !File(
                  p.join(rootPath, '.practice-process-test'),
                ).existsSync()) {
              throw StateError(
                'A marked absolute isolated writer root is required',
              );
            }
            final copy = File(p.join(rootPath, 'queue.db'));
            final backup = File(p.join(rootPath, 'before.db'));
            if (copy.existsSync() || backup.existsSync()) {
              throw StateError('Refusing existing queue fixtures');
            }
            await file.copy(copy.path);
            await file.copy(backup.path);
            PracticeSessionWriter? writer;
            try {
              writer = await PracticeSessionWriter.open(
                path: copy.path,
                backupPath: backup.path,
              );
              final registerWatch = Stopwatch()..start();
              await writer.registerRecovery(
                context,
                PracticeSessionPreferences.defaults.toJsonMap(),
              );
              registerWatch.stop();
              report['registerMicros'] = registerWatch.elapsedMicroseconds;
              await writer.close();
              writer = await PracticeSessionWriter.open(
                path: copy.path,
                backupPath: backup.path,
              );
              final readWatch = Stopwatch()..start();
              final recovered = await writer.readRecovery(context.sessionId);
              readWatch.stop();
              expect(recovered.words.map((w) => w.id), words.map((w) => w.id));
              expect(
                recovered.words.map((w) => w.collectionReferenceKey),
                words.map((w) => w.collectionReferenceKey),
              );
              expect(recovered.cursor, 0);
              report['reopenReadMicros'] = readWatch.elapsedMicroseconds;
              report['registeredAndRecoveredWords'] = recovered.words.length;
              report['restoredDefinitionIdentical'] =
                  recovered.definition == context.definition;
            } finally {
              await writer?.close();
            }
            final check = sqlite3.open(copy.path, mode: OpenMode.readOnly);
            try {
              expect(
                check.select('PRAGMA integrity_check').single.values.single,
                'ok',
              );
              expect(
                check.select('SELECT * FROM practice_writer_lease'),
                isEmpty,
              );
              expect(
                check
                    .select(
                      'SELECT question_index FROM practice_session_queue ORDER BY question_index',
                    )
                    .map((r) => r['question_index']),
                List.generate(50000, (i) => i),
              );
              report['integrityAndReleasedLease'] = true;
            } finally {
              check.dispose();
            }
          }
        } catch (error) {
          report['accepted'] = false;
          report['error'] = '$error';
          rethrow;
        } finally {
          watch.stop();
          report['constructionAndVerificationMicros'] =
              watch.elapsedMicroseconds;
          report['sourceUnchanged'] =
              (await sha256.bind(file.openRead()).first).toString() == before;
          expect(report['sourceUnchanged'], true);
          final output = Platform.environment['QUEUE_CAPACITY_REPORT'];
          if (output != null) {
            File(output).writeAsStringSync(jsonEncode(report));
          }
        }
      } finally {
        sql.dispose();
      }
    },
    skip: path == null,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
