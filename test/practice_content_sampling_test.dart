import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_content_policy.dart';

class ScriptedRandom implements Random {
  ScriptedRandom(this.draws);
  final List<int> draws;
  final bounds = <int>[];
  @override
  int nextInt(int max) {
    final value = bounds.length < draws.length ? draws[bounds.length] : 0;
    expect(value, inExclusiveRange(-1, max));
    bounds.add(max);
    return value;
  }

  @override
  bool nextBool() => throw UnsupportedError('nextBool');
  @override
  double nextDouble() => throw UnsupportedError('nextDouble');
}

WordEntry entry(int i) => WordEntry(
  wordbookId: 1,
  word: 'word$i',
  primaryGloss: 'meaning$i',
  rawContent: '',
  fields: const [],
);

void main() {
  test('small queues preserve two-distractor fallback boundary', () {
    for (var size = 0; size <= 4; size++) {
      final words = List.generate(size, entry);
      for (final target in [entry(0), entry(99)]) {
        final eligible = size - (size > 0 && target.word == 'word0' ? 1 : 0);
        final options = PracticeContentPolicy(words).meaningOptions(target);
        expect(options.length, eligible < 2 ? 0 : min(3, eligible) + 1);
        expect(options.toSet().length, options.length);
      }
    }
  });

  test('all partial shuffle paths give equally frequent valid subsets', () {
    final words = List.generate(5, entry);
    for (final excluded in [-1, 0, 2, 4]) {
      final correct = excluded < 0 ? entry(99) : words[excluded];
      final count = excluded < 0 ? 5 : 4;
      final frequencies = <String, int>{};
      for (var a = 0; a < count; a++) {
        for (var b = 0; b < count - 1; b++) {
          for (var c = 0; c < count - 2; c++) {
            final random = ScriptedRandom([a, b, c]);
            final policy = PracticeContentPolicy(words, random: random);
            final options = policy.meaningOptions(correct);
            expect(options.toSet(), hasLength(4));
            expect(
              options.where((v) => v == correct.displayMeaning),
              hasLength(1),
            );
            final others =
                options.where((v) => v != correct.displayMeaning).toList()
                  ..sort();
            expect(
              others.every((v) => words.any((w) => w.displayMeaning == v)),
              isTrue,
            );
            expect(random.bounds.take(3), [count, count - 1, count - 2]);
            expect(random.bounds, hasLength(6));
            frequencies.update(
              others.join('|'),
              (value) => value + 1,
              ifAbsent: () => 1,
            );
          }
        }
      }
      expect(frequencies, hasLength(excluded < 0 ? 10 : 4));
      expect(frequencies.values.every((value) => value == 6), isTrue);
    }
  });

  test(
    'large queues need only three selection and three option shuffle draws',
    () {
      final random = ScriptedRandom([49998, 24999, 0]);
      final policy = PracticeContentPolicy(
        List.generate(50000, entry),
        random: random,
      );
      final options = policy.meaningOptions(entry(25000));
      expect(options.toSet(), hasLength(4));
      expect(options, contains('meaning25000'));
      expect(random.bounds, [49999, 49998, 49997, 4, 3, 2]);
    },
  );
}
