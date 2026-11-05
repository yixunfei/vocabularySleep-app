import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';

String _query(int count, bool direct, {bool range = false}) =>
    'SELECT id,word FROM words ${direct ? 'NOT INDEXED ' : ''}'
    'WHERE wordbook_id=? AND id '
    '${range ? 'BETWEEN ? AND ?' : 'IN (${List.filled(count, '?').join(',')})'}';

List<String> _read(
  Database db,
  int book,
  List<int> ids, {
  required bool direct,
  required bool reuse,
  bool range = false,
}) {
  final statements = <String, PreparedStatement>{};
  final output = <String>[];
  try {
    for (var start = 0; start < ids.length; start += 500) {
      final batch = ids.sublist(start, (start + 500).clamp(0, ids.length));
      var low = batch.first, high = batch.first;
      if (range) {
        for (final id in batch) {
          if (id < low) low = id;
          if (id > high) high = id;
        }
      }
      final useRange = range && low > 0 && high - low < batch.length;
      final query = _query(batch.length, direct, range: useRange);
      final params = <Object?>[
        book,
        if (useRange) ...[low, high] else ...batch,
      ];
      final rows = reuse
          ? (statements[query] ??= db.prepare(query)).select(params)
          : db.select(query, params);
      final words = {
        for (final row in rows)
          row['id'] as int: sanitizeDisplayText('${row['word'] ?? ''}'),
      };
      for (final id in batch) {
        final word = words[id];
        if (word == null) throw StateError('Missing requested word');
        output.add(word);
      }
    }
    expect(statements.length, lessThanOrEqualTo(3));
    return output;
  } finally {
    for (final statement in statements.values) {
      statement.dispose();
    }
  }
}

void _verifyEdges(
  Database sql,
  int book,
  List<int> ids,
  List<String> expected,
) {
  for (final direct in [false, true]) {
    final mixed = [...ids.take(499), ids.first, ids.last, ids.first];
    expect(_read(sql, book, mixed, direct: direct, reuse: true, range: true), [
      ...expected.take(499),
      expected.first,
      expected.last,
      expected.first,
    ]);
    expect(
      () =>
          _read(sql, -1, [ids.first], direct: direct, reuse: true, range: true),
      throwsStateError,
    );
  }
  for (final direct in [false, true]) {
    for (final reuse in [false, true]) {
      final duplicateIds = [...ids.take(499), ids.first, ids.last, ids.first];
      expect(_read(sql, book, duplicateIds, direct: direct, reuse: reuse), [
        ...expected.take(499),
        expected.first,
        expected.last,
        expected.first,
      ]);
      expect(
        () => _read(sql, -1, [ids.first], direct: direct, reuse: reuse),
        throwsStateError,
      );
    }
  }
}

void main() {
  final path = Platform.environment['REAL_50K_DATABASE'];
  test(
    'real50k scalar SQL variants preserve complete ordered headwords',
    () async {
      final source = File(path!);
      final before = (await sha256.bind(source.openRead()).first).toString();
      final sql = sqlite3.open(path, mode: OpenMode.readOnly);
      final report = <String, Object?>{'sourceSha256': before};
      try {
        final rows = sql.select(
          'SELECT id,wordbook_id,word FROM words ORDER BY sort_index,id',
        );
        expect(rows, hasLength(50000));
        final book = rows.first['wordbook_id'] as int;
        // 49990 mirrors PLAN573; repeat IDs across the batch boundary as well.
        final ids = [for (final row in rows.skip(10)) row['id'] as int];
        final expected = [
          for (final row in rows.skip(10))
            sanitizeDisplayText(row['word'] as String),
        ];
        final timings = <String, List<int>>{};
        final plans = <String, Object?>{};
        for (var round = 0; round < 8; round++) {
          final variants = round.isEven
              ? [0, 1, 2, 3, 4, 5]
              : [5, 4, 3, 2, 1, 0];
          for (final variant in variants) {
            final direct = variant.isOdd;
            final reuse = variant >= 2;
            final range = variant >= 4;
            final name =
                '${direct ? 'primaryKey' : 'default'}_${reuse ? 'reuse' : 'prepareEach'}${range ? '_range' : ''}';
            final watch = Stopwatch()..start();
            final result = _read(
              sql,
              book,
              ids,
              direct: direct,
              reuse: reuse,
              range: range,
            );
            watch.stop();
            expect(result, expected);
            (timings[name] ??= []).add(watch.elapsedMicroseconds);
            plans[name] ??= sql
                .select(
                  'EXPLAIN QUERY PLAN ${_query(500, direct, range: range)}',
                  [
                    book,
                    if (range) ...[ids.first, ids[499]] else ...ids.take(500),
                  ],
                )
                .map((r) => r['detail'])
                .toList();
          }
        }
        _verifyEdges(sql, book, ids, expected);
        report.addAll({
          'rows': 50000,
          'requestedIds': ids.length,
          'sqliteVersion': sql
              .select('SELECT sqlite_version() AS v')
              .single['v'],
          'orderedHeadwordsSha256': sha256
              .convert(utf8.encode(jsonEncode(expected)))
              .toString(),
          'plans': plans,
          'timingsMicros': timings,
          'fullSequenceEquivalent': true,
          'limitations':
              'Eight alternating calls per variant on the same warm read-only '
              'connection; not cold OS cache, AOT/device p95 or page latency. '
              'Prepared statements live for one method invocation, maximum three shapes. '
              'Range requires positive IDs and interval size no larger than batch length.',
        });
      } finally {
        sql.dispose();
        report['sourceUnchanged'] =
            (await sha256.bind(source.openRead()).first).toString() == before;
        final output = Platform.environment['HEADWORD_PROFILE_REPORT'];
        if (output != null) File(output).writeAsStringSync(jsonEncode(report));
        expect(report['sourceUnchanged'], true);
      }
    },
    skip: path == null,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
