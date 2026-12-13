import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_entry_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_revision_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_content_worker_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_package_installer_v2.dart';

import 'support/lexicon_package_fixture.dart';

void main() {
  const entryId = LexiconPackageFixture.entryId;
  late Directory root;
  late Database db;
  late LexiconPackageFixture fixture;
  late LexiconPackageInstallerV2 installer;
  final workers = <LexiconContentWorkerV2>[];

  setUp(() async {
    root = await Directory.systemTemp.createTemp('lexicon-worker-');
    db = sqlite3.open(p.join(root.path, 'app.sqlite'));
    db.execute('PRAGMA foreign_keys=ON');
    fixture = await LexiconPackageFixture.create(p.join(root.path, 'source'));
    installer = await LexiconPackageInstallerV2.open(
      db,
      p.join(root.path, 'content'),
    );
  });
  tearDown(() async {
    for (final worker in workers) {
      await worker.close();
    }
    workers.clear();
    db.dispose();
    await root.delete(recursive: true);
  });

  Future<LexiconContentWorkerV2> open({int generation = 0}) async {
    final selected = await installer.install(
      fixture.root.path,
      expectedGeneration: generation,
    );
    final worker = await LexiconContentWorkerV2.open(selected);
    workers.add(worker);
    return worker;
  }

  Future<void> rewriteEntry() async {
    final entry = fixture.entries.single;
    entry['revision'] = lexiconContentRevisionV2(entry);
    final content = sqlite3.open(p.join(fixture.root.path, 'content.sqlite'));
    content.execute('UPDATE entries SET revision=?,lemma=?,detail=?', [
      entry['revision'],
      entry['lemma'],
      jsonEncode({
        for (final key in ['senses', 'extensions']) key: entry[key],
      }),
    ]);
    content.dispose();
    await fixture.writeShard('entries', fixture.entries);
    await fixture.resignDatabase();
  }

  test(
    'background reader preserves immutable detail and ordered missing/revision results',
    () async {
      final worker = await open();
      final item = (await worker.page()).single;
      expect(worker.itemCount, 1);
      expect(worker.bookId, LexiconPackageFixture.bookId);
      final entries = await worker.details([
        LexiconEntryRefV2(item.entryId, item.revision),
        const LexiconEntryRefV2('missing', 'stale'),
        LexiconEntryRefV2(item.entryId, 'stale'),
      ]);
      expect(entries.skip(1), [null, null]);
      expect(entries.first!.glossesFor('zh'), ['礼物']);
      expect(
        entries.first!.data['extensions'],
        fixture.entries.single['extensions'],
      );
      expect(
        () => (entries.first!.data['extensions'] as Map)['source'] = 1,
        throwsUnsupportedError,
      );
      expect(await worker.page(afterOrdinal: item.ordinal), isEmpty);
    },
  );

  test('single request errors do not poison the worker', () async {
    final worker = await open();
    await expectLater(
      worker.page(limit: 201),
      throwsA(isA<LexiconReadExceptionV2>()),
    );
    expect(await worker.page(limit: 1), hasLength(1));
    await expectLater(
      worker.details(List.filled(61, const LexiconEntryRefV2('x', 'y'))),
      throwsArgumentError,
    );
    expect(await worker.details([]), isEmpty);
    await expectLater(
      worker.detail('x' * 129, revision: 'stale'),
      throwsArgumentError,
    );
  });

  test(
    'bounded pending queue drains before close and closes idempotently',
    () async {
      final worker = await open();
      final pending = Future.wait(
        List.generate(
          LexiconContentWorkerV2.maxPendingRequests,
          (_) => worker.page(),
        ),
      );
      await expectLater(worker.page(), throwsStateError);
      final closing = worker.close();
      await expectLater(worker.page(), throwsStateError);
      expect(
        await pending,
        hasLength(LexiconContentWorkerV2.maxPendingRequests),
      );
      await closing;
      await worker.close();
      await expectLater(
        worker.detail(entryId, revision: 'stale'),
        throwsStateError,
      );
    },
  );

  test(
    'existing worker remains pinned after activation and source removal',
    () async {
      final old = await open();
      final oldItem = (await old.page()).single;
      fixture = await LexiconPackageFixture.create(
        p.join(root.path, 'second'),
        lemma: 'present',
      );
      final next = await open(generation: 1);
      final nextItem = (await next.page()).single;
      // Only this test-created source is removed, after the installed copy exists.
      await fixture.root.delete(recursive: true);
      expect(
        (await old.detail(entryId, revision: oldItem.revision))!.lemma,
        'gift',
      );
      expect(
        (await next.detail(entryId, revision: nextItem.revision))!.lemma,
        'present',
      );
      expect(await next.detail(entryId, revision: oldItem.revision), isNull);
    },
  );

  test(
    'startup corruption and deadline fail promptly instead of hanging',
    () async {
      final selected = await installer.install(
        fixture.root.path,
        expectedGeneration: 0,
      );
      await expectLater(
        LexiconContentWorkerV2.open(
          selected,
          requestTimeout: const Duration(microseconds: 1),
        ),
        throwsA(isA<TimeoutException>()),
      );
      await File(
        p.join(selected.directory, 'manifest.json'),
      ).writeAsString('{}');
      await expectLater(
        LexiconContentWorkerV2.open(selected),
        throwsA(isA<LexiconReadExceptionV2>()),
      );
    },
  );

  test(
    'batch byte budget rejects before retaining multiple large details',
    () async {
      fixture.entries.single['extensions'] = {'large': 'x' * (3 * 1024 * 1024)};
      await rewriteEntry();
      final worker = await open();
      final item = (await worker.page()).single;
      final reference = LexiconEntryRefV2(item.entryId, item.revision);
      await expectLater(
        worker.details([reference, reference, reference]),
        throwsA(isA<LexiconReadExceptionV2>()),
      );
      expect(
        (await worker.detail(item.entryId, revision: item.revision))!.lemma,
        'gift',
      );
    },
  );

  test('summary byte budget can be satisfied by a smaller page', () async {
    fixture.entries.single['lemma'] = 'x' * (2 * 1024 * 1024);
    await rewriteEntry();
    final content = sqlite3.open(p.join(fixture.root.path, 'content.sqlite'));
    for (var ordinal = 2; ordinal <= 5; ordinal++) {
      final item = {
        ...fixture.items.first,
        'item_id': '44444444-4444-4444-8444-44444444444$ordinal',
        'ordinal': ordinal,
      };
      fixture.items.add(item);
      content.execute('INSERT INTO book_items VALUES (?,?,?,?,?)', [
        item['item_id'],
        item['book_id'],
        entryId,
        ordinal,
        jsonEncode(item['source_ref']),
      ]);
    }
    content.dispose();
    fixture.manifest['items'] = 5;
    await fixture.writeShard('items', fixture.items);
    await fixture.resignDatabase();
    final worker = await open();
    await expectLater(worker.page(), throwsA(isA<LexiconReadExceptionV2>()));
    expect(await worker.page(limit: 1), hasLength(1));
  });

  final actual = Directory(
    'build/wordbook_pipeline_631/new_concept_occurrences_package',
  );
  test(
    'real package details stream through a pinned worker in bounded batches',
    () async {
      final selected = await installer.install(
        actual.absolute.path,
        expectedGeneration: 0,
      );
      final worker = await LexiconContentWorkerV2.open(selected);
      workers.add(worker);
      var ordinal = 0;
      var count = 0;
      final identities = <String>{};
      while (true) {
        final page = await worker.page(afterOrdinal: ordinal, limit: 60);
        if (page.isEmpty) break;
        final entries = await worker.details([
          for (final item in page)
            LexiconEntryRefV2(item.entryId, item.revision),
        ]);
        expect(entries.any((entry) => entry == null), isFalse);
        count += entries.length;
        identities.addAll(entries.map((entry) => entry!.entryId));
        ordinal = page.last.ordinal;
      }
      expect(count, 908);
      expect(identities, hasLength(870));
    },
    skip: !actual.existsSync()
        ? 'Local validated Python package unavailable'
        : false,
  );
}
