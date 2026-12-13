import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_entry_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_practice_content_snapshot_v2.dart';
import 'package:vocabulary_sleep_app/src/models/practice_question_type.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_user_store_v2.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/learning/pinned_practice_question.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_content_policy.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';

import 'support/lexicon_package_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory root;
  late AppDatabaseService app;
  late LexiconApplicationCatalogV2 catalog;
  late LexiconPackageFixture fixture;
  late List<WordEntry> words;
  late LexiconPracticeContentSnapshotV2 snapshot;
  var labelCalls = 0;
  String label(String key) {
    labelCalls++;
    return key;
  }

  void edit(int index, String meaning, int version) =>
      LexiconUserStoreV2(app.isolatedConnection).saveOverlay(
        studyId: words[index].entryUid!,
        base: LexiconEntryV2.fromJson(fixture.entries.single),
        operations: [
          LexiconOverlayOp.set(
            ['senses'],
            [
              {
                'glosses': [
                  {'language': 'zh', 'text': meaning},
                ],
              },
            ],
          ),
        ],
        expectedVersion: version,
        eventId: 'meaning-$index-$version',
      );
  Future<PinnedPracticeQuestion> prepare(
    int position,
    PracticeQuestionType type, {
    String revision = 'test',
  }) => catalog.preparePracticeQuestion(
    snapshot.id,
    position,
    type,
    presentationRevision: revision,
    fieldLabel: label,
    random: Random(1),
  );
  setUp(() async {
    root = await Directory.systemTemp.createTemp('lexicon-questions-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => root.path);
    AppLogService.instance.resetForTest();
    app = await AppDatabaseService.createIsolated(
      p.join(root.path, 'app.sqlite'),
    );
    catalog = await LexiconApplicationCatalogV2.open(
      app,
      p.join(root.path, 'content'),
    );
    fixture = await LexiconPackageFixture.create(p.join(root.path, 'source'));
    final db = sqlite3.open(p.join(fixture.root.path, 'content.sqlite'));
    for (var i = 2; i <= 6; i++) {
      final item = {
        ...fixture.items.first,
        'item_id': '33333333-3333-4333-8333-${i.toString().padLeft(12, '0')}',
        'ordinal': i,
      };
      fixture.items.add(item);
      db.execute('INSERT INTO book_items VALUES (?,?,?,?,?)', [
        item['item_id'],
        item['book_id'],
        item['entry_id'],
        i,
        jsonEncode(item['source_ref']),
      ]);
    }
    db.dispose();
    fixture.manifest['items'] = 6;
    await fixture.writeShard('items', fixture.items);
    await fixture.resignDatabase();
    final book = await catalog.installNewBook(
      fixture.root.path,
      name: 'Fixture',
      glossLanguage: 'zh',
    );
    words = app.getWordsLite(book);
    final meanings = ['First!', 'FIRST', 'ثاني', '三番目', 'élève', '---'];
    for (var i = 0; i < words.length; i++) {
      edit(i, meanings[i], 0);
    }
    snapshot = await catalog.capturePracticeContent(
      wordbookId: book,
      orderedIds: [...List.generate(60, (i) => words[i % 4].id!), words[4].id!],
    );
    labelCalls = 0;
  });
  tearDown(() async {
    await catalog.close();
    app.dispose();
    await AppLogService.instance.flushForTest();
    AppLogService.instance.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await root.delete(recursive: true);
  });

  test(
    'a warmed pinned word uses the current labels and the frozen overlay',
    () async {
      final window = await catalog.readPracticeContent(
        snapshot.id,
        limit: 4,
        fieldLabel: label,
        rememberForQuestions: true,
      );
      edit(1, 'a later edit', 1);
      final requestedLabels = <String>[];
      final question = await catalog.preparePracticeQuestion(
        snapshot.id,
        1,
        PracticeQuestionType.flashcard,
        presentationRevision: 'changed labels',
        fieldLabel: (key) {
          requestedLabels.add(key);
          return 'current $key';
        },
      );
      expect(requestedLabels, contains('meaning'));
      expect(question.word.sourcePayloadJson, window[1].word.sourcePayloadJson);
      expect(question.word.displayMeaning, 'FIRST');
    },
  );

  test(
    '61 pinned positions retain first normalized display and old overlays on reopen',
    () async {
      edit(4, 'new meaning', 1);
      final question = await prepare(0, PracticeQuestionType.meaningChoice);
      expect(question.word.entryUid, words.first.entryUid);
      expect(question.options.toSet(), {'First!', 'ثاني', '三番目', 'élève'});
      expect(
        (await prepare(1, PracticeQuestionType.meaningChoice)).options.toSet(),
        {'FIRST', 'ثاني', '三番目', 'élève'},
      );
      await catalog.close();
      catalog = await LexiconApplicationCatalogV2.open(
        app,
        p.join(root.path, 'content'),
      );
      expect(
        (await prepare(0, PracticeQuestionType.meaningChoice)).options,
        question.options,
      );
      snapshot = await catalog.capturePracticeContent(
        wordbookId: words.first.wordbookId,
        orderedIds: words.take(5).map((w) => w.id!).toList(),
      );
      expect(
        (await prepare(0, PracticeQuestionType.meaningChoice)).options.toSet(),
        {'First!', 'ثاني', '三番目', 'new meaning'},
      );
    },
  );

  test(
    'same pin reuses complete pool; presentation and snapshot changes rebuild',
    () async {
      await prepare(0, PracticeQuestionType.flashcard);
      final one = labelCalls;
      expect(one, greaterThan(0));
      labelCalls = 0;
      await prepare(0, PracticeQuestionType.meaningChoice);
      expect(labelCalls, greaterThan(one * 60));
      labelCalls = 0;
      await prepare(0, PracticeQuestionType.meaningChoice);
      expect(labelCalls, one);
      labelCalls = 0;
      await prepare(0, PracticeQuestionType.meaningChoice, revision: 'other');
      expect(labelCalls, greaterThan(one * 60));
      snapshot = await catalog.capturePracticeContent(
        wordbookId: words.first.wordbookId,
        orderedIds: [words.first.id!],
      );
      final small = await prepare(
        0,
        PracticeQuestionType.meaningChoice,
        revision: 'other',
      );
      expect(small.resolved, PracticeQuestionType.flashcard);
      expect(small.gap, PracticeContentGap.distractors);
      expect(small.options, isEmpty);
    },
  );

  test(
    'failure on second candidate page is not cached and card/spelling skip the scan',
    () async {
      final original = app.isolatedConnection.select(
        'SELECT revision FROM v2_practice_content_items WHERE snapshot_id=? AND question_index=60',
        [snapshot.id],
      ).single['revision'];
      void revision(Object? value) => app.isolatedConnection.execute(
        'UPDATE v2_practice_content_items SET revision=? WHERE snapshot_id=? AND question_index=60',
        [value, snapshot.id],
      );
      revision(List.filled(64, 'f').join());
      expect(
        (await prepare(0, PracticeQuestionType.flashcard)).resolved,
        PracticeQuestionType.flashcard,
      );
      expect(
        (await prepare(0, PracticeQuestionType.spelling)).resolved,
        PracticeQuestionType.spelling,
      );
      await expectLater(
        prepare(0, PracticeQuestionType.meaningChoice),
        throwsStateError,
      );
      revision(original);
      expect(
        (await prepare(0, PracticeQuestionType.meaningChoice)).options.toSet(),
        {'First!', 'ثاني', '三番目', 'élève'},
      );
      await expectLater(
        prepare(61, PracticeQuestionType.flashcard),
        throwsRangeError,
      );
    },
  );

  test(
    'mixed type follows position rotation and missing meanings reduce it',
    () async {
      expect(
        (await prepare(0, PracticeQuestionType.mixed)).resolved,
        PracticeQuestionType.flashcard,
      );
      expect(
        (await prepare(1, PracticeQuestionType.mixed)).resolved,
        PracticeQuestionType.meaningChoice,
      );
      expect(
        (await prepare(2, PracticeQuestionType.mixed)).resolved,
        PracticeQuestionType.spelling,
      );
      snapshot = await catalog.capturePracticeContent(
        wordbookId: words.first.wordbookId,
        orderedIds: [words.last.id!],
      );
      final missing = await prepare(0, PracticeQuestionType.mixed);
      expect(missing.resolved, PracticeQuestionType.flashcard);
      expect(missing.mixedReduced, isTrue);
      expect(missing.options, isEmpty);
    },
  );

  test(
    'large pinned content shrinks candidate pages without losing distractors',
    () async {
      LexiconUserStoreV2(app.isolatedConnection).saveOverlay(
        studyId: words.first.entryUid!,
        base: LexiconEntryV2.fromJson(fixture.entries.single),
        operations: [
          LexiconOverlayOp.set([
            'extensions',
            'source',
            'notes',
            'story',
          ], 'x' * (1024 * 1024)),
          LexiconOverlayOp.set(
            ['senses'],
            [
              {
                'glosses': [
                  {'language': 'zh', 'text': 'First!'},
                ],
              },
            ],
          ),
        ],
        expectedVersion: 1,
        eventId: 'large-story',
      );
      snapshot = await catalog.capturePracticeContent(
        wordbookId: words.first.wordbookId,
        orderedIds: [
          ...List.filled(5, words.first.id!),
          words[2].id!,
          words[3].id!,
        ],
      );
      await expectLater(
        catalog.readPracticeContent(snapshot.id, fieldLabel: label, limit: 7),
        throwsA(isA<PracticeContentPageLimitException>()),
      );
      final question = await prepare(0, PracticeQuestionType.meaningChoice);
      expect(question.options.toSet(), {'First!', 'ثاني', '三番目'});
      expect(question.resolved, PracticeQuestionType.meaningChoice);
    },
  );

  test(
    'closing during candidate construction rejects the read and drains resources',
    () async {
      Future<void>? closing;
      var calls = 0;
      final pending = catalog.preparePracticeQuestion(
        snapshot.id,
        0,
        PracticeQuestionType.meaningChoice,
        presentationRevision: 'closing',
        fieldLabel: (key) {
          if (++calls == 10) {
            closing = catalog.close();
            unawaited(closing);
          }
          return key;
        },
      );
      await expectLater(pending, throwsStateError);
      expect(closing, isNotNull);
      await closing;
      await expectLater(
        prepare(0, PracticeQuestionType.flashcard),
        throwsStateError,
      );
    },
  );
}
