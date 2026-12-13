import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_practice_content_snapshot_v2.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/repositories/rollback_practice_content_store_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_rollback_capture_v2.dart';
import 'test_support/rollback_practice_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RollbackPracticeHarness h;
  setUp(() async {
    h = RollbackPracticeHarness();
    await h.setUp();
  });
  tearDown(() => h.tearDown());
  const request = '11111111-1111-4111-8111-111111111111';
  Future<LexiconPracticeContentSnapshotV2> capture(
    List<int> ids, {
    String? id,
    int? book,
    PracticeContentScopeV2 scope = PracticeContentScopeV2.wordbook,
  }) => captureRollbackPracticeContentV2(
    applicationPath: h.database.dbPath,
    wordbookId: book ?? h.book,
    orderedIds: ids,
    requestId: id,
    scope: scope,
  );
  T read<T>(T Function(RollbackPracticeContentStoreV2) action) {
    h.sql.execute('BEGIN');
    try {
      return action(RollbackPracticeContentStoreV2(h.sql));
    } finally {
      h.sql.execute('ROLLBACK');
    }
  }

  void edit(int id, String word) {
    final entry = h.database.getFullWordsByIds([id])[id]!;
    h.database.updateWord(
      wordbookId: entry.wordbookId,
      sourceWord: entry.word,
      sourceWordId: id,
      payload: entry.toPayload().copyWith(word: word),
    );
  }

  test(
    'captures current legacy edits and repeated positions independently of historical pins',
    () async {
      final snapshot = await capture([
        h.words[1].id!,
        h.words[0].id!,
        h.words[1].id!,
      ], id: request);
      final before = read(
        (store) => store.page(snapshot.id, offset: 0, limit: 3),
      );
      expect(before.map((w) => w.word), ['live beta', 'alpha', 'live beta']);
      expect(before.first.displayMeaning, 'later meaning');
      final reference = jsonDecode(before.first.sourcePayloadJson!) as Map;
      expect(reference['schema'], 'lexicon.legacy.ref.v1');
      expect(reference.containsKey('package_id'), false);
      expect(reference['word_id'], h.words[1].id);
      edit(h.words[1].id!, 'later again');
      expect(
        (await capture([
          h.words[1].id!,
          h.words[0].id!,
          h.words[1].id!,
        ], id: request)).id,
        snapshot.id,
      );
      expect(
        read(
          (store) => store.page(snapshot.id, offset: 0, limit: 1),
        ).single.word,
        'live beta',
      );
      final newer = await capture([h.words[1].id!]);
      expect(
        read((store) => store.page(newer.id, offset: 0, limit: 1)).single.word,
        'later again',
      );
      expect(
        (await h.repository.readPracticeContent(
          h.snapshot.id,
          offset: 1,
          limit: 1,
        )).single.word,
        'beta',
      );
      expect(
        h.sql.select('SELECT * FROM lexicon_rollback_capture_contents'),
        hasLength(3),
      );
      expect(
        h.sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(1),
      );
    },
  );

  test(
    'new words preserve complete DTO, media URI, typed source and source book across explicit scope',
    () async {
      h.sql.execute(
        "INSERT INTO wordbooks(name,path) VALUES('new','fixture:new')",
      );
      final book = h.sql.lastInsertRowId;
      h.database.addWord(
        book,
        const WordEntryPayload(
          word: 'new word',
          sourcePayloadJson: '{"nested":[null,true,9007199254740993]}',
          fields: [
            WordFieldItem(
              key: 'meaning',
              label: 'Custom label',
              value: 'new meaning',
              tags: ['tag'],
              media: [
                WordFieldMediaItem(
                  type: WordFieldMediaType.audio,
                  source: 'https://example.invalid/audio.mp3',
                ),
              ],
            ),
          ],
        ),
      );
      final word = h.database.getWords(book).single;
      await expectLater(capture([word.id!]), throwsStateError);
      final snapshot = await capture([
        h.words.first.id!,
        word.id!,
      ], scope: PracticeContentScopeV2.explicitQueue);
      final result = read((store) => store.positions(snapshot.id, [1, 0, 1]));
      expect(result.map((w) => w.id), [word.id, h.words.first.id, word.id]);
      expect(result.first.wordbookId, book);
      final restored = result.first.copyWith(
        sourcePayloadJson: word.sourcePayloadJson,
      );
      expect(restored.toJsonMap(), word.toJsonMap());
      h.database.deleteWordByEntryIdentity(book, word);
      expect(
        read((store) => store.positions(snapshot.id, [1])).single.word,
        'new word',
      );
    },
  );

  test(
    'collection scope checks membership and request replay retains the original selection',
    () async {
      final task = h.database.getSpecialWordbook('task')!.id;
      final entry = h.database
          .getFullWordsByIds([h.words.first.id!])
          .values
          .single;
      h.database.upsertWord(task, entry.toPayload());
      final snapshot = await capture(
        [entry.id!, entry.id!],
        book: task,
        id: request,
      );
      h.database.deleteWordByEntryIdentity(task, entry);
      expect(
        (await capture([entry.id!, entry.id!], book: task, id: request)).id,
        snapshot.id,
      );
      await expectLater(capture([entry.id!], book: task), throwsStateError);
      await expectLater(
        capture([entry.id!], book: task, id: request),
        throwsStateError,
      );
      await expectLater(
        capture([entry.id!, entry.id!], id: request),
        throwsStateError,
      );
      await expectLater(
        capture(
          [entry.id!, entry.id!],
          book: task,
          id: request,
          scope: PracticeContentScopeV2.explicitQueue,
        ),
        throwsStateError,
      );
      expect(
        read((store) => store.positions(snapshot.id, [0])).single.wordbookId,
        h.book,
      );
    },
  );

  test(
    'mid-capture failure rolls back metadata, new content and every position',
    () async {
      await capture([h.words.first.id!]);
      final counts = ['snapshots', 'contents', 'items']
          .map(
            (name) => h.sql
                .select('SELECT count(*) n FROM lexicon_rollback_capture_$name')
                .single['n'],
          )
          .toList();
      edit(h.words.first.id!, 'new version');
      await expectLater(
        capture([h.words.first.id!, 999999], id: request),
        throwsStateError,
      );
      expect(
        ['snapshots', 'contents', 'items'].map(
          (name) => h.sql
              .select('SELECT count(*) n FROM lexicon_rollback_capture_$name')
              .single['n'],
        ),
        counts,
      );
      expect(
        (await capture([
          h.words.first.id!,
          h.words[1].id!,
        ], id: request)).length,
        2,
      );
    },
  );

  test(
    'parallel identical requests commit once and do not retain mutable input lists',
    () async {
      final ids = [h.words.first.id!, h.words[1].id!];
      final first = capture(ids, id: request);
      final second = capture(ids, id: request);
      ids[0] = h.words[2].id!;
      final results = await Future.wait([first, second]);
      expect(results.map((s) => s.id), [request, request]);
      expect(
        h.sql.select('SELECT * FROM lexicon_rollback_capture_snapshots'),
        hasLength(1),
      );
      expect(
        read(
          (store) => store.page(request, offset: 0, limit: 2),
        ).map((w) => w.id),
        [h.words.first.id, h.words[1].id],
      );
    },
  );

  test('unknown capture triggers cannot modify the source application', () async {
    await capture([h.words.first.id!]);
    final before = h.database
        .getWordsLiteByIds(h.book, [h.words.first.id!])
        .single
        .word;
    h.sql.execute(
      "CREATE TRIGGER corrupt_capture AFTER INSERT ON lexicon_rollback_capture_snapshots BEGIN UPDATE words SET word='injected'; END",
    );
    await expectLater(capture([h.words.first.id!]), throwsStateError);
    expect(
      h.database.getWordsLiteByIds(h.book, [h.words.first.id!]).single.word,
      before,
    );
    expect(
      h.sql.select('SELECT * FROM lexicon_rollback_capture_snapshots'),
      hasLength(1),
    );
  });

  test(
    'corrupt checksum or identity rejects reads, replay and dedup reuse',
    () async {
      final snapshot = await capture([h.words.first.id!], id: request);
      final original = h.sql
          .select('SELECT word_json FROM lexicon_rollback_capture_contents')
          .single['word_json'];
      h.sql.execute(
        "UPDATE lexicon_rollback_capture_contents SET word_json='{}'",
      );
      expect(
        () => read((store) => store.page(snapshot.id, offset: 0, limit: 1)),
        throwsFormatException,
      );
      await expectLater(
        capture([h.words.first.id!], id: request),
        throwsFormatException,
      );
      await expectLater(capture([h.words.first.id!]), throwsStateError);
      h.sql.execute(
        'UPDATE lexicon_rollback_capture_contents SET word_json=?,word_id=99',
        [original],
      );
      expect(
        () => read((store) => store.page(snapshot.id, offset: 0, limit: 1)),
        throwsFormatException,
      );
    },
  );

  test(
    'fifty thousand positions deduplicate one word without changing order or bounds',
    () async {
      final snapshot = await capture(
        List.filled(50000, h.words.first.id!),
        id: request,
      );
      expect(
        h.sql.select('SELECT * FROM lexicon_rollback_capture_contents'),
        hasLength(1),
      );
      expect(
        read((store) => store.page(snapshot.id, offset: 49998, limit: 60)),
        hasLength(2),
      );
      expect(
        read((store) => store.page(snapshot.id, offset: 50000, limit: 1)),
        isEmpty,
      );
      expect(
        () => read((store) => store.page(snapshot.id, offset: 0, limit: 61)),
        throwsArgumentError,
      );
      expect(
        () => read((store) => store.positions(snapshot.id, [50000])),
        throwsArgumentError,
      );
      await expectLater(
        capture(List.filled(50001, h.words.first.id!)),
        throwsArgumentError,
      );
      h.sql.execute(
        'DELETE FROM lexicon_rollback_capture_items WHERE question_index=49999',
      );
      await expectLater(
        capture(List.filled(50000, h.words.first.id!), id: request),
        throwsStateError,
      );
    },
  );

  test(
    'source and page budgets reject oversized content and permit smaller page retry',
    () async {
      final id = h.words.first.id!;
      final entry = h.database.getFullWordsByIds([id])[id]!;
      h.database.updateWord(
        wordbookId: h.book,
        sourceWordId: id,
        sourceWord: entry.word,
        payload: entry.toPayload().copyWith(
          fields: [
            WordFieldItem(
              key: 'meaning',
              label: 'Meaning',
              value: 'x' * 300000,
            ),
          ],
        ),
      );
      final snapshot = await capture(List.filled(60, id));
      expect(
        () => read((store) => store.page(snapshot.id, offset: 0, limit: 60)),
        throwsA(isA<PracticeContentPageLimitException>()),
      );
      expect(
        read((store) => store.page(snapshot.id, offset: 0, limit: 1)),
        hasLength(1),
      );
      h.sql.execute(
        'UPDATE word_fields SET field_value_json=? WHERE word_id=?',
        [' ' * (4 * 1024 * 1024 + 1), id],
      );
      await expectLater(capture([id]), throwsFormatException);
    },
  );

  test(
    'non-rollback inputs, conflicting namespaces and historical request IDs are refused',
    () async {
      await expectLater(
        captureRollbackPracticeContentV2(
          applicationPath: h.current,
          wordbookId: h.book,
          orderedIds: [h.words.first.id!],
        ),
        throwsA(isA<SqliteException>()),
      );
      await expectLater(
        capture([h.words.first.id!], id: h.snapshot.id),
        throwsStateError,
      );
      expect(
        h.sql.select(
          "SELECT name FROM sqlite_master WHERE name LIKE 'lexicon_rollback_capture_%'",
        ),
        isEmpty,
      );
      h.sql.execute(
        'CREATE TABLE lexicon_rollback_capture_meta(version INTEGER); INSERT INTO lexicon_rollback_capture_meta VALUES(99)',
      );
      await expectLater(capture([h.words.first.id!]), throwsStateError);
      expect(
        h.sql
            .select('SELECT version FROM lexicon_rollback_capture_meta')
            .single['version'],
        99,
      );
    },
  );
}
