import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'test_support/pinned_practice_ui_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PinnedPracticeUiHarness h;
  setUp(() async {
    h = PinnedPracticeUiHarness();
    await h.setUp();
  });
  tearDown(() => h.tearDown());
  Future<int> save(String lemma, int version, String event) =>
      h.catalog.saveOverlay(
        summary: h.words.first,
        expectedContentRevision: h.fixture.entries.single['revision'] as String,
        expectedOverlayVersion: version,
        operations: [
          LexiconOverlayOp.set(['lemma'], lemma),
          LexiconOverlayOp.set(
            ['senses'],
            [
              {
                'glosses': [
                  {'language': 'zh', 'text': 'new meaning'},
                ],
              },
            ],
          ),
        ],
        eventId: event,
      );
  WordEntry summary() =>
      h.database.getWordsLite(h.words.first.wordbookId).first;

  test(
    'overlay, summary and scalar search publish together while pinned content stays fixed',
    () async {
      final saved = await h.pin();
      final idsBefore = h.database
          .getWordsLite(h.words.first.wordbookId)
          .map((w) => w.entryUid)
          .toList();
      expect(await save('Edited Word', 1, 'publish'), 2);
      expect(summary().word, 'Edited Word');
      expect(summary().primaryGloss, 'new meaning');
      expect(
        h.database
            .searchWordsLite(
              h.words.first.wordbookId,
              query: 'edited',
              mode: 'word',
            )
            .map((w) => w.id),
        [h.words.first.id],
      );
      expect(
        h.repository.getWordHeadwordsByIds(h.words.first.wordbookId, [
          h.words.first.id!,
        ]),
        ['Edited Word'],
      );
      final row = h.sql.select(
        'SELECT search_word,search_meaning,search_details,entry_json FROM words WHERE id=?',
        [h.words.first.id],
      ).single;
      expect(row['search_word'], 'edited word');
      expect(row['search_meaning'], contains('new meaning'));
      expect(row['search_details'], contains('new meaning'));
      expect(row['entry_json'], anyOf('', isNull));
      final current = await h.catalog.hydrate(
        summary(),
        fieldLabel: (key) => key,
      );
      expect(current!.word, 'Edited Word');
      final fixed = await h.repository.readPracticeContent(
        saved.contentSnapshot.id,
        offset: 0,
        limit: 1,
      );
      expect(fixed.single.word, 'alpha');
      expect(
        h.database
            .getWordsLite(h.words.first.wordbookId)
            .map((w) => w.entryUid),
        idsBefore,
      );
      expect(
        h.sql.select('SELECT * FROM word_fields WHERE word_id=?', [
          h.words.first.id,
        ]),
        isEmpty,
      );
      final reopened = await AppDatabaseService.openIsolated(h.database.dbPath);
      final catalog = await LexiconApplicationCatalogV2.open(
        reopened,
        h.catalog.installer.root,
      );
      try {
        final persisted = reopened.getWordsLite(h.words.first.wordbookId).first;
        expect(persisted.word, 'Edited Word');
        expect(
          (await catalog.hydrate(
            persisted,
            fieldLabel: (key) => key,
          ))!.primaryGloss,
          'new meaning',
        );
      } finally {
        await catalog.close();
        reopened.dispose();
      }
    },
  );

  test('old event replay preserves later overlay and projection', () async {
    expect(await save('first edit', 1, 'first'), 2);
    expect(await save('later edit', 2, 'later'), 3);
    expect(await save('first edit', 1, 'first'), 3);
    expect(summary().word, 'later edit');
    expect(
      h.sql.select(
        "SELECT * FROM v2_mutations WHERE event_id IN ('first','later')",
      ),
      hasLength(2),
    );
    await expectLater(save('collision', 1, 'first'), throwsStateError);
    await expectLater(save('stale', 1, 'stale'), throwsStateError);
    expect(summary().word, 'later edit');
  });

  test('projection fault rolls back overlay, event and guard DDL', () async {
    final before = h.sql.select('SELECT * FROM v2_overlays WHERE study_id=?', [
      h.words.first.entryUid,
    ]).single;
    h.sql.execute(
      "CREATE TRIGGER fail_projection BEFORE UPDATE ON words BEGIN SELECT RAISE(ABORT,'projection fault'); END",
    );
    await expectLater(save('failed', 1, 'failed'), throwsA(isA<Exception>()));
    expect(
      h.sql.select('SELECT * FROM v2_overlays WHERE study_id=?', [
        h.words.first.entryUid,
      ]).single,
      before,
    );
    expect(
      h.sql.select("SELECT * FROM v2_mutations WHERE event_id='failed'"),
      isEmpty,
    );
    expect(summary().word, 'gift');
    h.sql.execute('DROP TRIGGER fail_projection');
    expect(
      () => h.sql.execute("UPDATE words SET word='unguarded' WHERE id=?", [
        h.words.first.id,
      ]),
      throwsA(isA<Exception>()),
    );
    expect(await save('retry', 1, 'failed'), 2);
    expect(summary().word, 'retry');
  });

  test('mismatched identity and content revision are rejected', () async {
    for (final wrongIdentity in [true, false]) {
      await expectLater(
        h.catalog.saveOverlay(
          summary: wrongIdentity
              ? WordEntry(
                  id: h.words.first.id,
                  wordbookId: h.words.first.wordbookId,
                  word: 'gift',
                  entryUid: 'wrong',
                )
              : h.words.first,
          expectedContentRevision: wrongIdentity
              ? h.fixture.entries.single['revision'] as String
              : 'wrong',
          expectedOverlayVersion: 1,
          operations: [
            LexiconOverlayOp.set(['lemma'], 'invalid'),
          ],
          eventId: 'invalid',
        ),
        throwsStateError,
      );
    }
    expect(
      h.sql.select("SELECT * FROM v2_mutations WHERE event_id='invalid'"),
      isEmpty,
    );
    expect(summary().word, 'gift');
  });
}
