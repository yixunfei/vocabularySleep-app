import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_package_manifest_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_shadow_mapping_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_shadow_content_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_shadow_adoption_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/repositories/practice_session_ledger_schema.dart';
import 'package:vocabulary_sleep_app/src/repositories/practice_writer_ownership.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_backup_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_audit_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_preparation_v2.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';

import 'support/lexicon_archived_practice_rehearsal.dart';
import 'support/lexicon_package_fixture.dart';
import 'support/lexicon_update_fixture.dart';
import 'test_support/app_state_test_doubles.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root, output;
  late AppDatabaseService app;
  late Database db;
  late LexiconPackageFixture fixture;
  late LexiconShadowContentV2 staged;
  late int book, special;
  late List<int> ids;
  var defaultRequests = 0;
  const channel = MethodChannel('plugins.flutter.io/path_provider');

  const legacyView = <String, Object?>{
    'autoAddWeakWordsToTask': false,
    'autoPlayPronunciation': false,
    'showHintsByDefault': false,
    'showAnswerFeedbackDialog': false,
    'defaultQuestionType': 'flashcard',
  };

  AppState practiceState(AppDatabaseService database) {
    final settings = SettingsService(database);
    return AppState(
      database: database,
      settings: settings,
      playback: TrackingPlaybackService(),
      ambient: StubAmbientService(),
      asr: StubAsrService(),
      focusService: StubFocusService(database, settings: settings),
    );
  }

  Future<PracticeRecoveryContext> seedPausedPractice(
    List<WordEntry> words,
  ) async {
    final source = app.dbPath;
    final state = practiceState(app);
    final context = PracticeRecoveryContext(
      sessionId: 'adopt-paused',
      title: 'Paused rehearsal',
      words: words,
    );
    try {
      await state.preparePracticeRecovery(context, legacyView);
      await state.commitPracticeSessionAnswer(
        submission: PracticeSessionSubmission(
          question: PracticeQuestionIdentity(
            sessionId: context.sessionId,
            index: 0,
          ),
          entry: words.first,
          remembered: true,
          createdAt: DateTime.utc(2026, 11, 21),
          recoveryView: legacyView,
        ),
        title: context.title,
        words: words,
        recoveryContext: context,
      );
      await state.setPracticeRecoveryStatus(context.sessionId, 'paused');
      return context;
    } finally {
      await state.closePracticePersistence();
      state.dispose();
      app = await AppDatabaseService.openIsolated(source);
      db = app.isolatedConnection;
    }
  }

  Future<void> stage({bool secondClaim = true}) async {
    final prepared = await runLexiconShadowPreparationV2(
      sourcePath: app.dbPath,
      outputRoot: output.path,
    );
    final claims = <Map<String, Object?>>[];
    db.execute('BEGIN');
    try {
      for (var i = 0; i < (secondClaim ? 2 : 1); i++) {
        claims.add({
          'old_word_id': ids[i],
          'legacy_sha256': archiveShadowLegacyWordV2(db, ids[i], (_) {}),
          'item_id': fixture.items[i]['item_id'],
          'evidence': 'reviewed-fixture',
        });
      }
    } finally {
      db.execute('ROLLBACK');
    }
    final file = File(p.join(root.path, 'claims.jsonl'));
    await file.writeAsString(claims.map((r) => '${jsonEncode(r)}\n').join());
    final mapped = await runLexiconShadowMappingV2(
      preparationDirectory: prepared.directory,
      outputRoot: output.path,
      claimsPath: file.path,
      books: [
        LexiconShadowBookSelectionV2(
          oldBookId: book,
          directory: fixture.root.path,
          packageId: (await LexiconPackageManifestV2.read(
            fixture.root.path,
          )).packageId,
        ),
      ],
    );
    final content = await createLexiconShadowContentV2(
      mappingDirectory: mapped.directory,
      outputRoot: output.path,
    );
    staged = await resumeLexiconShadowContentV2(content.directory);
  }

  Future<LexiconShadowAdoptionV2> create() => createLexiconShadowAdoptionV2(
    contentDirectory: staged.directory,
    outputRoot: output.path,
  );
  T inspect<T>(String directory, T Function(Database target) action) {
    final target = sqlite3.open(p.join(directory, 'application.sqlite'));
    try {
      return action(target);
    } finally {
      target.dispose();
    }
  }

  Future<void> checkpoint(String directory) => expectLater(
    adoptLexiconShadowReferencesV2(
      directory,
      onBook: (_) async {
        throw StateError('after-book-commit');
      },
    ),
    throwsStateError,
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('shadow-adopt-');
    output = await Directory(p.join(root.path, 'jobs')).create();
    defaultRequests = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async {
          defaultRequests++;
          return root.path;
        });
    AppLogService.instance.resetForTest();
    app = await AppDatabaseService.createIsolated(
      p.join(root.path, 'source.sqlite'),
    );
    db = app.isolatedConnection;
    db.execute(
      "INSERT INTO wordbooks(name,path,metadata_json) VALUES('personal','fixture:book','{\"private\":true}')",
    );
    book = db.lastInsertRowId;
    special = app
        .getWordbooks()
        .singleWhere((b) => b.path == 'builtin:favorites')
        .id;
    ids = [];
    for (var i = 0; i < 3; i++) {
      app.addWord(
        i == 2 ? special : book,
        WordEntryPayload(
          word: 'personal-$i',
          entryUid: 'old-$i',
          fields: [
            WordFieldItem(
              key: 'meaning',
              label: 'Meaning',
              value: '释义$i',
              tags: const ['keep'],
            ),
          ],
        ),
      );
      ids.add(db.select('SELECT max(id) AS n FROM words').single['n'] as int);
    }
    db.execute('ALTER TABLE words ADD COLUMN unknown_value BLOB');
    db.execute("UPDATE words SET unknown_value=x'ff0080'");
    db.execute('UPDATE words SET sort_index=9 WHERE id=?', [ids.first]);
    db.execute('UPDATE words SET sort_index=-2 WHERE id=?', [ids[1]]);
    db.execute('INSERT INTO progress(word_id,times_correct) VALUES(?,8)', [
      ids.first,
    ]);
    db.execute(
      "INSERT INTO user_marks(word_id,type,note) VALUES(?,'important','keep')",
      [ids.first],
    );
    db.execute(
      "INSERT INTO notes(title,content) VALUES('private','unchanged')",
    );
    final original = await LexiconPackageFixture.create(
      p.join(root.path, 'original'),
    );
    fixture = await createLexiconUpdateFixture(
      p.join(root.path, 'package'),
      original,
      [1, 2],
    );
    await stage();
  });
  tearDown(() async {
    app.dispose();
    await AppLogService.instance.flushForTest();
    AppLogService.instance.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await root.delete(recursive: true);
  });

  test(
    'complete copy adopts old IDs and content through actual runtime, edit and reopen',
    () async {
      final original = await File(app.dbPath).readAsBytes();
      final sourceStage = await File(
        p.join(staged.directory, 'application.sqlite'),
      ).readAsBytes();
      final job = await create();
      final result = await resumeLexiconShadowAdoptionV2(job.directory);
      expect(result.phase, 'references_ready');
      expect(
        [result.adoptedBooks, result.adoptedWords, result.retainedWords],
        [1, 2, 1],
      );
      final studies = inspect(
        job.directory,
        (target) => target
            .select('SELECT * FROM v2_study_items ORDER BY local_id')
            .map((r) => Map<String, Object?>.from(r))
            .toList(),
      );
      expect(studies.map((r) => r['local_id']), ids.take(2));
      expect(studies.map((r) => r['legacy_word_id']), ids.take(2));
      final identity = sqlite3.open(p.join(job.directory, 'identity.sqlite'));
      try {
        expect(
          studies.map((r) => r['study_id']),
          identity
              .select(
                'SELECT study_id FROM words WHERE old_book_id=? ORDER BY old_word_id',
                [book],
              )
              .map((r) => r['study_id']),
        );
      } finally {
        identity.dispose();
      }
      inspect(job.directory, (target) {
        expect(
          target
              .select('SELECT times_correct FROM progress')
              .single
              .values
              .single,
          8,
        );
        expect(
          target.select('SELECT note FROM user_marks').single.values.single,
          'keep',
        );
        expect(
          target.select('SELECT content FROM notes').single.values.single,
          'unchanged',
        );
        expect(
          target
              .select('SELECT unknown_value FROM words WHERE id=?', [ids.first])
              .single
              .values
              .single,
          [255, 0, 128],
        );
        expect(
          target
              .select(
                'SELECT count(*) AS n FROM word_fields WHERE word_id IN (?,?)',
                ids.take(2).toList(),
              )
              .single['n'],
          0,
        );
        expect(
          target.select(
            'SELECT count(*) AS n FROM word_fields WHERE word_id=?',
            [ids.last],
          ).single['n'],
          1,
        );
        expect(
          target
              .select('SELECT metadata_json FROM wordbooks WHERE id=?', [book])
              .single
              .values
              .single,
          '{"private":true}',
        );
      });
      await resumeLexiconShadowAdoptionV2(job.directory);
      final runtime = await AppDatabaseService.openIsolated(
        p.join(job.directory, 'application.sqlite'),
      );
      var catalog = await LexiconApplicationCatalogV2.open(
        runtime,
        p.join(job.directory, 'content'),
      );
      try {
        final words = runtime.getWordsLite(book);
        expect(words.map((w) => w.id), [ids[1], ids[0]]);
        final word = words.singleWhere((w) => w.id == ids.first);
        final full = await catalog.hydrate(word, fieldLabel: (key) => key);
        expect(full!.displayMeaning, contains('释义0'));
        expect(full.fields.any((f) => f.tags.contains('keep')), isTrue);
        expect(
          runtime.searchWords(book, query: '释义0', mode: 'all').single.id,
          ids.first,
        );
        final draft = await catalog.loadEditDraft(word);
        await catalog.saveOverlay(
          summary: word,
          expectedContentRevision: draft.upstream.revision,
          expectedOverlayVersion: 1,
          operations: [
            ...draft.operations,
            LexiconOverlayOp.set(['lemma'], 'edited-personal'),
          ],
          eventId: 'shadow-edit-test',
        );
        await catalog.close();
        runtime.dispose();
        await runtime.init();
        catalog = await LexiconApplicationCatalogV2.open(
          runtime,
          p.join(job.directory, 'content'),
        );
        final reloaded = runtime
            .getWordsLite(book)
            .singleWhere((w) => w.id == ids.first);
        expect(reloaded.word, 'edited-personal');
        expect(reloaded.entryUid, studies.first['study_id']);
        expect(
          (await catalog.hydrate(reloaded, fieldLabel: (key) => key))!.word,
          'edited-personal',
        );
        expect(runtime.getWordsLite(special).single.id, ids.last);
      } finally {
        await catalog.close();
        runtime.dispose();
      }
      expect(await File(app.dbPath).readAsBytes(), original);
      expect(
        await File(
          p.join(staged.directory, 'application.sqlite'),
        ).readAsBytes(),
        sourceStage,
      );
      expect(defaultRequests, 0);
    },
  );

  test('backup preserves pinned order adopted from the old app', () async {
    final job = await create();
    await resumeLexiconShadowAdoptionV2(job.directory);
    final runtime = await AppDatabaseService.openIsolated(
      p.join(job.directory, 'application.sqlite'),
    );
    final catalog = await LexiconApplicationCatalogV2.open(
      runtime,
      p.join(job.directory, 'content'),
    );
    try {
      final orderedIds = [ids[1], ids[0]];
      await catalog.capturePracticeContent(
        wordbookId: book,
        orderedIds: orderedIds,
      );
      final result = await catalog.backupApplication(output.path);
      final verified = await verifyLexiconApplicationBackupV2(result.directory);
      expect(verified.databaseSha256, result.databaseSha256);
      final copy = sqlite3.open(result.databasePath, mode: OpenMode.readOnly);
      try {
        final rows = copy.select(
          'SELECT word_id,ordinal FROM v2_practice_content_items '
          'ORDER BY question_index',
        );
        expect(rows.map((row) => row['word_id']), orderedIds);
        expect(rows.map((row) => row['ordinal']), [1, 2]);
        expect(fixture.items[1]['ordinal'], 2);
      } finally {
        copy.dispose();
      }
    } finally {
      await catalog.close();
      runtime.dispose();
    }
  });

  test('word fault rolls back book activation, overlays and fields', () async {
    final job = await create();
    await expectLater(
      adoptLexiconShadowReferencesV2(
        job.directory,
        onWord: (_) {
          throw StateError('word-fault');
        },
      ),
      throwsStateError,
    );
    inspect(job.directory, (target) {
      expect(target.select('SELECT * FROM v2_active_content'), isEmpty);
      expect(target.select('SELECT * FROM v2_mutations'), isEmpty);
      expect(
        target.select('SELECT count(*) AS n FROM word_fields').single['n'],
        3,
      );
      expect(
        target.select(
          'SELECT status FROM v2_shadow_adoption_books WHERE old_book_id=?',
          [book],
        ).single['status'],
        'writing',
      );
    });
    expect(
      (await resumeLexiconShadowAdoptionV2(job.directory)).adoptedWords,
      2,
    );
  });

  test(
    'book checkpoint resumes without regenerating identities or events',
    () async {
      final job = await create();
      await checkpoint(job.directory);
      final events = inspect(
        job.directory,
        (target) => target
            .select('SELECT * FROM v2_mutations ORDER BY sequence')
            .map((r) => r.values.toList())
            .toList(),
      );
      expect(events, hasLength(4));
      final visited = <int>[];
      expect(
        (await adoptLexiconShadowReferencesV2(
          job.directory,
          onWord: visited.add,
        )).phase,
        'references_ready',
      );
      expect(visited, isEmpty);
      expect(
        inspect(
          job.directory,
          (target) => target
              .select('SELECT * FROM v2_mutations ORDER BY sequence')
              .map((r) => r.values.toList())
              .toList(),
        ),
        events,
      );
    },
  );

  test('one unresolved identity retains whole book', () async {
    await stage(secondClaim: false);
    final job = await create();
    final result = await resumeLexiconShadowAdoptionV2(job.directory);
    expect([result.adoptedWords, result.retainedWords], [0, 3]);
    inspect(job.directory, (target) {
      expect(
        target.select(
          'SELECT reason FROM v2_shadow_adoption_books WHERE old_book_id=?',
          [book],
        ).single['reason'],
        'unresolved_content',
      );
      expect(target.select('SELECT * FROM v2_app_books'), isEmpty);
      expect(
        target.select('SELECT count(*) AS n FROM word_fields').single['n'],
        3,
      );
    });
  });

  test(
    'media dependency retains whole book without dropping references',
    () async {
      final field = db.select('SELECT id FROM word_fields WHERE word_id=?', [
        ids.first,
      ]).single['id'];
      db.execute(
        "INSERT INTO word_field_media(word_field_id,media_type,media_source,sort_order) VALUES(?,'audio','file:missing.mp3',0)",
        [field],
      );
      await stage();
      final job = await create();
      expect(
        (await resumeLexiconShadowAdoptionV2(job.directory)).adoptedWords,
        0,
      );
      inspect(
        job.directory,
        (target) => expect(
          target.select(
            'SELECT reason FROM v2_shadow_adoption_books WHERE old_book_id=?',
            [book],
          ).single['reason'],
          'media_dependency_unresolved',
        ),
      );
    },
  );

  test(
    'resume continues the next book with independent study identities',
    () async {
      db.execute(
        "INSERT INTO wordbooks(name,path) VALUES('second','fixture:second')",
      );
      final second = db.lastInsertRowId;
      app.addWord(
        second,
        const WordEntryPayload(
          word: 'second-word',
          fields: [
            WordFieldItem(key: 'meaning', label: 'Meaning', value: '第二本释义'),
          ],
        ),
      );
      final extraId =
          db.select('SELECT max(id) AS n FROM words').single['n'] as int;
      final extra = await LexiconPackageFixture.create(
        p.join(root.path, 'second-package'),
      );
      const bookUuid = '55555555-5555-4555-8555-555555555555';
      extra.manifest['book']['book_id'] = bookUuid;
      for (final item in extra.items) {
        item['book_id'] = bookUuid;
      }
      final content = sqlite3.open(p.join(extra.root.path, 'content.sqlite'));
      content.execute('UPDATE books SET book_id=?,detail=?', [
        bookUuid,
        jsonEncode(extra.manifest['book']),
      ]);
      content.execute('UPDATE book_items SET book_id=?', [bookUuid]);
      content.dispose();
      await extra.writeShard('items', extra.items);
      await extra.resignDatabase();
      final prepared = await runLexiconShadowPreparationV2(
        sourcePath: app.dbPath,
        outputRoot: output.path,
      );
      final claims = <Map<String, Object?>>[];
      db.execute('BEGIN');
      try {
        for (final pair in [
          (ids[0], fixture.items[0]['item_id']),
          (ids[1], fixture.items[1]['item_id']),
          (extraId, extra.items.single['item_id']),
        ]) {
          claims.add({
            'old_word_id': pair.$1,
            'legacy_sha256': archiveShadowLegacyWordV2(db, pair.$1, (_) {}),
            'item_id': pair.$2,
            'evidence': 'reviewed-two-books',
          });
        }
      } finally {
        db.execute('ROLLBACK');
      }
      final file = File(p.join(root.path, 'two-book-claims.jsonl'));
      await file.writeAsString(claims.map((r) => '${jsonEncode(r)}\n').join());
      final mapped = await runLexiconShadowMappingV2(
        preparationDirectory: prepared.directory,
        outputRoot: output.path,
        claimsPath: file.path,
        books: [
          for (final pair in [(book, fixture), (second, extra)])
            LexiconShadowBookSelectionV2(
              oldBookId: pair.$1,
              directory: pair.$2.root.path,
              packageId: (await LexiconPackageManifestV2.read(
                pair.$2.root.path,
              )).packageId,
            ),
        ],
      );
      final stagedJob = await createLexiconShadowContentV2(
        mappingDirectory: mapped.directory,
        outputRoot: output.path,
      );
      staged = await resumeLexiconShadowContentV2(stagedJob.directory);
      final job = await create();
      await checkpoint(job.directory);
      final visited = <int>[];
      final result = await adoptLexiconShadowReferencesV2(
        job.directory,
        onWord: visited.add,
      );
      expect(visited, [extraId]);
      expect([result.adoptedBooks, result.adoptedWords], [2, 3]);
      inspect(job.directory, (target) {
        expect(
          target
              .select(
                'SELECT count(DISTINCT study_id) AS n FROM v2_study_items',
              )
              .single['n'],
          3,
        );
        expect(
          target.select('SELECT count(*) AS n FROM v2_mutations').single['n'],
          6,
        );
      });
    },
  );

  for (final status in ['active', 'paused']) {
    test(
      '$status practice without a valid ledger blocks reference migration',
      () async {
        preparePracticeSessionLedger(db);
        db.execute(
          "INSERT INTO practice_session_recovery VALUES('s',2,'{}','{}',?,'t','t')",
          [status],
        );
        await stage();
        await expectLater(create(), throwsStateError);
      },
    );
  }

  test(
    'paused practice resumes under original identity after adopting and reopening',
    () async {
      final queueIds = ids.take(2).toList();
      final originals = app.getFullWordsByIds(queueIds);
      final words = [for (final id in queueIds) originals[id]!];
      final context = await seedPausedPractice(words);
      final receipt = db
          .select('SELECT payload FROM practice_answer_receipts')
          .single['payload'];
      await stage();
      final job = await create();
      expect(
        (await resumeLexiconShadowAdoptionV2(job.directory)).adoptedWords,
        2,
      );
      final path = p.join(job.directory, 'application.sqlite');
      final root = p.join(job.directory, 'content');
      final runtime = await AppDatabaseService.openIsolated(path);
      final catalog = await LexiconApplicationCatalogV2.open(runtime, root);
      final state = practiceState(runtime);
      try {
        final target = runtime.isolatedConnection;
        final newUid = target.select('SELECT entry_uid FROM words WHERE id=?', [
          queueIds.last,
        ]).single['entry_uid'];
        expect(newUid, isNot(words.last.entryUid));
        expect(
          target
              .select('SELECT payload FROM practice_answer_receipts')
              .single['payload'],
          receipt,
        );
        final resumed = await state.readPracticeRecovery(context.sessionId);
        expect(resumed.status, 'paused');
        expect(resumed.cursor, 1);
        expect(resumed.definition, context.definition);
        expect(
          resumed.words.map((w) => w.toJsonMap()),
          words.map((w) => w.toJsonMap()),
        );
        PracticeSessionSubmission submit(WordEntry word) =>
            PracticeSessionSubmission(
              question: PracticeQuestionIdentity(
                sessionId: context.sessionId,
                index: 1,
              ),
              entry: word,
              remembered: false,
              addToTask: true,
              recoveryView: legacyView,
              createdAt: DateTime.utc(2026, 11, 21),
            );
        final wrong = submit(resumed.words.last.copyWith(word: 'replaced'));
        await expectLater(
          state.commitPracticeSessionAnswer(
            submission: wrong,
            title: context.title,
            words: resumed.words,
            recoveryContext: resumed.recoveryContext,
          ),
          throwsA(anything),
        );
        final answer = submit(resumed.words.last);
        for (var i = 0; i < 2; i++) {
          await state.commitPracticeSessionAnswer(
            submission: answer,
            title: context.title,
            words: resumed.words,
            recoveryContext: resumed.recoveryContext,
          );
        }
        expect(
          target
              .select('SELECT study_id,word_id FROM v2_collection_members')
              .single
              .values,
          [newUid, queueIds.last],
        );
        expect(
          target
              .select('SELECT count(*) AS n FROM practice_answer_receipts')
              .single['n'],
          2,
        );
        expect(
          target
              .select('SELECT count(*) AS n FROM practice_task_outbox')
              .single['n'],
          0,
        );
      } finally {
        await state.closePracticePersistence();
        state.dispose();
        await catalog.close();
        runtime.dispose();
      }
      final reopened = await AppDatabaseService.openIsolated(path);
      final finalState = practiceState(reopened);
      try {
        final restored = await finalState.readPracticeRecovery(
          context.sessionId,
        );
        expect(restored.cursor, 2);
        expect(restored.status, 'completed');
        expect(restored.answers.first.payload, receipt);
        expect(restored.answers.last.wordId, queueIds.last);
        expect(restored.words.last.entryUid, words.last.entryUid);
      } finally {
        await finalState.closePracticePersistence();
        finalState.dispose();
        reopened.dispose();
      }
    },
  );

  test('pending outbox blocks reference migration', () async {
    preparePracticeSessionLedger(db);
    db.execute("INSERT INTO practice_task_outbox VALUES('s',0,'{}')");
    await stage();
    await expectLater(create(), throwsStateError);
  });

  test(
    'archived paused practice survives isolated switches and WAL replay',
    () async {
      db.execute(
        'INSERT INTO word_fields(word_id,field_key,field_label,field_value_json,sort_order) VALUES(?,?,?,?,?)',
        [ids.first, 'source_entry', 'Source entry', '"retained source row"', 1],
      );
      final originals = app.getFullWordsByIds(ids.take(2).toList());
      final first = originals[ids.first]!, second = originals[ids[1]]!;
      final context = await seedPausedPractice([first, second, first]);
      await stage();
      final job = await create();
      await resumeLexiconShadowAdoptionV2(job.directory);
      final legacy = app.dbPath;
      app.dispose();
      await rehearseArchivedPracticeSwitch(
        root: root,
        output: output,
        legacy: legacy,
        jobDirectory: job.directory,
        book: book,
        first: first,
        second: second,
        context: context,
        view: legacyView,
        practiceState: practiceState,
      );
    },
  );

  test(
    'modified archived practice content prevents candidate readiness',
    () async {
      final queue = app.getFullWordsByIds(ids.take(2).toList());
      await seedPausedPractice([queue[ids.first]!, queue[ids[1]]!]);
      await stage();
      final job = await create();
      inspect(job.directory, (target) {
        const guard = 'legacy_adoption_practice_words_update_immutable';
        expect(
          () => target.execute(
            "UPDATE legacy_adoption_practice_words SET entry_json='{}'",
          ),
          throwsA(isA<SqliteException>()),
        );
        final sql =
            target.select('SELECT sql FROM sqlite_master WHERE name=?', [
                  guard,
                ]).single['sql']
                as String;
        target.execute('DROP TRIGGER $guard');
        target.execute(
          "UPDATE legacy_adoption_practice_words SET entry_json='{}'",
        );
        target.execute(sql);
      });
      await expectLater(
        resumeLexiconShadowAdoptionV2(job.directory),
        throwsStateError,
      );
    },
  );

  test('completed history remains byte-equivalent across adoption', () async {
    preparePracticeSessionLedger(db);
    db.execute("INSERT INTO practice_sessions VALUES('s','old','[]',0,0,0)");
    db.execute(
      "INSERT INTO practice_session_recovery VALUES('s',2,'{}','{}','completed','t','t')",
    );
    await stage();
    final job = await create();
    expect(
      (await resumeLexiconShadowAdoptionV2(job.directory)).adoptedWords,
      2,
    );
    inspect(
      job.directory,
      (target) => expect(
        target.select('SELECT * FROM practice_session_recovery').single.values,
        db.select('SELECT * FROM practice_session_recovery').single.values,
      ),
    );
  });

  for (final sql in [
    "UPDATE notes SET content='tampered'",
    "UPDATE words SET unknown_value=x'01' WHERE id=1",
    "UPDATE v2_overlays SET revision='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'",
    "UPDATE v2_mutations SET payload='{}' WHERE sequence=1",
    "UPDATE v2_shadow_adoption_books SET reason='changed'",
  ]) {
    test('resume rejects changed migrated artifact: $sql', () async {
      final job = await create();
      await checkpoint(job.directory);
      inspect(job.directory, (target) {
        String? guard;
        if (sql.startsWith('UPDATE words')) {
          guard =
              target
                      .select(
                        "SELECT sql FROM sqlite_master WHERE name='v2_app_guard_words_update'",
                      )
                      .single['sql']
                  as String;
          target.execute('DROP TRIGGER v2_app_guard_words_update');
        }
        target.execute(sql);
        if (guard != null) target.execute(guard);
      });
      await expectLater(
        resumeLexiconShadowAdoptionV2(job.directory),
        throwsA(anything),
      );
    });
  }

  test(
    'owner contention refuses adoption and leaves original intact',
    () async {
      final job = await create();
      final owner = PracticeWriterOwnership.acquire(
        p.join(job.directory, 'application.sqlite'),
      );
      try {
        await expectLater(
          resumeLexiconShadowAdoptionV2(job.directory),
          throwsA(anything),
        );
      } finally {
        owner.close();
      }
      expect(
        (await resumeLexiconShadowAdoptionV2(job.directory)).adoptedWords,
        2,
      );
    },
  );

  test('frozen input corruption prevents resume', () async {
    final job = await create();
    final input = sqlite3.open(p.join(job.directory, 'input.sqlite'));
    input.execute("UPDATE notes SET content='corrupted'");
    input.dispose();
    await expectLater(
      resumeLexiconShadowAdoptionV2(job.directory),
      throwsStateError,
    );
  });

  test(
    'original stage and package can go offline after adoption preparation',
    () async {
      final job = await create();
      await Directory(staged.directory).rename('${staged.directory}-offline');
      await fixture.root.rename('${fixture.root.path}-offline');
      expect(
        (await resumeLexiconShadowAdoptionV2(job.directory)).adoptedWords,
        2,
      );
    },
  );

  test('source drift after committed book prevents ready marker', () async {
    final job = await create();
    await expectLater(
      adoptLexiconShadowReferencesV2(
        job.directory,
        onBook: (_) async {
          db.execute("UPDATE notes SET content='later'");
        },
      ),
      throwsStateError,
    );
    inspect(
      job.directory,
      (target) => expect(
        target
            .select('SELECT phase FROM v2_shadow_adoption_meta')
            .single['phase'],
        'adopting',
      ),
    );
  });

  test('legacy trigger side effects roll back before book commit', () async {
    db.execute(
      "CREATE TRIGGER legacy_side_effect AFTER UPDATE ON words BEGIN UPDATE notes SET content='side-effect'; END",
    );
    await stage();
    final job = await create();
    await expectLater(
      resumeLexiconShadowAdoptionV2(job.directory),
      throwsStateError,
    );
    inspect(job.directory, (target) {
      expect(
        target.select('SELECT content FROM notes').single['content'],
        'unchanged',
      );
      expect(target.select('SELECT * FROM v2_app_word_refs'), isEmpty);
      expect(target.select('SELECT * FROM v2_active_content'), isEmpty);
      expect(
        target.select('SELECT count(*) AS n FROM word_fields').single['n'],
        3,
      );
    });
  });

  test(
    'event order damage is rejected even when payloads stay unchanged',
    () async {
      final job = await create();
      await checkpoint(job.directory);
      inspect(job.directory, (target) {
        target.execute('UPDATE v2_mutations SET sequence=99 WHERE sequence=1');
        target.execute('UPDATE v2_mutations SET sequence=1 WHERE sequence=2');
        target.execute('UPDATE v2_mutations SET sequence=2 WHERE sequence=99');
      });
      await expectLater(
        resumeLexiconShadowAdoptionV2(job.directory),
        throwsStateError,
      );
    },
  );

  test('unfinished queue without recovery metadata blocks migration', () async {
    preparePracticeSessionLedger(db);
    db.execute(
      "INSERT INTO practice_sessions VALUES('orphan','old','[1]',1,0,0)",
    );
    await stage();
    await expectLater(create(), throwsStateError);
  });

  test(
    'migrated word accepts one durable answer under original local identity',
    () async {
      final job = await create();
      await resumeLexiconShadowAdoptionV2(job.directory);
      final runtime = await AppDatabaseService.openIsolated(
        p.join(job.directory, 'application.sqlite'),
      );
      final catalog = await LexiconApplicationCatalogV2.open(
        runtime,
        p.join(job.directory, 'content'),
      );
      final settings = SettingsService(runtime);
      final state = AppState(
        database: runtime,
        settings: settings,
        playback: TrackingPlaybackService(),
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(runtime, settings: settings),
      );
      try {
        final word = (await catalog.hydrate(
          runtime.getWordsLite(book).singleWhere((w) => w.id == ids.first),
          fieldLabel: (key) => key,
        ))!;
        final submission = PracticeSessionSubmission(
          question: const PracticeQuestionIdentity(
            sessionId: 'after-shadow',
            index: 0,
          ),
          entry: word,
          remembered: true,
          createdAt: DateTime.now(),
        );
        for (var i = 0; i < 2; i++) {
          await state.commitPracticeSessionAnswer(
            submission: submission,
            title: 'migrated',
            words: [word],
          );
        }
        final target = runtime.isolatedConnection;
        expect(
          target
              .select('SELECT count(*) AS n FROM practice_answer_receipts')
              .single['n'],
          1,
        );
        expect(
          target
              .select('SELECT word_id FROM word_memory_events')
              .single['word_id'],
          ids.first,
        );
        expect(
          target.select('SELECT times_played FROM progress WHERE word_id=?', [
            ids.first,
          ]).single['times_played'],
          1,
        );
        expect(
          target.select(
            'SELECT local_id FROM v2_study_items WHERE study_id=?',
            [word.entryUid],
          ).single['local_id'],
          ids.first,
        );
        expect(target.select('PRAGMA foreign_key_check'), isEmpty);
      } finally {
        await state.closePracticePersistence();
        state.dispose();
        await catalog.close();
        runtime.dispose();
      }
    },
  );
}
