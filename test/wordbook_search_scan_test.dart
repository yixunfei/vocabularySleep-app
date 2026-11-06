import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/models/wordbook_page_cursor.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_import_service.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_query_worker.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_search_query.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_search_scan.dart';
import 'package:vocabulary_sleep_app/src/utils/search_text_normalizer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late AppDatabaseService service;
  late Database sql;
  late int bookId;
  const channel = MethodChannel('plugins.flutter.io/path_provider');

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('wordbook_scan_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => root.path);
    service = AppDatabaseService(WordbookImportService());
    await service.init();
    final words = [
      for (var i = 0; i < 4200; i++) 'dense$i',
      'Café',
      'rare',
      'rarely',
      '100%',
      'under_score',
      r'back\slash',
    ];
    for (final path in ['custom:scan', 'custom:other']) {
      await service.importWordbook(
        sourcePath: path,
        name: path,
        entries: [
          for (var i = 0; i < words.length; i++)
            WordEntryPayload(
              word: words[i],
              sortIndex: (words.length - i) ~/ 2,
              fields: const [
                WordFieldItem(
                  key: 'meaning',
                  label: 'Meaning',
                  value: 'shared meaning',
                ),
              ],
            ),
        ],
      );
    }
    bookId = service
        .getWordbooks()
        .singleWhere((b) => b.path == 'custom:scan')
        .id;
    sql = sqlite3.open(service.dbPath);
  });

  tearDownAll(() async {
    sql.dispose();
    service.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await root.delete(recursive: true);
  });

  List<int> reference(String query, String mode, int limit, int offset) {
    final plan = buildWordbookSearchSqlPlan(
      wordbookId: bookId,
      query: query,
      mode: mode,
    );
    return sql
        .select(
          'SELECT id FROM words WHERE ${plan.whereClause} ORDER BY sort_index,id LIMIT ? OFFSET ?',
          [...plan.parameters, limit, offset],
        )
        .map((row) => row['id'] as int)
        .toList();
  }

  test('prefix candidates preserve frozen target and rank across scopes', () {
    for (final prefix in [
      'dense',
      'dense40',
      'rare',
      'CAFÉ',
      '100%',
      'under_score',
      r'back\slash',
      'missing',
      '  ',
    ]) {
      for (final mode in ['word', 'meaning', 'fuzzy', 'all']) {
        for (final query in ['', 'shared', 'dense']) {
          final normalized = normalizeJumpText(prefix);
          final plan = buildWordbookSearchSqlPlan(
            wordbookId: bookId,
            query: query,
            mode: mode,
          );
          final rows = normalized.isEmpty
              ? const <Row>[]
              : sql.select(
                  'SELECT id,sort_index FROM words WHERE ${plan.whereClause} '
                  'AND search_word_compact LIKE ? ORDER BY sort_index,id LIMIT 1',
                  [...plan.parameters, '$normalized%'],
                );
          final expectedId = rows.isEmpty ? null : rows.single['id'];
          final expectedRank = rows.isEmpty
              ? null
              : sql.select(
                  'SELECT COUNT(*) AS n FROM words WHERE ${plan.whereClause} '
                  'AND (sort_index,id) < (?,?)',
                  [...plan.parameters, rows.single['sort_index'], expectedId],
                ).single['n'];
          expect(
            service
                .findJumpWordByPrefix(
                  bookId,
                  prefix: prefix,
                  query: query,
                  mode: mode,
                )
                ?.id,
            expectedId,
          );
          expect(
            service.findSearchOffsetByPrefix(
              bookId,
              prefix: prefix,
              query: query,
              mode: mode,
            ),
            expectedRank,
          );
        }
      }
    }
    expect(
      service.findJumpWordByPrefix(
        -1,
        prefix: 'dense',
        query: '',
        mode: 'word',
      ),
      isNull,
    );
  });

  test('sparse prefix probe does not freeze IDs across external changes', () {
    const pattern = 'probeonly%';
    final (where, params) = orderedWordbookPrefixPredicate(
      sql,
      bookId,
      pattern,
    );
    expect(where, contains('IN (SELECT'));
    final other = sqlite3.open(service.dbPath);
    final originals = other.select(
      'SELECT id,search_word_compact FROM words '
      'WHERE wordbook_id=? ORDER BY sort_index,id LIMIT 2',
      [bookId],
    );
    try {
      for (final row in originals) {
        other.execute('UPDATE words SET search_word_compact=? WHERE id=?', [
          'probeonly${row['id']}',
          row['id'],
        ]);
      }
      final ids = sql
          .select(
            'SELECT id FROM words WHERE wordbook_id=? AND $where '
            'ORDER BY sort_index,id',
            [bookId, ...params],
          )
          .map((r) => r['id']);
      expect(ids, originals.map((r) => r['id']));
    } finally {
      for (final row in originals) {
        other.execute('UPDATE words SET search_word_compact=? WHERE id=?', [
          row['search_word_compact'],
          row['id'],
        ]);
      }
      other.dispose();
    }
    expect(
      orderedWordbookPrefixPredicate(sql, bookId, 'dense%').$1,
      'search_word_compact LIKE ?',
    );
  });

  for (final query in [
    'dense',
    'rare',
    'missing',
    'CAFÉ',
    '100%',
    'under_score',
    r'back\slash',
    '  ',
  ]) {
    test('sync and worker preserve membership/order for $query', () async {
      for (final limit in [0, 1, 100, 100000]) {
        final expected = reference(query, 'word', limit, 0);
        expect(
          service
              .searchWordsLite(bookId, query: query, mode: 'word', limit: limit)
              .map((w) => w.id),
          expected,
        );
        expect(
          service
              .searchWords(bookId, query: query, mode: 'word', limit: limit)
              .map((w) => w.id),
          expected,
        );
        final worker = await searchWordbookLiteInBackground(
          databasePath: service.dbPath,
          wordbookId: bookId,
          query: query,
          mode: 'word',
          limit: limit,
        );
        final allIds = reference(query, 'word', -1, 0);
        expect(worker.entries.map((w) => w.id), expected.take(100));
        expect(worker.totalCount, allIds.length);
        expect(worker.orderedIds, allIds);
      }
      for (final offset in [-1, 1, 50, 5000]) {
        expect(
          service
              .searchWordsLite(
                bookId,
                query: query,
                mode: 'word',
                limit: 100,
                offset: offset,
              )
              .map((w) => w.id),
          reference(query, 'word', 100, offset),
        );
      }
      expect(
        service
            .searchWordsLite(bookId, query: query, mode: 'word', limit: -1)
            .map((w) => w.id),
        reference(query, 'word', -1, 0),
      );
    });
  }

  for (final mode in ['meaning', 'fuzzy', 'all', 'unknown']) {
    test('$mode preserves its original predicate and result', () async {
      final plan = buildWordbookSearchSqlPlan(
        wordbookId: bookId,
        query: 'shared',
        mode: mode,
      );
      expect(
        orderedWordbookSearchWhere(sql, plan, limit: 100),
        plan.whereClause,
      );
      final expected = reference('shared', mode, 100, 0);
      expect(
        service
            .searchWordsLite(bookId, query: 'shared', mode: mode)
            .map((w) => w.id),
        expected,
      );
      final worker = await searchWordbookLiteInBackground(
        databasePath: service.dbPath,
        wordbookId: bookId,
        query: 'shared',
        mode: mode,
        limit: 100,
      );
      expect(worker.entries.map((w) => w.id), expected);
      expect(worker.orderedIds, reference('shared', mode, -1, 0));
      expect(worker.totalCount, worker.orderedIds!.length);
    });
  }

  test('ID pages preserve requested order and wordbook isolation', () {
    final ids = reference('dense', 'word', 60, 300).reversed.toList();
    expect(service.getWordsLiteByIds(bookId, ids).map((w) => w.id), ids);
    expect(service.getWordsLiteByIds(-1, ids), isEmpty);
    expect(service.getWordsLiteByIds(bookId, []), isEmpty);
    expect(
      () => service.getWordsLiteByIds(bookId, List.filled(101, ids.first)),
      throwsArgumentError,
    );
  });

  test('bidirectional cursors preserve tied sort order and book isolation', () {
    final all = service.getWordsLite(bookId, limit: 10000);
    WordbookPageCursor boundary(WordEntry word, bool before, {int? book}) =>
        WordbookPageCursor(
          wordbookId: book ?? bookId,
          sortIndex: word.sortIndex!,
          wordId: word.id!,
          before: before,
        );
    for (final offset in [1, 60, 2040, all.length - 5]) {
      final expected = all.skip(offset).take(60).map((w) => w.id).toList();
      expect(
        service
            .getWordsLiteAtCursor(boundary(all[offset - 1], false))
            .map((w) => w.id),
        expected,
      );
      if (offset + 60 < all.length) {
        expect(
          service
              .getWordsLiteAtCursor(boundary(all[offset + 60], true))
              .map((w) => w.id),
          expected,
        );
      }
    }
    expect(service.getWordsLiteAtCursor(boundary(all.first, true)), isEmpty);
    expect(service.getWordsLiteAtCursor(boundary(all.last, false)), isEmpty);
    expect(
      service.getWordsLiteAtCursor(boundary(all.first, false, book: -1)),
      isEmpty,
    );
    expect(
      service.getWordsLiteAtCursor(boundary(all.first, false), limit: 0),
      isEmpty,
    );
    expect(
      () =>
          service.getWordsLiteAtCursor(boundary(all.first, false), limit: 101),
      throwsRangeError,
    );
  });

  test(
    'prefix, initial and ID positions use list order rather than ID order',
    () {
      final all = service.getWordsLite(bookId, limit: 10000);
      final prefixIndex = all.indexWhere((w) => w.word.startsWith('dense40'));
      expect(
        service.findSearchOffsetByPrefix(
          bookId,
          prefix: 'dense40',
          query: '',
          mode: 'word',
        ),
        prefixIndex,
      );
      expect(
        service.findSearchOffsetByInitial(
          bookId,
          initial: 'D',
          query: '',
          mode: 'word',
        ),
        all.indexWhere((w) => w.word.startsWith('dense')),
      );
      expect(
        service.findSearchOffsetByInitial(
          bookId,
          initial: '#',
          query: '',
          mode: 'word',
        ),
        all.indexWhere((w) => !RegExp(r'^[A-Za-z]').hasMatch(w.word)),
      );
      for (final index in [0, 60, 2000, all.length - 1]) {
        expect(
          service.findSearchOffsetByWordId(
            bookId,
            wordId: all[index].id!,
            query: '',
            mode: 'word',
          ),
          index,
        );
      }
      final matches = all.where((w) => w.word.contains('dense40')).toList();
      expect(
        service.findSearchOffsetByWordId(
          bookId,
          wordId: matches.last.id!,
          query: 'dense40',
          mode: 'word',
        ),
        matches.length - 1,
      );
      expect(
        service.findSearchOffsetByWordId(
          bookId,
          wordId: all.first.id!,
          query: 'missing',
          mode: 'word',
        ),
        isNull,
      );
    },
  );

  test('probe does not freeze results across a concurrent change', () {
    final plan = buildWordbookSearchSqlPlan(
      wordbookId: bookId,
      query: 'newneedle',
      mode: 'word',
    );
    final where = orderedWordbookSearchWhere(sql, plan, limit: 100);
    final id = sql.select('SELECT id FROM words WHERE wordbook_id=? LIMIT 1', [
      bookId,
    ]).single['id'];
    sql.execute('BEGIN');
    try {
      sql.execute('UPDATE words SET search_word=? WHERE id=?', [
        'newneedle',
        id,
      ]);
      expect(
        sql
            .select('SELECT id FROM words WHERE $where', plan.parameters)
            .map((r) => r['id']),
        [id],
      );
    } finally {
      sql.execute('ROLLBACK');
    }
  });
}
