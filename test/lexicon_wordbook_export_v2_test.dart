import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_entry_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_revision_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_wordbook_export_v2.dart';
import 'test_support/pinned_practice_ui_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PinnedPracticeUiHarness h;
  late Directory output;
  setUp(() async {
    h = PinnedPracticeUiHarness();
    await h.setUp();
    output = await Directory(p.join(h.temp.path, 'exports')).create();
  });
  tearDown(() => h.tearDown());
  Future<List<Map<String, dynamic>>> records(String directory) async => [
    for (final line in await File(
      p.join(directory, 'items.jsonl'),
    ).readAsLines())
      jsonDecode(line) as Map<String, dynamic>,
  ];
  Future<void> edit(String value) async {
    final draft = await h.catalog.loadEditDraft(h.words.first);
    await h.catalog.saveOverlay(
      summary: h.words.first,
      expectedContentRevision: draft.upstream.revision,
      expectedOverlayVersion: draft.overlayVersion,
      operations: [
        ...draft.operations,
        LexiconOverlayOp.set(['lemma'], value),
      ],
      eventId: value,
    );
  }

  test(
    'isolate export preserves full content, provenance and distinct study overlays',
    () async {
      final draft = await h.catalog.loadEditDraft(h.words.first);
      await h.catalog.saveOverlay(
        summary: h.words.first,
        expectedContentRevision: draft.upstream.revision,
        expectedOverlayVersion: draft.overlayVersion,
        operations: [
          ...draft.operations,
          LexiconOverlayOp.set(
            ['examples'],
            [
              {
                'text': 'example',
                'custom': [null, false, 0],
              },
            ],
          ),
          LexiconOverlayOp.set(
            ['media'],
            [
              {'uri': 'https://example.invalid/audio.mp3', 'extra': 0},
            ],
          ),
        ],
        eventId: 'rich-export',
      );
      final current = await h.catalog.loadEditDraft(h.words.first);
      final result = await h.catalog.exportWordbookContent(
        h.words.first.wordbookId,
        output.path,
      );
      final manifest =
          jsonDecode(
                await File(
                  p.join(result.directory, 'manifest.json'),
                ).readAsString(),
              )
              as Map;
      final rows = await records(result.directory);
      expect(result.itemCount, 3);
      expect(rows.map((r) => r['entry']['lemma']), ['alpha', 'beta', 'gamma']);
      expect(rows.map((r) => r['study']['study_id']).toSet(), hasLength(3));
      expect(rows.map((r) => r['entry']['entry_id']).toSet(), hasLength(1));
      expect(rows.first['source_ref'], h.fixture.items.first['source_ref']);
      expect(rows.first['upstream'], h.fixture.entries.single);
      expect(rows.first['entry'], {
        ...current.current.data,
        'revision': lexiconContentRevisionV2(current.current.data),
      });
      final overlay = rows.first['overlay'] as Map;
      final reconstructed = LexiconOverlayV2.resolve(
        base: LexiconEntryV2.fromJson(
          Map<String, Object?>.from(overlay['base'] as Map),
        ),
        upstream: LexiconEntryV2.fromJson(
          Map<String, Object?>.from(rows.first['upstream'] as Map),
        ),
        operations: [
          for (final op in overlay['operations'] as List)
            LexiconOverlayOp.fromJson(Map<String, Object?>.from(op as Map)),
        ],
      ).entry;
      expect(reconstructed.data, current.current.data);
      expect(manifest['release_allowed'], isFalse);
      expect(manifest['source_package'], h.fixture.manifest);
      expect(manifest['includes']['learning_history'], isFalse);
      expect(manifest['includes']['external_media_bytes'], isFalse);
      final bytes = await File(
        p.join(result.directory, 'items.jsonl'),
      ).readAsBytes();
      expect(result.payloadBytes, bytes.length);
      expect(result.payloadSha256, sha256.convert(bytes).toString());
      expect(manifest['payload']['sha256'], result.payloadSha256);
      expect(output.listSync(), hasLength(1));
    },
  );

  test(
    'read snapshot stays consistent while another connection saves',
    () async {
      var changed = false;
      final result = await exportLexiconWordbookV2(
        databasePath: h.database.dbPath,
        contentRoot: h.catalog.installer.root,
        wordbookId: h.words.first.wordbookId,
        outputRoot: output.path,
        onProgress: (count) async {
          if (count == 0 && !changed) {
            changed = true;
            await edit('after-snapshot');
          }
        },
      );
      expect(
        (await records(result.directory)).first['entry']['lemma'],
        'alpha',
      );
      final next = await h.catalog.exportWordbookContent(
        h.words.first.wordbookId,
        output.path,
      );
      expect(
        (await records(next.directory)).first['entry']['lemma'],
        'after-snapshot',
      );
    },
  );

  test(
    'failure after payload completion never publishes or removes other files',
    () async {
      final sentinel = File(p.join(output.path, 'keep.txt'));
      await sentinel.writeAsString('keep');
      await expectLater(
        exportLexiconWordbookV2(
          databasePath: h.database.dbPath,
          contentRoot: h.catalog.installer.root,
          wordbookId: h.words.first.wordbookId,
          outputRoot: output.path,
          onProgress: (count) async {
            if (count == 3) throw StateError('injected publish failure');
          },
        ),
        throwsStateError,
      );
      expect(output.listSync().map((f) => p.basename(f.path)), ['keep.txt']);
      expect(await sentinel.readAsString(), 'keep');
    },
  );

  test(
    'missing canonical revision fails instead of skipping content',
    () async {
      h.sql.execute('UPDATE v2_app_word_refs SET revision=? WHERE word_id=?', [
        '0' * 64,
        h.words.first.id,
      ]);
      await expectLater(
        h.catalog.exportWordbookContent(h.words.first.wordbookId, output.path),
        throwsStateError,
      );
      expect(output.listSync(), isEmpty);
    },
  );

  test('oversized overlay is rejected before JSON decoding', () async {
    h.sql.execute('UPDATE v2_overlays SET ops_json=? WHERE study_id=?', [
      'x' * (4 * 1024 * 1024 + 1),
      h.words.first.entryUid,
    ]);
    await expectLater(
      h.catalog.exportWordbookContent(h.words.first.wordbookId, output.path),
      throwsFormatException,
    );
    expect(output.listSync(), isEmpty);
  });

  test(
    'unmarked application and noncanonical ordinary book are not silently exported',
    () async {
      final unmarked = p.join(h.temp.path, 'unmarked.sqlite');
      sqlite3.open(unmarked).dispose();
      await expectLater(
        exportLexiconWordbookV2(
          databasePath: unmarked,
          contentRoot: h.catalog.installer.root,
          wordbookId: h.words.first.wordbookId,
          outputRoot: output.path,
        ),
        throwsStateError,
      );
      final other = -999;
      await expectLater(
        h.catalog.exportWordbookContent(other, output.path),
        throwsStateError,
      );
      expect(output.listSync(), isEmpty);
    },
  );

  test('catalog close waits for its export and rejects new work', () async {
    final pending = h.catalog.exportWordbookContent(
      h.words.first.wordbookId,
      output.path,
    );
    await h.catalog.close();
    expect((await pending).itemCount, 3);
    await expectLater(
      h.catalog.exportWordbookContent(h.words.first.wordbookId, output.path),
      throwsStateError,
    );
  });

  test(
    'streaming crosses multiple progress boundaries without merging repeated entries',
    () async {
      final large = PinnedPracticeUiHarness(itemCount: 205);
      await large.setUp();
      try {
        final destination = await Directory(
          p.join(large.temp.path, 'export'),
        ).create();
        final progress = <int>[];
        final result = await exportLexiconWordbookV2(
          databasePath: large.database.dbPath,
          contentRoot: large.catalog.installer.root,
          wordbookId: large.words.first.wordbookId,
          outputRoot: destination.path,
          onProgress: (count) async {
            progress.add(count);
          },
        );
        expect(progress, [0, 100, 200, 205]);
        final rows = await records(result.directory);
        expect(rows, hasLength(205));
        expect(rows.last['ordinal'], 205);
        expect(rows.last['overlay'], isNull);
        expect(rows.map((r) => r['study']['study_id']).toSet(), hasLength(205));
      } finally {
        await large.tearDown();
      }
    },
  );

  test(
    'missing immutable content package fails without publishing an artifact',
    () async {
      final package = h.catalog.installer.active(
        h.fixture.manifest['book']['book_id'] as String,
      )!;
      final content = File(p.join(package.directory, 'content.sqlite'));
      final held = await content.rename(
        p.join(package.directory, 'content.held'),
      );
      try {
        await expectLater(
          h.catalog.exportWordbookContent(
            h.words.first.wordbookId,
            output.path,
          ),
          throwsFormatException,
        );
        expect(output.listSync(), isEmpty);
      } finally {
        await held.rename(content.path);
      }
    },
  );
}
