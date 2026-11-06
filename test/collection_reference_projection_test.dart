import 'package:vocabulary_sleep_app/src/models/word_collection_reference.dart';
import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry_lite_decoder.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';

// Frozen pre-projection identity rule, including its normalization stages.
String reference(WordEntry entry) {
  final uid = sanitizeDisplayText(entry.entryUid ?? '');
  if (uid.isNotEmpty) return 'entry:$uid';
  final gloss = sanitizeDisplayText(
    entry.primaryGloss ?? entry.summaryMeaningText,
  );
  if (gloss.isNotEmpty) {
    return 'word:${sanitizeDisplayText(entry.word)}|gloss:$gloss';
  }
  final raw = sanitizeDisplayText(entry.rawContent);
  if (raw.isNotEmpty) return 'word:${sanitizeDisplayText(entry.word)}|raw:$raw';
  return 'word:${sanitizeDisplayText(entry.word)}';
}

void main() {
  test('scalar and model collection keys match the frozen identity rules', () {
    final random = Random(544);
    final values = <String?>[
      null,
      '',
      '  ',
      'word',
      'Word',
      'ÄPFEL',
      'İSTANBUL',
      'ΣΟΣ',
      '中 文',
      'word|gloss:x',
      'entry:uid',
      r'word\nline',
      r'word\\nline',
      r'word\\\\nline',
      'a\t b',
      'a\r\nb',
      '\u0000',
      r'\t',
    ];
    for (var i = 0; i < 5000; i++) {
      String? pick() => values[random.nextInt(values.length)];
      final row = <String, Object?>{
        'id': i + 1,
        'wordbook_id': 1,
        'word': pick(),
        'entry_uid': pick(),
        'primary_gloss': pick(),
        'meaning': pick(),
      };
      final entry = wordEntryFromLiteRow(row);
      for (final key in [reference(entry), entry.word]) {
        final history = CollectionReferenceMatcher({
          key.trim().toLowerCase(),
        }, trackedHistory: true);
        expect(mayMatchCollectionReferenceFromLiteRow(row, history), isTrue);
        expect(
          history.contains(collectionReferenceFromLiteRow(row)) ||
              history.matchesLegacyWord(entry.word),
          isTrue,
        );
      }

      expect(entry.collectionReferenceKey, reference(entry));
      final matcher = CollectionReferenceMatcher({
        reference(entry),
        'word:unrelated|gloss:x',
      });
      expect(
        mayMatchCollectionReferenceFromLiteRow(row, matcher),
        isTrue,
        reason: 'row $row',
      );
      expect(
        collectionReferenceFromLiteRow(row),
        reference(entry),
        reason: 'row $row',
      );
      final rich = WordEntry(
        id: i + 1,
        wordbookId: 1,
        word: pick() ?? '',
        entryUid: pick(),
        primaryGloss: pick(),
        meaning: pick(),
        rawContent: pick() ?? '',
      );
      expect(rich.collectionReferenceKey, reference(rich));
    }
  });
  test(
    'collection matching preserves caller scope and fails on missing identities',
    () {
      final sql = sqlite3.openInMemory();
      try {
        sql.execute(
          'CREATE TABLE words(id INTEGER PRIMARY KEY,wordbook_id INTEGER,word TEXT,entry_uid TEXT,primary_gloss TEXT,meaning TEXT)',
        );
        final insert = sql.prepare('INSERT INTO words VALUES (?,7,?,?,?,?)');
        for (var i = 1; i <= 520; i++) {
          insert.execute([
            i,
            'same',
            i.isOdd ? 'uid$i' : null,
            'gloss$i',
            null,
          ]);
        }
        insert.dispose();
        sql.execute("INSERT INTO words VALUES (999,8,'same','uid1',NULL,NULL)");
        final db = AppDatabaseService.forPracticeWriter(sql, ':memory:');
        final ids = [for (var i = 520; i > 0; i--) i, 1];
        expect(
          db.findWordIdsByCollectionKeys(7, ids, {
            'entry:uid1',
            'word:same|gloss:gloss520',
          }),
          [520, 1, 1],
        );
        expect(
          db.findWordIdsByCollectionKeys(7, ids, {
            'same',
          }, trackedHistory: true),
          ids,
        );
        expect(
          db.findWordIdsByCollectionKeys(7, ids, {
            'entry:uid1',
          }, trackedHistory: true),
          [1, 1],
        );
        expect(db.findWordIdsByCollectionKeys(7, ids, {'missing'}), isEmpty);
        expect(db.findWordIdsByCollectionKeys(7, ids, {}), isEmpty);
        // A tail failure must release both shapes and never cache edited rows.
        expect(
          () =>
              db.findWordIdsByCollectionKeys(7, [...ids, 521], {'entry:uid1'}),
          throwsStateError,
        );
        sql.execute("UPDATE words SET entry_uid='changed' WHERE id=1");
        expect(db.findWordIdsByCollectionKeys(7, ids, {'entry:uid1'}), isEmpty);
        expect(db.findWordIdsByCollectionKeys(7, ids, {'entry:changed'}), [
          1,
          1,
        ]);
        sql.execute("UPDATE words SET entry_uid='uid1' WHERE id=1");
        expect(
          () => db.findWordIdsByCollectionKeys(7, [999], {'entry:uid1'}),
          throwsStateError,
        );
        expect(
          () => db.findWordIdsByCollectionKeys(7, [521], {'missing'}),
          throwsStateError,
        );
        sql.execute(
          "INSERT INTO words VALUES (1000,7,'a|gloss:x',NULL,'z',NULL)",
        );
        sql.execute(
          "INSERT INTO words VALUES (1001,7,'a',NULL,'x|gloss:z',NULL)",
        );
        // Preserve existing identity behavior even with delimiters in content.
        expect(
          db.findWordIdsByCollectionKeys(
            7,
            [1000, 1001],
            {'word:a|gloss:x|gloss:z'},
          ),
          [1000, 1001],
        );
      } finally {
        sql.dispose();
      }
    },
  );
}
