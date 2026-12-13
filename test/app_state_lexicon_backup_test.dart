import 'dart:async';
import 'dart:io';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_backup_v2.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'test_support/app_state_test_doubles.dart';
import 'test_support/pinned_practice_ui_harness.dart';

class _BackupPlayback extends TrackingPlaybackService {
  bool failStop = false;
  @override
  Future<void> stop() async {
    if (failStop) throw StateError('injected stop failure');
    await super.stop();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PinnedPracticeUiHarness h;
  late _BackupPlayback playback;
  late Directory output;
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    playback = _BackupPlayback();
    h = PinnedPracticeUiHarness(
      playback: playback,
      enableRuntimeSelection: true,
    );
    await h.setUp();
    await h.state.init();
    output = await Directory(p.join(h.temp.path, 'output')).create();
  });
  tearDown(() async {
    playback.failStop = false;
    await h.tearDown();
  });

  test('backup waits for edit barrier and includes committed edit', () async {
    final draft = await h.state.loadLexiconEditDraft(h.words.first);
    final gate = Completer<void>();
    h.repository.editGate = gate;
    final edit = h.state.saveLexiconEditDraft(draft, [
      LexiconOverlayOp.set(['lemma'], 'saved before backup'),
    ], eventId: 'before-backup');
    var completed = false;
    final backup = h.state.backupLexiconApplication(output.path).then((value) {
      completed = true;
      return value;
    });
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(completed, false);
    gate.complete();
    await edit;
    final value = await backup;
    await verifyLexiconApplicationBackupV2(value.directory);
    final db = sqlite3.open(value.databasePath, mode: OpenMode.readOnly);
    expect(
      db.select('SELECT word FROM words WHERE id=?', [
        h.words.first.id,
      ]).single['word'],
      'saved before backup',
    );
    db.dispose();
    expect(h.state.busy, false);
  });

  test('closes real writer lease and backup includes durable answer', () async {
    final saved = await h.pin();
    final controller = await h.state.openPinnedPracticeSession(saved.sessionId);
    await controller.prepare();
    await controller.submit(
      PracticeSessionSubmission(
        question: controller.question!,
        entry: controller.currentWord!,
        remembered: true,
        createdAt: DateTime.now(),
        recoveryView: saved.view,
        contentSnapshotId: saved.contentSnapshot.id,
      ),
    );
    await controller.close();
    final value = await h.state.backupLexiconApplication(output.path);
    await verifyLexiconApplicationBackupV2(value.directory);
    expect(
      h.database.getWordMemoryProgress(h.words.first.id!)!.timesCorrect,
      1,
    );
    final restored = await h.state.previewLexiconApplicationRestore(
      value.directory,
    );
    expect(restored.words, 3);
  });

  test(
    'stop failure and safety failure leave selection unchanged and retryable',
    () async {
      playback.failStop = true;
      await expectLater(
        h.state.backupLexiconApplication(output.path),
        throwsStateError,
      );
      expect(await output.list().toList(), isEmpty);
      expect(h.state.busy, false);
      playback.failStop = false;
      final value = await h.state.backupLexiconApplication(output.path);
      final preview = await h.state.previewLexiconApplicationRestore(
        value.directory,
      );
      h.repository.failRestore = true;
      await expectLater(
        h.state.confirmLexiconApplicationRestore(preview, const Uuid().v4()),
        throwsStateError,
      );
      expect(h.state.lexiconRestartRequired, false);
      expect(h.repository.runtimeSelection!.current.generation, 1);
      expect(h.state.busy, false);
    },
  );

  test('strict pending flush failure prevents publishing any backup', () async {
    h.state.recordPracticeAnswer(entry: h.words.first, remembered: true);
    h.sql.execute(
      "CREATE TRIGGER fail_backup_flush BEFORE INSERT ON word_memory_events BEGIN SELECT RAISE(ABORT, 'injected'); END",
    );
    try {
      await expectLater(
        h.state.backupLexiconApplication(output.path),
        throwsA(isA<SqliteException>()),
      );
      expect(await output.list().toList(), isEmpty);
      expect(h.state.busy, false);
    } finally {
      h.sql.execute('DROP TRIGGER fail_backup_flush');
    }
    final value = await h.state.backupLexiconApplication(output.path);
    final db = sqlite3.open(value.databasePath, mode: OpenMode.readOnly);
    expect(db.select('SELECT * FROM word_memory_events'), hasLength(1));
    db.dispose();
  });

  test(
    'damaged current retained package blocks required safety backup and selection',
    () async {
      final value = await h.state.backupLexiconApplication(output.path);
      final preview = await h.state.previewLexiconApplicationRestore(
        value.directory,
      );
      final manifests = await Directory(h.catalog.installer.root)
          .list(recursive: true)
          .where((f) => p.basename(f.path) == 'manifest.json')
          .toList();
      await File(manifests.single.path).writeAsString('{}');
      await expectLater(
        h.state.confirmLexiconApplicationRestore(preview, const Uuid().v4()),
        throwsA(isA<Exception>()),
      );
      expect(h.repository.runtimeSelection!.current.generation, 1);
      expect(h.state.lexiconRestartRequired, false);
      expect(h.state.busy, false);
    },
  );

  test(
    'lost acknowledgement locks old session; replay does not duplicate selection or safety backup',
    () async {
      final value = await h.state.backupLexiconApplication(output.path);
      final preview = await h.state.previewLexiconApplicationRestore(
        value.directory,
      );
      final request = const Uuid().v4();
      h.repository.loseRestoreReply = true;
      await expectLater(
        h.state.confirmLexiconApplicationRestore(preview, request),
        throwsStateError,
      );
      expect(h.state.lexiconRestartRequired, true);
      expect(h.state.busy, true);
      final runtime = h.repository.runtimeSelection!;
      expect(runtime.current.generation, 2);
      expect(runtime.current.databasePath, isNot(h.database.dbPath));
      await h.state.confirmLexiconApplicationRestore(preview, request);
      expect(runtime.current.generation, 2);
      expect(
        (await Directory(
          runtime.safetyRoot,
        ).list().toList()).whereType<Directory>(),
        hasLength(1),
      );
      final calls = playback.playWordsCalls;
      await h.state.play();
      expect(playback.playWordsCalls, calls);
      await expectLater(
        h.state.backupLexiconApplication(output.path),
        throwsStateError,
      );
      await expectLater(
        h.state.capturePinnedPracticeContent(
          wordbookId: h.words.first.wordbookId,
          orderedIds: [h.words.first.id!],
        ),
        throwsStateError,
      );
      await expectLater(
        h.state.restoreDatabaseBackup(
          DatabaseBackupInfo(
            name: 'test',
            path: value.databasePath,
            reason: 'test',
            modifiedAt: DateTime.now(),
            sizeBytes: 0,
          ),
        ),
        throwsStateError,
      );
      // Shutdown can still drain and close persistence despite the UI lock.
      await h.state.closePracticePersistence();
    },
  );
}
