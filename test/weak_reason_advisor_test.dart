import 'package:flutter_test/flutter_test.dart';

import 'package:vocabulary_sleep_app/src/services/learning/weak_reason_advisor.dart';

void main() {
  const advisor = LocalWeakReasonAdvisor();

  group('adviseForWord', () {
    test('suggests focus when one reason dominates history', () {
      final advice = advisor.adviseForWord(
        weakReasonCounts: const {'meaning': 4, 'spelling': 1},
      );

      expect(advice, hasLength(1));
      expect(advice.single.kind, WeakReasonAdviceKind.focusReason);
      expect(advice.single.reasonId, 'meaning');
      expect(advice.single.evidence, contains('4/5'));
    });

    test('no advice when history is empty', () {
      expect(advisor.adviseForWord(weakReasonCounts: const {}), isEmpty);
    });

    test('no focus advice when dominant reason is below count threshold', () {
      final advice = advisor.adviseForWord(
        weakReasonCounts: const {'meaning': 1},
      );
      expect(advice, isEmpty);
    });

    test('no focus advice when reasons are spread', () {
      final advice = advisor.adviseForWord(
        weakReasonCounts: const {'meaning': 2, 'spelling': 2},
      );
      expect(advice, isEmpty);
    });

    test('consecutive failures suggest reducing new words', () {
      final advice = advisor.adviseForWord(
        weakReasonCounts: const {},
        consecutiveFailures: 3,
      );

      expect(advice, hasLength(1));
      expect(advice.single.kind, WeakReasonAdviceKind.reduceNewWords);
      expect(advice.single.evidence, contains('3'));
    });

    test('focus reason outranks reduce-new-words', () {
      final advice = advisor.adviseForWord(
        weakReasonCounts: const {'spelling': 6, 'meaning': 1},
        consecutiveFailures: 2,
      );

      expect(advice, hasLength(2));
      expect(advice.first.kind, WeakReasonAdviceKind.focusReason);
      expect(advice.last.kind, WeakReasonAdviceKind.reduceNewWords);
    });
  });

  group('adviseForOverall', () {
    test('empty overall distribution yields no advice', () {
      expect(
        advisor.adviseForOverall(overallWeakReasonCounts: const {}),
        isEmpty,
      );
    });

    test('dominant overall reason suggests focus', () {
      final advice = advisor.adviseForOverall(
        overallWeakReasonCounts: const {'recall': 9, 'meaning': 2},
      );

      expect(advice, hasLength(1));
      expect(advice.single.kind, WeakReasonAdviceKind.focusReason);
      expect(advice.single.reasonId, 'recall');
    });

    test(
      'spread reasons across three or more kinds suggest mixed practice',
      () {
        final advice = advisor.adviseForOverall(
          overallWeakReasonCounts: const {
            'recall': 2,
            'meaning': 2,
            'spelling': 2,
          },
        );

        expect(advice, hasLength(1));
        expect(advice.single.kind, WeakReasonAdviceKind.spreadPractice);
      },
    );

    test('two spread reasons without dominant yield no advice', () {
      final advice = advisor.adviseForOverall(
        overallWeakReasonCounts: const {'recall': 2, 'meaning': 2},
      );
      expect(advice, isEmpty);
    });
  });
}
