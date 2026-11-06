import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_search_scan.dart';

void main() {
  final path = Platform.environment['REAL_50K_DATABASE'];
  test('real50k prefix target reuse preserves target and rank', () async {
    final source = File(path!);
    final before = (await sha256.bind(source.openRead()).first).toString();
    final db = sqlite3.open(path, mode: OpenMode.readOnly);
    final samples = <Map<String, Object?>>[];
    final sqlSamples = <Map<String, Object?>>[];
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
      for (final pattern in ['a%', 'b%', 'c%', 'missingprefix%']) {
        const columns =
            'id,wordbook_id,word,meaning,entry_uid,primary_gloss,'
            'schema_version,sort_index,extension_json,entry_json,source_payload_json';
        final originalSql =
            'SELECT $columns FROM words WHERE wordbook_id=? '
            'AND search_word_compact LIKE ? ORDER BY sort_index,id LIMIT 1';
        final expected = db
            .select(originalSql, [bookId, pattern])
            .map((row) => Map<String, Object?>.from(row))
            .toList();
        for (var round = 0; round < 25; round++) {
          for (final optimized
              in round.isEven ? [false, true] : [true, false]) {
            final watch = Stopwatch()..start();
            final (where, params) = optimized
                ? orderedWordbookPrefixPredicate(db, bookId, pattern)
                : ('search_word_compact LIKE ?', <Object?>[pattern]);
            final result = db.select(
              'SELECT $columns FROM words '
              'WHERE wordbook_id=? AND $where ORDER BY sort_index,id LIMIT 1',
              [bookId, ...params],
            );
            watch.stop();
            expect(
              result.map((row) => Map<String, Object?>.from(row)).toList(),
              expected,
            );
            sqlSamples.add({
              'pattern': pattern,
              'optimized': optimized,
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
          'sqlSamples': sqlSamples,
          'limits':
              'Host service query-path comparison, 25 alternating rounds per '
              'target. No UI, device, cold-cache or initial ID-index construction timing.',
        }),
      );
    }
  }, skip: path == null);
}
