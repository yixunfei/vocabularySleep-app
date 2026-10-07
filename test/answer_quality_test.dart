import 'package:flutter_test/flutter_test.dart';

import 'package:vocabulary_sleep_app/src/models/answer_quality.dart';

void main() {
  group('AnswerQuality.toSm2Quality', () {
    test('maps to stable SM-2 quality values', () {
      expect(AnswerQuality.again.toSm2Quality(), 1);
      expect(AnswerQuality.hard.toSm2Quality(), 3);
      expect(AnswerQuality.good.toSm2Quality(), 4);
      expect(AnswerQuality.easy.toSm2Quality(), 5);
    });
  });

  group('AnswerQuality.isRemembered', () {
    test('only again counts as not remembered', () {
      expect(AnswerQuality.again.isRemembered, isFalse);
      expect(AnswerQuality.hard.isRemembered, isTrue);
      expect(AnswerQuality.good.isRemembered, isTrue);
      expect(AnswerQuality.easy.isRemembered, isTrue);
    });
  });

  group('AnswerQuality legacy compatibility', () {
    test('fromRemembered aligns with legacy remembered ? 4 : 1 mapping', () {
      // 旧记录 remembered=true ↔ quality 4 ↔ Good
      expect(AnswerQuality.fromRemembered(true), AnswerQuality.good);
      // 旧记录 remembered=false ↔ quality 1 ↔ Again
      expect(AnswerQuality.fromRemembered(false), AnswerQuality.again);
    });

    test('fromRemembered is consistent with toSm2Quality', () {
      expect(
        AnswerQuality.fromRemembered(true).toSm2Quality(),
        4, // 与 app_state_practice.dart 的 remembered ? 4 : 1 对齐
      );
      expect(AnswerQuality.fromRemembered(false).toSm2Quality(), 1);
    });

    test('fromSm2Quality interprets historical event quality', () {
      expect(AnswerQuality.fromSm2Quality(0), AnswerQuality.again);
      expect(AnswerQuality.fromSm2Quality(1), AnswerQuality.again);
      expect(AnswerQuality.fromSm2Quality(2), AnswerQuality.again);
      expect(AnswerQuality.fromSm2Quality(3), AnswerQuality.hard);
      expect(AnswerQuality.fromSm2Quality(4), AnswerQuality.good);
      expect(AnswerQuality.fromSm2Quality(5), AnswerQuality.easy);
    });

    test('legacy event quality round-trips through fromSm2Quality', () {
      // 历史事件只有 quality 1 和 4；解释后再映射必须回到原值。
      expect(AnswerQuality.fromSm2Quality(1).toSm2Quality(), 1);
      expect(AnswerQuality.fromSm2Quality(4).toSm2Quality(), 4);
    });
  });

  group('AnswerQuality storage', () {
    test('storage values round-trip', () {
      for (final quality in AnswerQuality.values) {
        expect(AnswerQuality.fromStorage(quality.storageValue), quality);
      }
    });

    test('unknown storage falls back to good', () {
      expect(AnswerQuality.fromStorage('bogus'), AnswerQuality.good);
      expect(AnswerQuality.fromStorage(null), AnswerQuality.good);
      expect(AnswerQuality.fromStorage(''), AnswerQuality.good);
    });
  });
}
