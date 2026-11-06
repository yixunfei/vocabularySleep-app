import 'dart:convert';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/services/learning/special_collection_worker.dart';
import 'test_support/practice_recovery_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PracticeRecoveryHarness h;
  setUp(() async {
    h = PracticeRecoveryHarness();
    await h.setUp();
  });
  tearDown(() => h.tearDown());

  test(
    'worker preserves missing UID raw and child-table field identities',
    () async {
      final book = h.database.getWordbooks().singleWhere(
        (b) => b.path == 'builtin:favorites',
      );
      for (var i = 0; i < 103; i++) {
        h.database.upsertWord(
          book.id,
          WordEntryPayload(
            word: 'fallback $i',
            rawContent: 'raw $i',
            fields: [
              if (i >= 101)
                const WordFieldItem(
                  key: 'meaning',
                  label: 'meaning',
                  value: 'child meaning',
                ),
            ],
          ),
        );
      }
      final rows = h.sql.select(
        'SELECT id,word,entry_json FROM words WHERE wordbook_id=?',
        [book.id],
      );
      for (final row in rows) {
        final json =
            jsonDecode(row['entry_json'] as String) as Map<String, dynamic>;
        json['word'] = row['word'];
        json['entryUid'] = null;
        json['primaryGloss'] = null;
        if (json['word'] == 'fallback 100') {
          json['entryUid'] = 'inline-only-uid';
        }
        // Last member exercises child-table fallback, not inline fields.
        if (json['word'] == 'fallback 102') json['fields'] = [];
        if (json['word'] == 'fallback 101') {
          json['fields'] = [
            const WordFieldItem(
              key: 'meaning',
              label: 'meaning',
              value: 'inline conflict',
            ).toJsonMap(),
          ];
        }
        h.sql.execute(
          'UPDATE words SET entry_uid=NULL,primary_gloss=NULL,meaning=NULL,entry_json=? WHERE id=?',
          [jsonEncode(json), row['id']],
        );
      }
      final expected = h.database
          .getWords(book.id, limit: -1)
          .map((w) => w.collectionReferenceKey)
          .toSet();
      expect(expected, contains('word:fallback 0|gloss:raw 0'));
      expect(expected, contains('entry:inline-only-uid'));
      expect(expected, contains('word:fallback 102|gloss:child meaning'));
      expect(expected, contains('word:fallback 101|gloss:child meaning'));
      final restored = await readSpecialCollectionsInBackground(
        databasePath: h.database.dbPath,
        favoriteBookId: book.id,
        taskBookId: null,
      );
      expect(restored.favorites, expected);
    },
  );

  test(
    'startup restores all favorite and task identities beyond 100 rows',
    () async {
      final expected = <String, Set<String>>{};
      for (final path in ['builtin:favorites', 'builtin:task']) {
        final book = h.database.getWordbooks().singleWhere(
          (b) => b.path == path,
        );
        // Two exact pages plus a tail; raw-only identity must use full entries.
        for (var i = 0; i < 203; i++) {
          h.database.upsertWord(
            book.id,
            WordEntryPayload(
              word: 'item $i',
              rawContent: 'raw identity $i',
              fields: const [],
              primaryGloss: i == 202 ? '' : 'meaning $i',
            ),
          );
        }
        expected[path] = h.database
            .getWords(book.id, limit: -1)
            .map((w) => w.collectionReferenceKey)
            .toSet();
        expect(expected[path], hasLength(203));
      }
      await h.state.init();
      expect(h.state.favorites, expected['builtin:favorites']);
      expect(h.state.taskWords, expected['builtin:task']);
      final books = h.database.getWordbooks();
      final restored = await readSpecialCollectionsInBackground(
        databasePath: h.database.dbPath,
        favoriteBookId: books
            .singleWhere((b) => b.path == 'builtin:favorites')
            .id,
        taskBookId: books.singleWhere((b) => b.path == 'builtin:task').id,
      );
      expect(restored.favorites, expected['builtin:favorites']);
      expect(restored.tasks, expected['builtin:task']);
      // A later special-book refresh must not truncate the other collection.
      await h.state.clearTaskWordbook();
      expect(h.state.taskWords, isEmpty);
      expect(h.state.favorites, expected['builtin:favorites']);
    },
  );
}
