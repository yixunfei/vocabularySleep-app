import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_entry_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_user_store_v2.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_content_repository_v2.dart';

const eid = '11111111-1111-4111-8111-111111111111';
LexiconEntryV2 entry({String revision = 'a', Map<String, Object?>? changes}) =>
    LexiconEntryV2.fromJson({
      'entry_id': eid,
      'revision': revision * 64,
      'lemma': 'cat',
      'language': 'en',
      'senses': [
        {
          'glosses': [
            {'language': 'zh', 'text': '猫'},
          ],
        },
      ],
      'extensions': {
        'note': 'base',
        'nullable': 'old',
        'remove': 'old',
        'nested': {'a': 1, 'b': 2},
      },
      ...?changes,
    });

void main() {
  late Directory root;
  late Database db;
  late LexiconUserStoreV2 store;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('lexicon-users-v2-');
    db = sqlite3.open('${root.path}/app.sqlite');
    db.execute('PRAGMA foreign_keys=ON');
    store = LexiconUserStoreV2(db);
  });
  tearDown(() async {
    db.dispose();
    await root.delete(recursive: true);
  });
  LexiconStudyBindingV2 bind({
    String book = 'book',
    String item = 'item',
    int? legacy,
  }) => store.ensureStudyItem(
    bookId: book,
    bookItemId: item,
    entryId: eid,
    legacyWordId: legacy,
  );

  test('stable bindings survive reopen and keep book occurrences separate', () {
    final first = bind(legacy: 42);
    expect(first.localId, 42);
    expect(bind().studyId, first.studyId);
    expect(bind(book: 'other').studyId, isNot(first.studyId));
    expect(bind(item: 'repeat').studyId, isNot(first.studyId));
    db.dispose();
    db = sqlite3.open('${root.path}/app.sqlite');
    db.execute('PRAGMA foreign_keys=ON');
    store = LexiconUserStoreV2(db);
    expect(bind().studyId, first.studyId);
    expect(bind().localId, 42);
    expect(
      () => bind(book: 'collision', legacy: 42),
      throwsA(isA<SqliteException>()),
    );
    expect(store.events().length, 3);
  });

  test(
    'null, clear, upstream independent fields and nested immutable edits',
    () {
      final b = bind();
      final value = {
        'new': [false, 0, null],
      };
      final op = LexiconOverlayOp.set(['extensions', 'custom'], value);
      value['new']!.add('changed');
      store.saveOverlay(
        studyId: b.studyId,
        base: entry(),
        operations: [
          LexiconOverlayOp.set(['extensions', 'nullable'], null),
          LexiconOverlayOp.clear(['extensions', 'remove']),
          op,
        ],
        expectedVersion: 0,
        eventId: 'edit',
      );
      final upstream = entry(
        revision: 'b',
        changes: {
          'examples': [
            {'text': 'A cat.'},
          ],
        },
      );
      final view = store.resolve(b.studyId, upstream);
      final extras = view.resolution.entry.data['extensions']! as Map;
      expect(extras.containsKey('nullable'), isTrue);
      expect(extras['nullable'], isNull);
      expect(extras.containsKey('remove'), isFalse);
      expect(extras['custom'], {
        'new': [false, 0, null],
      });
      expect(view.resolution.entry.data['examples'], upstream.data['examples']);
      expect(view.resolution.conflicts, isEmpty);
      expect(view.overlayRevision, hasLength(64));
      expect(view.cacheRevision, '${'b' * 64}:${view.overlayRevision}');
    },
  );

  test('three-way conflicts retain all values and the visible user edit', () {
    final b = bind();
    store.saveOverlay(
      studyId: b.studyId,
      base: entry(),
      operations: [
        LexiconOverlayOp.set(['extensions', 'note'], 'mine'),
      ],
      expectedVersion: 0,
      eventId: 'edit',
    );
    final upstream = entry(
      revision: 'b',
      changes: {
        'extensions': {'note': 'upstream'},
      },
    );
    final result = store.resolve(b.studyId, upstream).resolution;
    final conflict = result.conflicts.single;
    expect(conflict.path, ['extensions', 'note']);
    expect(conflict.base.value, 'base');
    expect(conflict.upstream.value, 'upstream');
    expect(conflict.user.value, 'mine');
    expect((result.entry.data['extensions'] as Map)['note'], 'mine');
  });

  test('parent type conflict preserves the complete user parent', () {
    final base = entry();
    final upstream = entry(
      revision: 'b',
      changes: {
        'extensions': {'nested': 'replacement'},
      },
    );
    final result = LexiconOverlayV2.resolve(
      base: base,
      upstream: upstream,
      operations: [
        LexiconOverlayOp.set(['extensions', 'nested', 'a'], 9),
      ],
    );
    expect(result.conflicts.single.path, ['extensions', 'nested']);
    expect(result.conflicts.single.upstream.value, 'replacement');
    expect((result.entry.data['extensions'] as Map)['nested'], {
      'a': 9,
      'b': 2,
    });
  });

  test('same upstream/user value is not a conflict; missing is not null', () {
    final result = LexiconOverlayV2.resolve(
      base: entry(),
      upstream: entry(
        revision: 'b',
        changes: {
          'extensions': {'note': 'mine'},
        },
      ),
      operations: [
        LexiconOverlayOp.set(['extensions', 'note'], 'mine'),
      ],
    );
    expect(result.conflicts, isEmpty);
    expect(
      LexiconValueSlot(false, null).sameAs(LexiconValueSlot(true, null)),
      isFalse,
    );
  });

  test('events replay after reopen and repeated delivery is idempotent', () {
    final b = bind(legacy: 23);
    store.saveOverlay(
      studyId: b.studyId,
      base: entry(),
      operations: [
        LexiconOverlayOp.set(['lemma'], 'kitten'),
      ],
      expectedVersion: 0,
      eventId: 'edit',
    );
    db.dispose();
    db = sqlite3.open('${root.path}/app.sqlite');
    db.execute('PRAGMA foreign_keys=ON');
    store = LexiconUserStoreV2(db);
    expect(store.resolve(b.studyId, entry()).resolution.entry.lemma, 'kitten');
    final events = store.events();
    final copy = sqlite3.open('${root.path}/copy.sqlite');
    copy.execute('PRAGMA foreign_keys=ON');
    try {
      final target = LexiconUserStoreV2(copy);
      for (final event in [...events, ...events]) {
        target.replay(event);
      }
      expect(target.events().length, 2);
      expect(
        target.resolve(b.studyId, entry()).resolution.entry.lemma,
        'kitten',
      );
      expect(
        target
            .ensureStudyItem(bookId: 'book', bookItemId: 'item', entryId: eid)
            .localId,
        23,
      );
      expect(
        () => target.replay(const LexiconMutationV2(0, 'edit', '{}')),
        throwsStateError,
      );
      expect(copy.select('PRAGMA integrity_check').single.values.single, 'ok');
      expect(copy.select('PRAGMA foreign_key_check'), isEmpty);
    } finally {
      copy.dispose();
    }
  });

  test(
    'stale writer is rejected but original event retry remains idempotent',
    () {
      final b = bind();
      void save(String text, String event, int version) => store.saveOverlay(
        studyId: b.studyId,
        base: entry(),
        operations: [
          LexiconOverlayOp.set(['lemma'], text),
        ],
        expectedVersion: version,
        eventId: event,
      );
      save('first', 'one', 0);
      save('second', 'two', 1);
      save('first', 'one', 0);
      expect(() => save('stale', 'three', 1), throwsStateError);
      expect(store.overlayVersion(b.studyId), 2);
      expect(
        store.resolve(b.studyId, entry()).resolution.entry.lemma,
        'second',
      );
      expect(store.events().length, 3);
    },
  );

  test('event append failure rolls back both binding and overlay writes', () {
    final b = bind();
    db.execute(
      "CREATE TRIGGER fail_event BEFORE INSERT ON v2_mutations BEGIN SELECT RAISE(ABORT,'injected'); END;",
    );
    expect(
      () => store.saveOverlay(
        studyId: b.studyId,
        base: entry(),
        operations: [
          LexiconOverlayOp.set(['lemma'], 'lost'),
        ],
        expectedVersion: 0,
        eventId: 'fail',
      ),
      throwsA(isA<SqliteException>()),
    );
    expect(store.overlayVersion(b.studyId), 0);
    expect(store.events().length, 1);
    expect(() => bind(item: 'failed'), throwsA(isA<SqliteException>()));
    expect(db.select('SELECT count(*) n FROM v2_study_items').single['n'], 1);
  });

  final realPackage = Directory(
    'build/wordbook_pipeline_631/new_concept_occurrences_package',
  );
  test(
    'real package binds every occurrence without sharing user edits',
    () async {
      final content = await LexiconContentRepositoryV2.openPackage(
        realPackage.path,
      );
      try {
        final byEntry = <String, LexiconStudyBindingV2>{};
        LexiconStudyBindingV2? first;
        LexiconStudyBindingV2? repeated;
        var cursor = 0;
        db.execute('BEGIN');
        while (true) {
          final page = content.page(afterOrdinal: cursor);
          if (page.isEmpty) break;
          for (final item in page) {
            final binding = store.ensureStudyItem(
              bookId: content.bookId,
              bookItemId: item.itemId,
              entryId: item.entryId,
            );
            if (first == null && byEntry.containsKey(item.entryId)) {
              first = byEntry[item.entryId];
              repeated = binding;
            }
            byEntry[item.entryId] = binding;
          }
          cursor = page.last.ordinal;
        }
        db.execute('COMMIT');
        expect(store.events(limit: 1000), hasLength(908));
        expect(first, isNotNull);
        expect(repeated, isNotNull);
        expect(first!.studyId, isNot(repeated!.studyId));
        final base = content.detail(first.entryId)!;
        store.saveOverlay(
          studyId: first.studyId,
          base: base,
          operations: [
            LexiconOverlayOp.set(['lemma'], 'user-edited'),
          ],
          expectedVersion: 0,
          eventId: 'real-edit',
        );
        expect(
          store.resolve(first.studyId, base).resolution.entry.lemma,
          'user-edited',
        );
        expect(
          store.resolve(repeated.studyId, base).resolution.entry.lemma,
          base.lemma,
        );
        expect(content.detail(first.entryId)!.lemma, base.lemma);
        expect(store.events(limit: 1000), hasLength(909));
      } finally {
        content.dispose();
      }
    },
    skip: !realPackage.existsSync()
        ? 'Requires PLAN_631 isolated package'
        : false,
  );

  test('event export bounds bytes and resumes without losing large edits', () {
    final b = bind();
    final base = entry(
      changes: {
        'extensions': {'large': 'x' * (2200 * 1024)},
      },
    );
    for (var version = 0; version < 2; version++) {
      store.saveOverlay(
        studyId: b.studyId,
        base: base,
        operations: [
          LexiconOverlayOp.set(['lemma'], 'edit-$version'),
        ],
        expectedVersion: version,
        eventId: 'large-$version',
      );
    }
    final first = store.events(limit: 1000);
    expect(first, hasLength(2));
    final second = store.events(
      afterSequence: first.last.sequence,
      limit: 1000,
    );
    expect(second, hasLength(1));
    expect(second.single.eventId, 'large-1');
    expect(store.events(afterSequence: second.last.sequence), isEmpty);
  });

  test('two connections enforce optimistic versions', () {
    final b = bind();
    final second = sqlite3.open('${root.path}/app.sqlite');
    second.execute('PRAGMA foreign_keys=ON');
    try {
      final other = LexiconUserStoreV2(second);
      expect(other.overlayVersion(b.studyId), 0);
      store.saveOverlay(
        studyId: b.studyId,
        base: entry(),
        operations: [
          LexiconOverlayOp.set(['lemma'], 'first'),
        ],
        expectedVersion: 0,
        eventId: 'first',
      );
      expect(
        () => other.saveOverlay(
          studyId: b.studyId,
          base: entry(),
          operations: [
            LexiconOverlayOp.set(['lemma'], 'second'),
          ],
          expectedVersion: 0,
          eventId: 'second',
        ),
        throwsStateError,
      );
      expect(other.resolve(b.studyId, entry()).resolution.entry.lemma, 'first');
    } finally {
      second.dispose();
    }
  });

  test('outer rollback includes events and preserves unrelated tables', () {
    db.execute('CREATE TABLE unrelated(value TEXT)');
    db.execute("INSERT INTO unrelated VALUES ('keep')");
    db.execute('BEGIN');
    bind();
    expect(store.events(), hasLength(1));
    db.execute('ROLLBACK');
    expect(store.events(), isEmpty);
    expect(db.select('SELECT * FROM v2_study_items'), isEmpty);
    expect(db.select('SELECT value FROM unrelated').single['value'], 'keep');
  });

  test('unknown event fields and disabled foreign keys are rejected', () {
    expect(
      () => store.replay(
        LexiconMutationV2(
          0,
          'extra',
          jsonEncode({'type': 'study.bind', 'binding': {}, 'future': true}),
        ),
      ),
      throwsFormatException,
    );
    final other = sqlite3.openInMemory();
    try {
      expect(() => LexiconUserStoreV2(other), throwsStateError);
      expect(
        other.select("SELECT name FROM sqlite_master WHERE name LIKE 'v2_%'"),
        isEmpty,
      );
    } finally {
      other.dispose();
    }
  });

  test(
    'identity and required-content edits cannot create invalid user state',
    () {
      final b = bind();
      expect(
        () => LexiconOverlayOp.set(['entry_id'], 'other'),
        throwsFormatException,
      );
      expect(() => LexiconOverlayOp.clear(['revision']), throwsFormatException);
      expect(
        () => store.saveOverlay(
          studyId: b.studyId,
          base: entry(),
          operations: [
            LexiconOverlayOp.clear(['senses']),
          ],
          expectedVersion: 0,
          eventId: 'invalid',
        ),
        throwsFormatException,
      );
      expect(store.events().length, 1);
      expect(
        () => store.replay(
          LexiconMutationV2(0, 'future', jsonEncode({'type': 'future'})),
        ),
        throwsFormatException,
      );
    },
  );
}
