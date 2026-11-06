import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';

void main() {
  final path = Platform.environment['REAL_50K_DATABASE'];
  test('real50k prefix target reuse preserves target and rank', () async {
    final source = File(path!);
    final before = (await sha256.bind(source.openRead()).first).toString();
    final db = sqlite3.open(path, mode: OpenMode.readOnly);
    final samples = <Map<String, Object?>>[];
    try {
      final service = AppDatabaseService.forPracticeWriter(db, path);
      final book = db.select('SELECT DISTINCT wordbook_id FROM words').single;
      final bookId = book['wordbook_id'] as int;
      final rows = db.select(
        'SELECT id,search_word_compact FROM words '
        'WHERE wordbook_id=? ORDER BY sort_index,id',
        [bookId],
      );
      expect(rows.length, 50000);
      // Mirrors the already available IndexedWordEntries identity projection;
      // its initial construction is separate from repeated lookup timings.
      final positions = {
        for (var i = 0; i < rows.length; i++) rows[i]['id']: i,
      };
      for (final index in [10000, 25000, 49000]) {
        final prefix = rows[index]['search_word_compact'] as String;
        final expected = service.findSearchOffsetByPrefix(
          bookId,
          prefix: prefix,
          query: '',
          mode: 'word',
        );
        expect(expected, isNotNull);
        final targetId = rows[expected!]['id'];
        for (var round = 0; round < 25; round++) {
          for (final mode
              in round.isEven
                  ? ['old', 'indexed', 'deferred']
                  : ['deferred', 'indexed', 'old']) {
            final watch = Stopwatch()..start();
            final oldOffset = mode == 'old'
                ? service.findSearchOffsetByPrefix(
                    bookId,
                    prefix: prefix,
                    query: '',
                    mode: 'word',
                  )
                : null;
            final target = service.findJumpWordByPrefix(
              bookId,
              prefix: prefix,
              query: '',
              mode: 'word',
            )!;
            final offset = switch (mode) {
              'old' => oldOffset,
              'indexed' => positions[target.id],
              _ => service.findSearchOffsetByWordId(
                bookId,
                wordId: target.id!,
                query: '',
                mode: 'word',
              ),
            };
            watch.stop();
            expect(target.id, targetId);
            expect(offset, expected);
            samples.add({
              'index': index,
              'mode': mode,
              'micros': watch.elapsedMicroseconds,
            });
          }
        }
      }
      expect(db.select('PRAGMA integrity_check').single.values.single, 'ok');
    } finally {
      db.dispose();
    }
    final after = (await sha256.bind(source.openRead()).first).toString();
    expect(after, before);
    final report = Platform.environment['PREFIX_JUMP_REPORT'];
    if (report != null) {
      File(report).writeAsStringSync(
        jsonEncode({
          'sourceSha256': before,
          'unchanged': true,
          'samples': samples,
          'limits':
              'Host service query-path comparison, 25 alternating rounds per '
              'target. No UI, device, cold-cache or initial ID-index construction timing.',
        }),
      );
    }
  }, skip: path == null);
}
