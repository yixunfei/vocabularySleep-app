import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_book_update_preview_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';

import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';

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
  Future<LexiconBookUpdatePreviewV2> preview(
    String name,
    List<int> members,
  ) async {
    final f = await createLexiconUpdateFixture(
      p.join(h.temp.path, name),
      h.fixture,
      members,
      lemma: name,
    );
    return h.catalog.previewBookUpdate(f.root.path, wordbookId: book());
  }

  Future<Object> apply(LexiconBookUpdatePreviewV2 value, {String? request}) =>
      h.catalog.updateBook(
        value.directory,
        wordbookId: value.wordbookId,
        expectedGeneration: value.expectedGeneration,
        expectedPackageId: value.packageId,
        requestId: request ?? const Uuid().v4(),
      );
  List<Map<String, Object?>> rows(String table) => h.sql
      .select('SELECT * FROM $table')
      .map((r) => Map<String, Object?>.from(r))
      .toList();

  test('preview snapshots counts without changing application state', () async {
    final tables = [
      'words',
      'v2_app_books',
      'v2_study_items',
      'v2_overlays',
      'v2_active_content',
      'v2_content_packages',
      'v2_app_import_jobs',
      'v2_app_word_refs',
      'v2_app_retired_words',
      'v2_app_updates',
    ];
    final before = {for (final t in tables) t: rows(t)};
    final value = await preview('next', [3, 4, 1]);
    expect(
      [
        value.added,
        value.reused,
        value.retired,
        value.reactivated,
        value.changed,
        value.conflicts,
        value.itemCount,
        value.expectedGeneration,
      ],
      [1, 2, 1, 0, 2, 2, 3, 1],
    );
    expect({for (final t in tables) t: rows(t)}, before);
    expect(Directory(value.directory).existsSync(), isTrue);
    await apply(value);
    final again = await preview('return', [1, 2, 4]);
    expect(
      [again.added, again.reused, again.retired, again.reactivated],
      [0, 3, 1, 1],
    );
  });

  test(
    'confirmation uses published content after original source changes',
    () async {
      final value = await preview('reviewed', [1, 4]);
      // Corrupt only the caller-owned fixture, leaving reviewed content intact.
      await File(
        p.join(h.temp.path, 'reviewed', 'manifest.json'),
      ).writeAsString('{}');
      final request = const Uuid().v4();
      await apply(value, request: request);
      await apply(value, request: request);
      expect(h.catalog.bookGeneration(book()), 2);
      expect(rows('v2_app_updates'), hasLength(1));
      expect(h.database.getWordsLite(book()).map((w) => w.word), [
        'alpha',
        'reviewed',
      ]);
    },
  );

  test(
    'tampered published content and wrong directory reject before writes',
    () async {
      final value = await preview('tampered', [1, 4]);
      await expectLater(
        h.catalog.updateBook(
          p.join(h.temp.path, 'tampered'),
          wordbookId: book(),
          expectedGeneration: 1,
          expectedPackageId: value.packageId,
          requestId: const Uuid().v4(),
        ),
        throwsArgumentError,
      );
      await File(
        p.join(value.directory, 'content.sqlite'),
      ).writeAsString('broken');
      await expectLater(apply(value), throwsA(isA<FormatException>()));
      expect(h.catalog.bookGeneration(book()), 1);
      expect(rows('v2_app_updates'), isEmpty);
      expect(h.database.getWordsLite(book()), hasLength(3));
    },
  );

  test(
    'confirmation resolves edits made after preview without losing them',
    () async {
      final value = await preview('latest', [1]);
      expect(value.conflicts, 1);
      final draft = await h.repository.loadEditDraft(h.words.first);
      await h.repository.saveEditDraft(draft, [
        LexiconOverlayOp.set(['lemma'], 'latest'),
      ], eventId: 'after-preview');
      final result = await h.catalog.updateBook(
        value.directory,
        wordbookId: book(),
        expectedGeneration: value.expectedGeneration,
        expectedPackageId: value.packageId,
        requestId: const Uuid().v4(),
      );
      expect(result.conflicts, 0);
      final current = await h.repository.loadEditDraft(h.words.first);
      expect(current.current.lemma, 'latest');
      expect(current.overlayVersion, draft.overlayVersion + 1);
    },
  );

  test('stale preview cannot overwrite another confirmed version', () async {
    final old = await preview('older', [1, 2]);
    final next = await preview('newer', [1, 3]);
    await apply(next);
    await expectLater(apply(old), throwsStateError);
    expect(h.catalog.bookGeneration(book()), 2);
    expect(rows('v2_app_books').single['package_id'], next.packageId);
  });

  test(
    'preview rejects entry rebinding and invalid installed identity',
    () async {
      final f = await createLexiconUpdateFixture(
        p.join(h.temp.path, 'rebound'),
        h.fixture,
        [1],
        rebindEntry: true,
      );
      await expectLater(
        h.catalog.previewBookUpdate(f.root.path, wordbookId: book()),
        throwsStateError,
      );
      await expectLater(
        h.catalog.previewBookUpdate(h.fixture.root.path, wordbookId: 999999),
        throwsStateError,
      );
      expect(h.catalog.bookGeneration(book()), 1);
    },
  );

  test(
    'bounded preview handles many members and close waits for preparation',
    () async {
      final f = await createLexiconUpdateFixture(
        p.join(h.temp.path, 'paged'),
        h.fixture,
        List.generate(205, (i) => i + 1),
      );
      final pending = h.catalog.previewBookUpdate(
        f.root.path,
        wordbookId: book(),
      );
      final close = h.catalog.close();
      final value = await pending;
      await close;
      expect([value.itemCount, value.added, value.reused], [205, 202, 3]);
      await expectLater(
        h.catalog.previewBookUpdate(f.root.path, wordbookId: book()),
        throwsStateError,
      );
    },
  );
}
