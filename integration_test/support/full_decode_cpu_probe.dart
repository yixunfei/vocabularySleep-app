import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:isolate';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vm_service/vm_service_io.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'dense_review_retention.dart';

/// Isolated diagnostic after UI stages: deliberately samples a synchronous read
/// on this still-live isolate so the VM retains its CPU profile for retrieval.
Future<void> probeFullDecodeCpu(String root, String path, int bookId) async {
  final uri = (await developer.Service.getInfo()).serverUri;
  if (uri == null) throw StateError('VM service required for CPU probe');
  final service = await vmServiceConnectUri(
    uri.replace(scheme: 'ws', path: '${uri.path}ws').toString(),
  );
  final flag = (await service.getFlagList()).flags!.singleWhere(
    (f) => f.name == 'profiler',
  );
  final original = flag.valueAsString!;
  final sql = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    if (original != 'true') await service.setFlag('profiler', 'true');
    final isolate = developer.Service.getIsolateId(Isolate.current)!;
    final database = AppDatabaseService.forPracticeWriter(sql, path);
    final ids = sql
        .select(
          'SELECT id FROM words WHERE wordbook_id=? ORDER BY sort_index,id',
          [bookId],
        )
        .map((r) => r['id'] as int)
        .toList();
    expect(ids.length, 50000);
    for (var round = 0; round < 2; round++) {
      await service.clearCpuSamples(isolate);
      final started = developer.Timeline.now;
      final words = <WordEntry>[];
      sql.execute('BEGIN');
      try {
        for (var offset = 0; offset < ids.length; offset += 100) {
          final batch = ids.sublist(
            offset,
            (offset + 100).clamp(0, ids.length),
          );
          final rows = database.getFullWordsByIds(batch);
          for (final id in batch) {
            final word = rows[id];
            if (word == null || word.wordbookId != bookId) {
              throw StateError('Incomplete CPU probe snapshot');
            }
            words.add(word);
          }
        }
        sql.execute('COMMIT');
      } catch (_) {
        sql.execute('ROLLBACK');
        rethrow;
      }
      final ended = developer.Timeline.now;
      final profile = await service.getCpuSamples(
        isolate,
        started,
        ended - started,
      );
      final digest =
          (await sha256
                  .bind(
                    Stream<List<int>>.fromIterable(
                      words.map(
                        (w) => utf8.encode('${jsonEncode(w.toJsonMap())}\n'),
                      ),
                    ),
                  )
                  .first)
              .toString();
      expect(digest, denseReviewContentSha);
      File('$root/decode-cpu-$round.json').writeAsStringSync(
        jsonEncode({
          'round': round,
          'startedAtMicros': started,
          'endedAtMicros': ended,
          'fullContentSha256': digest,
          'wordCount': words.length,
          'profile': profile.toJson(),
          'limits':
              'Explicit AOT CPU probe on main isolate after all UI stages. '
              'Same production full reader, but not navigation or worker latency. '
              'Inclusive stack ticks overlap; native/GC and sampler overhead apply.',
        }),
      );
      expect(profile.sampleCount, greaterThan(0));
    }
  } finally {
    sql.dispose();
    try {
      if (original != 'true') await service.setFlag('profiler', original);
    } finally {
      await service.dispose();
    }
  }
}
