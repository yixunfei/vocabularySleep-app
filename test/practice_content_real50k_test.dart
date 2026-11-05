import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry_lite_decoder.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_content_policy.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_content_preparation.dart';
import 'package:vocabulary_sleep_app/src/models/practice_question_type.dart';

void main() {
  final path = Platform.environment['REAL_50K_DATABASE'];
  test(
    'real50k choice options stay unique and within queue meanings',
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
        final watch = Stopwatch()..start();
        final policy = PracticeContentPolicy(words);
        watch.stop();
        final initializationMicros = watch.elapsedMicroseconds;
        final available = words
            .map((w) => normalizePracticeText(w.displayMeaning))
            .where((v) => v.isNotEmpty)
            .toSet();
        final samples = <int>[];
        for (var i = 0; i < 110; i++) {
          final word = words[(i * 499) % words.length];
          watch
            ..reset()
            ..start();
          final options = policy.meaningOptions(word);
          watch.stop();
          if (i >= 10) samples.add(watch.elapsedMicroseconds);
          final correct = normalizePracticeText(word.displayMeaning);
          if (correct.isEmpty) {
            expect(options, isEmpty);
            continue;
          }
          expect(options, hasLength(4));
          final normalized = options.map(normalizePracticeText).toSet();
          expect(normalized, hasLength(4));
          expect(normalized.contains(correct), isTrue);
          expect(normalized.every(available.contains), isTrue);
        }
        final heartbeat = <int>[];
        final preparationWatch = Stopwatch()..start();
        final timer = Timer.periodic(const Duration(milliseconds: 10), (_) {
          heartbeat.add(preparationWatch.elapsedMicroseconds);
        });
        late PracticeContentPolicy prepared;
        try {
          prepared = await preparePracticeContent(words);
        } finally {
          preparationWatch.stop();
          timer.cancel();
        }
        expect(heartbeat, isNotEmpty);
        for (var i = 0; i < 100; i++) {
          final word = words[i * 499];
          for (final type in PracticeQuestionType.values) {
            expect(prepared.gap(word, type), policy.gap(word, type));
          }
          final options = prepared
              .meaningOptions(word)
              .map(normalizePracticeText)
              .toSet();
          expect(options.every(available.contains), isTrue);
        }
        expect((await sha256.bind(file.openRead()).first).toString(), before);
        final output = Platform.environment['CONTENT_PROFILE_REPORT'];
        if (output != null) {
          final sorted = [...samples]..sort();
          File(output).writeAsStringSync(
            jsonEncode({
              'rows': words.length,
              'uniqueMeanings': available.length,
              'sourceSha256': before,
              'sourceUnchanged': true,
              'initializationMicros': initializationMicros,
              'backgroundPreparationMicros':
                  preparationWatch.elapsedMicroseconds,
              'parentHeartbeatMicros': heartbeat,
              'samplesMicros': samples,
              'p95Micros': sorted[((sorted.length - 1) * .95).round()],
              'maxMicros': sorted.last,
              'limitations':
                  'Native service content policy, real words and synthetic question sequence, 10 warmup / 100 measured calls. No UI, recovery preparation, full-session memory or device timing.',
            }),
          );
        }
      } finally {
        sql.dispose();
      }
    },
    skip: path == null,
  );
}
