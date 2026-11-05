import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/practice_question_type.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovered_session.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_record.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';

void main() {
  final path = Platform.environment['REAL_50K_DATABASE'];
  test(
    'all real50k entries fit submission and recovery receipt budgets',
    () async {
      final file = File(path!);
      final before = (await sha256.bind(file.openRead()).first).toString();
      final sql = sqlite3.open(path, mode: OpenMode.readOnly);
      final report = <String, Object?>{'sourceSha256': before};
      final sizes = <int>[];
      var maximum = 0;
      int? largestWordId;
      try {
        final rows = sql.select('''
        SELECT id,wordbook_id,word,meaning,entry_uid,primary_gloss,
          schema_version,sort_index,extension_json,entry_json,source_payload_json
        FROM words ORDER BY sort_index,id
      ''');
        expect(rows, hasLength(50000));
        for (var i = 0; i < rows.length; i++) {
          final word = WordEntry.fromMap(rows[i]);
          for (final type in PracticeQuestionType.values) {
            if (type == PracticeQuestionType.mixed) continue;
            for (final remembered in [false, true]) {
              final submission = PracticeSessionSubmission(
                question: PracticeQuestionIdentity(
                  sessionId: 'audit',
                  index: i,
                ),
                entry: word,
                remembered: remembered,
                createdAt: DateTime.utc(2026, 11, 6, 12, 34, 56, 789, 123),
                weakReasonIds: practiceWeakReasonIds,
                recoveryView: PracticeSessionPreferences(
                  defaultQuestionType: type,
                ).toJsonMap(),
                questionType: type.storageValue,
                objectiveCorrect: type == PracticeQuestionType.flashcard
                    ? null
                    : remembered,
                adviceDecision: 'accepted',
                suggestedReason: practiceWeakReasonIds.first,
              );
              final size = utf8.encode(submission.payload).length;
              final restored = PracticeRecoveredAnswer(i, submission.payload);
              expect(restored.wordId, word.id);
              expect(restored.remembered, remembered);
              expect(restored.index, i);
              expect(
                restored.data['entry'],
                PracticeTrackedEntrySnapshot.fromWordEntry(word).toJsonMap(),
              );
              sizes.add(size);
              if (size > maximum) {
                maximum = size;
                largestWordId = word.id;
              }
            }
          }
        }
        sizes.sort();
        expect(sizes, hasLength(300000));
        expect(maximum, lessThanOrEqualTo(16384));
        report.addAll({
          'rows': rows.length,
          'receipts': sizes.length,
          'minBytes': sizes.first,
          'medianBytes': sizes[sizes.length ~/ 2],
          'p95Bytes': sizes[(sizes.length * .95).ceil() - 1],
          'maxBytes': maximum,
          'largestWordId': largestWordId,
          'budgetBytes': 16384,
          'limitations':
              'Fixed dataset and six cases per word; model validation '
              'only, no per-receipt SQLite commit or page interaction. '
              'Not arbitrary imports, all preferences or AI inputs.',
        });
      } finally {
        sql.dispose();
        report['sourceUnchanged'] =
            (await sha256.bind(file.openRead()).first).toString() == before;
        final output = Platform.environment['RECEIPT_AUDIT_REPORT'];
        if (output != null) File(output).writeAsStringSync(jsonEncode(report));
        expect(report['sourceUnchanged'], true);
      }
    },
    skip: path == null,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
