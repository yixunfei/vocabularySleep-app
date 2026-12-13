import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/practice_content_index.dart';
import 'package:vocabulary_sleep_app/src/models/practice_question_type.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/repositories/practice_meaning_sql_index.dart';
import 'package:vocabulary_sleep_app/src/services/learning/pinned_practice_question.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_content_policy.dart';

WordEntry word(String meaning, {String lemma = 'word'}) => WordEntry(
  wordbookId: 1,
  word: lemma,
  primaryGloss: meaning,
  fields: const [],
  rawContent: '',
);

void main() {
  test(
    'SQL pool preserves first text, Unicode and contiguous unique positions',
    () {
      final pool = PracticeMeaningSqlIndex();
      addTearDown(pool.dispose);
      pool.append([' First! ', 'FIRST', '---', 'ثاني', '三番目']);
      pool.append([' first ', 'élève', 'eleve', 'a\u0301']);
      expect(pool.length, 6);
      expect(List.generate(pool.length, pool.at), [
        'First!',
        'ثاني',
        '三番目',
        'élève',
        'eleve',
        'a\u0301',
      ]);
      expect(pool.indexOf('first'), 0);
      expect(pool.indexOf('absent'), isNull);
      expect(() => pool.at(6), throwsRangeError);
      expect(() => pool.append(List.filled(61, 'x')), throwsArgumentError);
      expect(pool.length, 6);
    },
  );

  test('SQL candidates exactly match seeded legacy sampling and gaps', () {
    final texts = [' first ', 'FIRST', 'ثاني', '三番目', 'élève', 'eleve', '---'];
    final pool = PracticeMeaningSqlIndex()..append(texts);
    addTearDown(pool.dispose);
    final legacy = PracticeContentIndex(texts);
    for (var seed = 0; seed < 100; seed++) {
      for (final text in [...texts, 'external']) {
        final target = word(text);
        final old = PracticeContentPolicy.fromIndex(
          legacy,
          random: Random(seed),
        );
        final next = PracticeContentPolicy.fromPool(pool, random: Random(seed));
        expect(next.supported(target), old.supported(target));
        expect(next.meaningOptions(target), old.meaningOptions(target));
      }
    }
  });

  test('50k unique rows stay addressable and overflowing batch rolls back', () {
    final pool = PracticeMeaningSqlIndex();
    addTearDown(pool.dispose);
    for (var i = 0; i < 50000; i += 60) {
      pool.append(List.generate(min(60, 50000 - i), (n) => 'meaning${i + n}'));
    }
    expect(pool.length, 50000);
    expect(pool.at(49999), 'meaning49999');
    expect(() => pool.append(['meaning0', 'overflow']), throwsStateError);
    expect(pool.length, 50000);
    expect(pool.indexOf('overflow'), isNull);
    expect(
      PracticeContentPolicy.fromPool(
        pool,
      ).meaningOptions(word('meaning25000')).toSet(),
      hasLength(4),
    );
    pool.append(['MEANING0']);
    expect(pool.at(0), 'meaning0');
    pool.dispose();
    pool.dispose();
    expect(() => pool.length, throwsStateError);
    expect(() => pool.append([]), throwsStateError);
  });

  test('prepared question preserves mixed rotation and content fallback', () {
    final pool = PracticeMeaningSqlIndex()..append(['one', 'two', 'three']);
    final policy = PracticeContentPolicy.fromPool(pool);
    PinnedPracticeQuestion prepare(
      WordEntry target,
      PracticeQuestionType type,
      int position,
    ) => PinnedPracticeQuestion(
      snapshotId: 'pin',
      position: position,
      word: target,
      requested: type,
      policy: policy,
    );
    final prepared = List.generate(
      3,
      (i) => prepare(word('one'), PracticeQuestionType.mixed, i),
    );
    expect(prepared.map((q) => q.resolved), [
      PracticeQuestionType.flashcard,
      PracticeQuestionType.meaningChoice,
      PracticeQuestionType.spelling,
    ]);
    expect(prepared[1].options.toSet(), {'one', 'two', 'three'});
    expect(prepared[1].mixedReduced, isFalse);
    expect(
      prepare(word(''), PracticeQuestionType.meaningChoice, 0).gap,
      PracticeContentGap.meaning,
    );
    expect(
      prepare(
        word('one', lemma: '---'),
        PracticeQuestionType.spelling,
        0,
      ).resolved,
      PracticeQuestionType.flashcard,
    );
    expect(
      prepare(
        word('one', lemma: '---'),
        PracticeQuestionType.mixed,
        1,
      ).mixedReduced,
      isTrue,
    );
    pool.dispose();
    expect(prepared[1].options.toSet(), {'one', 'two', 'three'});
    expect(() => prepared[1].options.add('x'), throwsUnsupportedError);
  });
}
