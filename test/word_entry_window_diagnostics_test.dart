import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry_window.dart';

const enabled =
    !kReleaseMode && bool.fromEnvironment('LEARNING_PERFORMANCE_TRACE');

List<WordEntry> read({required int limit, required int offset}) =>
    List.generate(
      limit,
      (i) => WordEntry(
        id: offset + i + 1,
        wordbookId: 1,
        word: '$i',
        fields: const [],
      ),
    );

void main() {
  test(
    'diagnostic switch preserves reads and disables snapshots by default',
    () {
      var calls = 0;
      final window = WordEntryWindow(
        length: 50000,
        loadPage: ({required limit, required offset}) {
          calls++;
          return read(limit: limit, offset: offset);
        },
      );
      for (final index in [0, 1, 60, 61, 49999]) {
        expect(window[index].id, index + 1);
      }
      expect(calls, 3);
      expect(window.diagnostics == null, !enabled);
      if (enabled) {
        expect(window.diagnostics!.hits, 2);
        expect(window.diagnostics!.misses, 3);
        expect(window.diagnostics!.retainedWords, 140);
      }
    },
  );

  test('seeded pages and immutable snapshots do not count as reads', () {
    final window = WordEntryWindow(
      length: 50000,
      loadPage: read,
      initialEntries: read(limit: 240, offset: 0),
    );
    final before = window.diagnostics!;
    expect(before.seededPages, 4);
    expect(before.accesses, 0);
    expect(before.loads, 0);
    window[0];
    window[240];
    expect(window.diagnostics!.hits, 1);
    expect(window.diagnostics!.misses, 1);
    expect(window.diagnostics!.evictions, 1);
    expect(before.hits, 0);
    final json = before.toJson()..['hits'] = 100;
    expect(json['hits'], 100);
    expect(window.diagnostics!.hits, 1);
    // Page zero was touched and retained; page 60 was the oldest victim.
    window[0];
    expect(window.diagnostics!.loads, 1);
    window[60];
    expect(window.diagnostics!.loads, 2);
  }, skip: !enabled);

  test(
    'valid accesses partition into hits and successful or failed misses',
    () {
      var attempt = 0;
      final error = StateError('loader failed');
      final window = WordEntryWindow(
        length: 120,
        loadPage: ({required limit, required offset}) {
          attempt++;
          if (attempt == 1) throw error;
          if (attempt == 2) return [];
          return read(limit: limit, offset: offset);
        },
      );
      expect(() => window[-1], throwsRangeError);
      expect(() => window[120], throwsRangeError);
      expect(window.diagnostics!.accesses, 0);
      expect(() => window[0], throwsA(same(error)));
      expect(() => window[0], throwsStateError);
      expect(window.diagnostics!.retainedPages, 0);
      expect(window[0].id, 1);
      expect(window[1].id, 2);
      final stats = window.diagnostics!;
      expect(stats.toJson(), {
        'accesses': 4,
        'hits': 1,
        'misses': 3,
        'loads': 1,
        'failures': 2,
        'evictions': 0,
        'seededPages': 0,
        'retainedPages': 1,
        'retainedWords': 60,
      });
    },
    skip: !enabled,
  );

  test('new window generation never inherits counters or cache', () {
    final old = WordEntryWindow(length: 50000, loadPage: read);
    old[0];
    old[1];
    final next = WordEntryWindow(length: 50000, loadPage: read);
    expect(next.diagnostics!.accesses, 0);
    expect(next.diagnostics!.retainedWords, 0);
    next[0];
    expect(next.diagnostics!.misses, 1);
    expect(next.diagnostics!.hits, 0);
    expect(old.diagnostics!.hits, 1);
  }, skip: !enabled);

  test(
    'full 50k forward and reverse traversal preserves bounded counts',
    () {
      final window = WordEntryWindow(length: 50000, loadPage: read);
      for (var i = 0; i < 50000; i++) {
        expect(window[i].id, i + 1);
      }
      final forward = window.diagnostics!;
      expect(forward.loads, 834);
      expect(forward.evictions, 830);
      expect(forward.retainedWords, 200);
      for (var i = 49999; i >= 0; i--) {
        expect(window[i].id, i + 1);
      }
      final stats = window.diagnostics!;
      expect(stats.accesses, 100000);
      expect(stats.loads, 1664);
      expect(stats.hits, 98336);
      expect(stats.failures, 0);
      expect(stats.evictions, 1660);
      expect(stats.retainedPages, 4);
      expect(stats.retainedWords, 240);
    },
    skip: !enabled,
  );
}
