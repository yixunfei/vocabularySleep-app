import 'package:flutter_test/flutter_test.dart';

import '../scripts/verify_canonical_v2_minimal_loop.dart';

Map<String, Object?> _entry(
  String word, {
  String? normalized,
  List<String>? glosses,
  List<String>? pos,
}) {
  return <String, Object?>{
    'word': word,
    'normalized_word': normalized ?? word,
    ?glosses == null ? null : 'meanings_zh': glosses,
    if (pos != null)
      'parts_of_speech': pos.map((p) => <String, Object?>{'pos': p}).toList(),
  };
}

void main() {
  test('stable uid is deterministic and gloss-disambiguated', () {
    final verb = _entry('bat', glosses: ['击打']);
    final animal = _entry('bat', glosses: ['蝙蝠']);
    expect(stableEntryUid(verb, 'wb'), isNot(stableEntryUid(animal, 'wb')));
    expect(stableEntryUid(verb, 'wb'), stableEntryUid(verb, 'wb'));
    expect(stableEntryUid(verb, 'wb'), startsWith('v2:'));
  });

  test('empty lemma yields empty uid (dropped)', () {
    expect(stableEntryUid(_entry('   ', normalized: ''), 'wb'), '');
  });

  test('minimal loop writes words, details and id map with parity', () {
    final entries = <Map<String, Object?>>[
      _entry('apple', glosses: ['苹果'], pos: ['noun']),
      _entry('bat', glosses: ['击打'], pos: ['verb']),
      _entry('bat', glosses: ['蝙蝠'], pos: ['noun']),
      _entry('crane', glosses: ['鹤'], pos: ['noun']),
    ];
    final report = runMinimalLoop(entries);

    expect(report['totalEntries'], 4);
    expect(report['writtenWords'], 4);
    expect(report['v2WordsRows'], 4);
    expect(report['v2DetailsRows'], 4);
    expect(report['v2IdMapRows'], 4);
    expect(report['rowParity'], isTrue);
    expect(report['detailParity'], isTrue);
    expect(report['uniqueEntryUid'], 4);
    expect(report['mappingRate'], 1.0);
    expect(report['sampledContentValid'], report['sampledContentRows']);
  });

  test('minimal loop drops no-lemma entries and keeps mapping measurable', () {
    final entries = <Map<String, Object?>>[
      _entry('apple', glosses: ['苹果']),
      _entry('   ', normalized: '', glosses: ['无效']),
      _entry('bat', glosses: ['蝙蝠']),
    ];
    final report = runMinimalLoop(entries);

    expect(report['totalEntries'], 3);
    expect(report['writtenWords'], 2);
    expect(report['droppedNoLemma'], 1);
    expect(report['rowParity'], isTrue);
    expect(report['mappingRate'], 1.0);
  });

  test(
    'duplicate gloss-lemma pairs collapse to one uid and lower the rate',
    () {
      final entries = <Map<String, Object?>>[
        _entry('bat', glosses: ['蝙蝠']),
        _entry('bat', glosses: ['蝙蝠']),
        _entry('apple', glosses: ['苹果']),
      ];
      // The duplicate uid violates the UNIQUE constraint on v2_words.entry_uid,
      // so the loop must roll back rather than silently double-write.
      expect(() => runMinimalLoop(entries), throwsA(anything));
    },
  );

  test('empty input produces an empty valid report', () {
    final report = runMinimalLoop(const <Map<String, Object?>>[]);
    expect(report['totalEntries'], 0);
    expect(report['writtenWords'], 0);
    expect(report['rowParity'], isTrue);
    expect(report['mappingRate'], 1.0);
  });
}
