import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/practice_content_index.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovered_session.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry_lite_decoder.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';

void main() {
  final path = Platform.environment['REAL_50K_DATABASE'];
  test(
    'real50k recovery stages preserve full decoded content',
    () async {
      final file = File(path!);
      final before = (await sha256.bind(file.openRead()).first).toString();
      final sql = sqlite3.open(path, mode: OpenMode.readOnly);
      final report = <String, Object?>{'sourceSha256': before};
      T measure<T>(String key, T Function() action) {
        final watch = Stopwatch()..start();
        try {
          return action();
        } finally {
          report[key] = watch.elapsedMicroseconds;
        }
      }

      try {
        // Match the production full projection, excluding unrelated legacy columns.
        final rows = measure(
          'fullSqlMicros',
          () => sql.select('''
        SELECT id,wordbook_id,word,meaning,entry_uid,primary_gloss,
          schema_version,sort_index,extension_json,entry_json,source_payload_json
        FROM words ORDER BY sort_index,id
      '''),
        );
        expect(rows, hasLength(50000));
        final lite = rows.map(wordEntryFromLiteRow).toList();
        final context = PracticeRecoveryContext(
          sessionId: 'stage-profile',
          title: 'Full queue',
          words: lite,
        );
        final decoded = measure(
          'fullDecodeMicros',
          () => [for (final row in rows) WordEntry.fromMap(row)],
        );
        final projections = AppDatabaseService.forPracticeWriter(sql, path);
        final hydrated = measure('batchHydrateMicros', () {
          final words = <WordEntry>[];
          for (var start = 0; start < lite.length; start += 100) {
            final ids = [
              for (var i = start; i < (start + 100).clamp(0, lite.length); i++)
                lite[i].id!,
            ];
            final batch = projections.getFullWordsByIds(ids);
            words.addAll(ids.map((id) => batch[id]!));
          }
          return words;
        });
        final definition = measure(
          'definitionValidateMicros',
          () => PracticeRecoveryContext.validateDefinition(context.definition),
        );
        measure('identityValidateMicros', () {
          final queue = definition['queue'] as List;
          for (var i = 0; i < hydrated.length; i++) {
            if (!PracticeRecoveryContext.matches(
              queue[i] as Map,
              hydrated[i],
            )) {
              throw StateError('Identity mismatch at $i');
            }
          }
        });
        final meanings = measure(
          'displayMeaningsMicros',
          () => [for (final word in hydrated) word.displayMeaning],
        );
        final contentIndex = measure(
          'contentIndexMicros',
          () => PracticeContentIndex(meanings),
        );
        final recovered = measure(
          'recoveredSessionMicros',
          () => PracticeRecoveredSession(
            definition: context.definition,
            view: PracticeSessionPreferences.defaults.toJsonMap(),
            status: 'active',
            cursor: 0,
            words: hydrated,
            answers: [],
            contentIndex: contentIndex,
          ),
        );
        final metadata = measure(
          'recoveryMetadataMicros',
          () => recovered.recoveryContext,
        );
        expect(metadata.definition, context.definition);
        expect(metadata.sessionId, context.sessionId);
        expect(identical(recovered.contentIndex, contentIndex), true);
        // Frozen normalization rule, independent of the production index helper.
        final expectedMeanings = <String>[];
        final expectedIndexes = <String, int>{};
        final nonLetters = RegExp(r'[^\p{L}\p{N}\p{M}]+', unicode: true);
        for (final meaning in meanings) {
          final text = meaning.trim();
          final key = text.toLowerCase().replaceAll(nonLetters, '');
          if (key.isNotEmpty && !expectedIndexes.containsKey(key)) {
            expectedIndexes[key] = expectedMeanings.length;
            expectedMeanings.add(text);
          }
        }
        expect(contentIndex.meanings, expectedMeanings);
        expect(contentIndex.meaningIndexes, expectedIndexes);
        report['uniqueMeanings'] = contentIndex.meanings.length;
        report['contentIndexEquivalent'] = true;
        report['limitations'] =
            'Independent host stages, not additive or page '
            'latency. Meaning extraction precedes index building; metadata '
            'prewarming follows constructor validation. No transport/peak/p95 claim.';
        // Full field equality is checked outside timing; no lite-only substitute.
        for (var i = 0; i < decoded.length; i++) {
          expect(
            hydrated[i].toJsonMap(),
            decoded[i].toJsonMap(),
            reason: 'row $i',
          );
        }
        expect(recovered.words.map((w) => w.id), lite.map((w) => w.id));
        final digest = await sha256
            .bind(
              Stream.fromIterable(
                decoded.map(
                  (word) => utf8.encode('${jsonEncode(word.toJsonMap())}\n'),
                ),
              ),
            )
            .first;
        report['fullContentSha256'] = digest.toString();
        report.addAll({'rows': rows.length, 'fullContentEquivalent': true});
      } finally {
        sql.dispose();
        report['sourceUnchanged'] =
            (await sha256.bind(file.openRead()).first).toString() == before;
        final output = Platform.environment['RECOVERY_PROFILE_REPORT'];
        if (output != null) File(output).writeAsStringSync(jsonEncode(report));
        expect(report['sourceUnchanged'], true);
      }
    },
    skip: path == null,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
