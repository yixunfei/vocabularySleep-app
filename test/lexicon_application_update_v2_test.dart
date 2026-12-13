import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_book_update_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/word_memory_progress.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_query_worker.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_wordbook_export_v2.dart';

import 'support/lexicon_package_fixture.dart';
import 'support/lexicon_update_fixture.dart';
import 'test_support/pinned_practice_ui_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PinnedPracticeUiHarness h;
  setUp(() async {
    h = PinnedPracticeUiHarness();
    await h.setUp();
  });
  tearDown(() => h.tearDown());
  int book() => h.words.first.wordbookId;
  Future<LexiconPackageFixture> version(
    String name,
    List<int> members, {
    bool rebindEntry = false,
  }) => createLexiconUpdateFixture(
    p.join(h.temp.path, name),
    h.fixture,
    members,
    lemma: name,
    rebindEntry: rebindEntry,
  );
  Future<LexiconBookUpdateV2> update(
    LexiconPackageFixture f, {
    int generation = 1,
    String? request,
  }) => h.catalog.updateBook(
    f.root.path,
    wordbookId: book(),
    expectedGeneration: generation,
    requestId: request ?? const Uuid().v4(),
  );
  List<int?> currentIds() =>
      h.database.getWordsLite(book()).map((w) => w.id).toList();

  test(
    'update preserves identities, progress, overlays and pinned history while replacing membership',
    () async {
      final pinned = await h.pin();
      final favorite = h.database.getSpecialWordbook('favorites')!.id;
      h.database.upsertWord(favorite, h.words[1].toPayload());
      h.database.upsertWordMemoryProgress(
        WordMemoryProgress(wordId: h.words[1].id!, timesPlayed: 7),
      );
      h.sql.execute('UPDATE wordbooks SET name=? WHERE id=?', [
        'Personal name',
        book(),
      ]);
      final oldOverlay = h.sql
          .select('SELECT * FROM v2_overlays')
          .map((r) => Map.of(r))
          .toList();
      final v2 = await version('source two', [3, 4, 1]);
      final result = await update(v2);
      expect(
        [
          result.added,
          result.reused,
          result.retired,
          result.reactivated,
          result.conflicts,
        ],
        [1, 2, 1, 0, 2],
      );
      final ids = currentIds();
      expect(ids, [
        h.words[2].id,
        isNot(isIn(h.words.map((w) => w.id))),
        h.words[0].id,
      ]);
      expect(h.database.getWordsLite(book()).map((w) => w.word), [
        'gamma',
        'source two',
        'alpha',
      ]);
      expect(
        h.database.getWordbooks().firstWhere((b) => b.id == book()).name,
        'Personal name',
      );
      expect(
        h.database.getWordbooks().firstWhere((b) => b.id == book()).wordCount,
        3,
      );
      expect(h.database.getWordMemoryProgress(h.words[1].id!)!.timesPlayed, 7);
      expect(
        h.sql
            .select('SELECT * FROM v2_overlays')
            .map((r) => Map.of(r))
            .toList(),
        oldOverlay,
      );
      expect(h.sql.select('PRAGMA foreign_key_check'), isEmpty);
      expect(
        h.database.learningTodayAnswerCounts(book(), DateTime.now()),
        isEmpty,
      );
      final fixed = await h.repository.readPracticeContent(
        pinned.contentSnapshot.id,
        offset: 0,
        limit: 3,
      );
      expect(fixed.map((w) => w.word), ['alpha', 'beta', 'gamma']);
      expect(h.database.getWordsLite(favorite).single.id, h.words[1].id);
      expect(
        (await h.catalog.hydrate(h.words[1], fieldLabel: (s) => s))!.word,
        'beta',
      );
      final favoriteSnapshot = await h.repository.capturePracticeContent(
        wordbookId: favorite,
        orderedIds: [h.words[1].id!],
      );
      expect(
        (await h.repository.readPracticeContent(
          favoriteSnapshot.id,
          offset: 0,
          limit: 1,
        )).single.word,
        'beta',
      );
      await expectLater(
        h.repository.capturePracticeContent(
          wordbookId: book(),
          orderedIds: [h.words[1].id!],
        ),
        throwsStateError,
      );
      final index = await loadWordbookLiteIndexInBackground(
        databasePath: h.database.dbPath,
        wordbookId: book(),
        limit: -1,
      );
      expect(index.orderedIds, ids);
      expect(
        h.database.searchWordsLite(book(), query: 'gift', mode: 'word'),
        isEmpty,
      );
      final searched = await searchWordbookLiteInBackground(
        databasePath: h.database.dbPath,
        wordbookId: book(),
        query: 'gift',
        mode: 'word',
        limit: 20,
      );
      expect(searched.totalCount, 0);
      final exported = await h.catalog.exportWordbookContent(
        book(),
        h.temp.path,
      );
      final lines = await File(
        p.join(exported.directory, 'items.jsonl'),
      ).readAsLines();
      expect(
        lines.map((s) => (jsonDecode(s) as Map)['study']['local_id']),
        ids,
      );
      final reopened = await AppDatabaseService.openIsolated(h.database.dbPath);
      final catalog = await LexiconApplicationCatalogV2.open(
        reopened,
        h.catalog.installer.root,
      );
      try {
        expect(reopened.getWordsLite(book()).map((w) => w.id), ids);
        expect(
          (await catalog.hydrate(
            reopened.getWordsLite(favorite).single,
            fieldLabel: (s) => s,
          ))!.word,
          'beta',
        );
      } finally {
        await catalog.close();
        reopened.dispose();
      }
    },
  );

  test(
    'reappearing item reuses retired identity and latest personal edit',
    () async {
      await update(await version('two', [3, 4, 1]));
      final retired = await h.catalog.loadEditDraft(h.words[1]);
      await h.catalog.saveOverlay(
        summary: retired.summary,
        expectedContentRevision: retired.upstream.revision,
        expectedOverlayVersion: retired.overlayVersion,
        operations: [
          LexiconOverlayOp.set(['lemma'], 'retired edit'),
        ],
        eventId: 'retired-edit',
      );
      final result = await update(
        await version('three', [2, 1, 4]),
        generation: 2,
      );
      expect(
        [result.added, result.reused, result.retired, result.reactivated],
        [0, 3, 1, 1],
      );
      expect(currentIds().first, h.words[1].id);
      expect(
        h.database.getWordsLite(book()).first.entryUid,
        h.words[1].entryUid,
      );
      expect(h.database.getWordsLite(book()).first.word, 'retired edit');
      expect(
        h.sql.select('SELECT count(*) AS n FROM v2_study_items').single['n'],
        4,
      );
    },
  );

  test(
    'real upstream change exposes conflicts, rejects stale drafts and publishes chosen source',
    () async {
      final stale = await h.catalog.loadEditDraft(h.words.first);
      await update(await version('source two', [1, 2, 3]));
      await expectLater(
        h.repository.saveEditDraft(stale, stale.operations, eventId: 'stale'),
        throwsStateError,
      );
      final draft = await h.catalog.loadEditDraft(h.words.first);
      expect(draft.upstream.lemma, 'source two');
      expect(draft.current.lemma, 'alpha');
      expect(draft.conflicts, hasLength(2));
      final chosen = draft.resolveConflicts(
        List.filled(draft.conflicts.length, true),
      );
      expect(chosen.lemma, 'source two');
      await h.repository.saveEditDraft(draft, [], eventId: 'resolve-source');
      expect(h.database.getWordsLite(book()).first.word, 'source two');
      expect((await h.catalog.loadEditDraft(h.words.first)).conflicts, isEmpty);
    },
  );

  test(
    'fault at final receipt rolls back activation, summaries, bindings and guards',
    () async {
      final before = h.sql
          .select('SELECT * FROM words')
          .map((r) => Map.of(r))
          .toList();
      final events = h.sql.select('SELECT * FROM v2_mutations').length;
      h.sql.execute(
        "CREATE TRIGGER fail_update BEFORE INSERT ON v2_app_updates BEGIN SELECT RAISE(ABORT,'injected'); END",
      );
      final source = await version('two', [1, 4]);
      final request = const Uuid().v4();
      await expectLater(
        update(source, request: request),
        throwsA(isA<Exception>()),
      );
      expect(
        h.catalog.installer.active(LexiconPackageFixture.bookId)!.generation,
        1,
      );
      expect(
        h.sql.select('SELECT * FROM words').map((r) => Map.of(r)).toList(),
        before,
      );
      expect(h.sql.select('SELECT * FROM v2_mutations').length, events);
      expect(h.sql.select('SELECT * FROM v2_app_retired_words'), isEmpty);
      expect(h.sql.select('SELECT * FROM v2_app_import_rows'), isEmpty);
      expect(
        h.sql.select(
          "SELECT * FROM v2_app_import_jobs WHERE status != 'complete'",
        ),
        isEmpty,
      );
      expect(
        () => h.sql.execute("UPDATE words SET word='bad'"),
        throwsA(isA<Exception>()),
      );
      h.sql.execute('DROP TRIGGER fail_update');
      expect((await update(source, request: request)).generation, 2);
    },
  );

  test(
    'item identity cannot be reassigned and stale generation cannot overwrite',
    () async {
      await expectLater(
        update(await version('rebound', [1, 2], rebindEntry: true)),
        throwsStateError,
      );
      expect(
        h.catalog.installer.active(LexiconPackageFixture.bookId)!.generation,
        1,
      );
      final v2 = await version('two', [1, 2]);
      await update(v2);
      await expectLater(
        update(await version('three', [2, 3])),
        throwsStateError,
      );
      expect(
        h.catalog.installer.active(LexiconPackageFixture.bookId)!.generation,
        2,
      );
    },
  );

  test(
    'same request races replay once and old receipt never reactivates an old package',
    () async {
      final v2 = await version('two', [1, 2]);
      final request = const Uuid().v4();
      final results = await Future.wait([
        update(v2, request: request),
        update(v2, request: request),
      ]);
      expect(results.where((r) => !r.alreadyApplied), hasLength(1));
      final v3 = await version('three', [3, 4]);
      final latest = await update(v3, generation: 2);
      final replay = await update(v2, request: request);
      expect(replay.alreadyApplied, true);
      expect(replay.generation, 2);
      expect(
        h.catalog.installer.active(LexiconPackageFixture.bookId)!.packageId,
        latest.packageId,
      );
      await expectLater(
        update(v3, generation: 2, request: request),
        throwsStateError,
      );
      expect(h.sql.select('SELECT * FROM v2_app_updates'), hasLength(2));
    },
  );

  test(
    'schema 1 export stays read-only and reopening upgrades isolated catalog',
    () async {
      h.sql.execute(
        'DROP TABLE v2_app_updates; DROP TABLE v2_app_retired_words; '
        'UPDATE v2_app_catalog_meta SET version=1; DROP VIEW v2_wordbook_scope; '
        'CREATE VIEW v2_wordbook_scope AS SELECT wordbook_id,id AS word_id FROM words '
        'UNION ALL SELECT collection_wordbook_id,word_id FROM v2_collection_members',
      );
      final result = await exportLexiconWordbookV2(
        databasePath: h.database.dbPath,
        contentRoot: h.catalog.installer.root,
        wordbookId: book(),
        outputRoot: h.temp.path,
      );
      expect(result.itemCount, 3);
      expect(
        h.sql
            .select('SELECT version FROM v2_app_catalog_meta')
            .single['version'],
        1,
      );
      final reopened = await LexiconApplicationCatalogV2.open(
        h.database,
        h.catalog.installer.root,
      );
      await reopened.close();
      expect(
        h.sql
            .select('SELECT version FROM v2_app_catalog_meta')
            .single['version'],
        2,
      );
      await update(await version('two', [1]));
      expect(currentIds(), [h.words.first.id]);
    },
  );

  test(
    'competing requests have one winner and WAL readers retain a complete old snapshot',
    () async {
      final v2 = await version('two', [1, 4]);
      final v3 = await version('three', [2, 5]);
      h.sql.execute('BEGIN');
      final before = h.sql
          .select('SELECT * FROM words')
          .map((r) => Map.of(r))
          .toList();
      Future<Object> outcome(LexiconPackageFixture source) async {
        try {
          return await update(source);
        } catch (e) {
          return e;
        }
      }

      final results = await Future.wait([outcome(v2), outcome(v3)]);
      expect(results.whereType<LexiconBookUpdateV2>(), hasLength(1));
      expect(results.whereType<StateError>(), hasLength(1));
      expect(
        h.sql.select('SELECT * FROM words').map((r) => Map.of(r)).toList(),
        before,
      );
      expect(
        h.sql
            .select('SELECT generation FROM v2_app_books')
            .single['generation'],
        1,
      );
      h.sql.execute('COMMIT');
      expect(
        h.sql
            .select('SELECT generation FROM v2_app_books')
            .single['generation'],
        2,
      );
      expect(h.sql.select('SELECT * FROM v2_app_updates'), hasLength(1));
      expect(currentIds(), hasLength(2));
    },
  );

  test(
    'bounded staging crosses pages and returning to an old package keeps user state',
    () async {
      final v2 = await version('many', List.generate(205, (i) => 205 - i));
      final result = await update(v2);
      expect([result.added, result.reused, result.retired], [202, 3, 0]);
      final index = await loadWordbookLiteIndexInBackground(
        databasePath: h.database.dbPath,
        wordbookId: book(),
        limit: -1,
      );
      expect(index.orderedIds, hasLength(205));
      expect(index.orderedIds!.last, h.words.first.id);
      expect(h.sql.select('SELECT * FROM v2_app_import_rows'), isEmpty);
      final reverted = await update(h.fixture, generation: 2);
      expect([reverted.added, reverted.reused, reverted.retired], [0, 3, 202]);
      expect(h.sql.select('SELECT * FROM v2_study_items'), hasLength(205));
      expect(h.database.getWordsLite(book()).map((w) => w.word), [
        'alpha',
        'beta',
        'gamma',
      ]);
      expect(h.sql.select('SELECT * FROM v2_overlays'), hasLength(3));
    },
  );

  test('catalog close waits for an accepted background update', () async {
    final source = await version('two', [3, 4, 1]);
    final pending = update(source);
    await h.catalog.close();
    expect((await pending).generation, 2);
    expect(h.sql.select('SELECT * FROM v2_app_updates'), hasLength(1));
    await expectLater(update(source, generation: 2), throwsStateError);
  });
}
