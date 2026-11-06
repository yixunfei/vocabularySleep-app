import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/repositories/wordbook_repository.dart';
import 'package:vocabulary_sleep_app/src/services/learning/special_collection_worker.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'test_support/app_state_test_doubles.dart';
import 'test_support/practice_recovery_harness.dart';

class _PendingRead {
  _PendingRead(this.result);
  final SpecialCollectionKeys result;
  final completion = Completer<SpecialCollectionKeys>();
  void finish() => completion.complete(result);
}

class _Repository extends DatabaseWordbookRepository {
  _Repository(super.database);
  bool hold = false;
  final pending = <_PendingRead>[];
  int versionReads = 0;
  @override
  Object get specialCollectionReadVersion {
    versionReads++;
    return super.specialCollectionReadVersion;
  }

  @override
  Future<SpecialCollectionKeys> readSpecialCollectionKeys({
    required int? favoriteBookId,
    required int? taskBookId,
  }) async {
    final result = await super.readSpecialCollectionKeys(
      favoriteBookId: favoriteBookId,
      taskBookId: taskBookId,
    );
    if (!hold) return result;
    // Exercise obsolete prepared bytes even when this fixture has few members.
    final read = _PendingRead(
      SpecialCollectionKeys.prepared(
        favorites: result.favorites,
        tasks: result.tasks,
      ),
    );
    pending.add(read);
    return read.completion.future;
  }
}

class _Harness extends PracticeRecoveryHarness {
  late _Repository repository;
  @override
  RecoveryUiState createState() {
    repository = _Repository(database);
    final settings = SettingsService(database);
    return RecoveryUiState(
      database: database,
      settings: settings,
      wordbookRepository: repository,
      playback: TrackingPlaybackService(),
      ambient: StubAmbientService(),
      asr: StubAsrService(),
      focusService: StubFocusService(database, settings: settings),
    );
  }
}

Future<void> _until(bool Function() condition) async {
  for (var i = 0; i < 2000; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  fail('Expected controlled restore checkpoint');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Harness h;
  setUp(() async {
    h = _Harness();
    await h.setUp();
    await h.state.init();
    await h.state.toggleFavorite(h.words.first);
    h.repository.hold = true;
  });
  tearDown(() => h.tearDown());

  test('same connection mutation invalidates successful snapshot', () async {
    final refreshing = h.state.clearTaskWordbook();
    await _until(() => h.repository.pending.length == 1);
    final book = h.database.getWordbooks().singleWhere(
      (b) => b.path == 'builtin:favorites',
    );
    h.database.upsertWord(
      book.id,
      const WordEntryPayload(
        word: 'new member',
        entryUid: 'new-member',
        fields: [],
      ),
    );
    h.repository.pending[0].finish();
    await _until(() => h.repository.pending.length == 2);
    h.repository.pending[1].finish();
    await refreshing;
    expect(h.state.favorites, contains('entry:new-member'));
  });

  test(
    'clear waits for accepted task submission before starting scan',
    () async {
      h.sql.execute('BEGIN IMMEDIATE');
      final committed = h.state.commitPracticeSessionAnswer(
        submission: PracticeSessionSubmission(
          question: const PracticeQuestionIdentity(
            sessionId: 'restore-barrier',
            index: 0,
          ),
          entry: h.words.first,
          remembered: false,
          addToTask: true,
          createdAt: DateTime.now(),
        ),
        title: 'Restore barrier',
        words: h.words,
      );
      final cleared = h.state.clearTaskWordbook();
      try {
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(h.repository.pending, isEmpty);
      } finally {
        h.sql.execute('COMMIT');
      }
      await committed;
      await _until(() => h.repository.pending.length == 1);
      h.repository.pending[0].finish();
      await cleared;
      expect(h.state.taskWords, isEmpty);
      expect(h.sql.select('SELECT * FROM practice_task_outbox'), isEmpty);
      expect(h.state.practiceTodayReviewed, 1);
    },
  );

  test(
    'overlapping clear requests coalesce and wait for latest snapshot',
    () async {
      var firstDone = false, secondDone = false;
      final first = h.state.clearTaskWordbook().then((_) => firstDone = true);
      await _until(() => h.repository.pending.length == 1);
      final second = h.state.clearTaskWordbook().then((_) => secondDone = true);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(h.repository.pending, hasLength(1));
      h.repository.pending[0].finish();
      await _until(() => h.repository.pending.length == 2);
      expect(firstDone || secondDone, isFalse);
      h.repository.pending[1].finish();
      await Future.wait([first, second]);
      expect(h.state.favorites, {h.words.first.collectionReferenceKey});
      expect(h.state.taskWords, isEmpty);
      // Returned worker sets must not leak their immutability into public state.
      h.state.favorites.add('mutable');
      expect(h.state.favorites, contains('mutable'));
    },
  );

  test(
    'in-place collection mutation rejects old result before fresh read',
    () async {
      final refreshing = h.state.clearTaskWordbook();
      await _until(() => h.repository.pending.length == 1);
      h.state.favorites.add('changed while reading');
      h.repository.pending[0].finish();
      await _until(() => h.repository.pending.length == 2);
      expect(h.state.favorites, contains('changed while reading'));
      h.repository.pending[1].finish();
      await refreshing;
      expect(h.state.favorites, {h.words.first.collectionReferenceKey});
    },
  );

  test(
    'external database write invalidates obsolete error and reloads',
    () async {
      final refreshing = h.state.clearTaskWordbook();
      await _until(() => h.repository.pending.length == 1);
      h.sql.execute(
        "UPDATE words SET entry_uid='external-new' WHERE wordbook_id IN "
        "(SELECT id FROM wordbooks WHERE path='builtin:favorites')",
      );
      h.repository.pending[0].completion.completeError(StateError('obsolete'));
      await _until(() => h.repository.pending.length == 2);
      h.repository.pending[1].finish();
      await refreshing;
      expect(h.state.favorites, {'entry:external-new'});
      expect(SettingsService(h.database).loadStringSet('favorites'), {
        'entry:external-new',
      });
      expect(h.state.error, isNot(contains('obsolete')));
    },
  );

  test(
    'current failure keeps both sets and subsequent request can retry',
    () async {
      final favorites = Set.of(h.state.favorites);
      final refreshing = h.state.clearTaskWordbook();
      await _until(() => h.repository.pending.length == 1);
      h.repository.pending[0].completion.completeError(
        StateError('current-read-failed'),
      );
      await refreshing;
      expect(h.state.favorites, favorites);
      expect(h.state.error, contains('current-read-failed'));
      final retry = h.state.clearTaskWordbook();
      await _until(() => h.repository.pending.length == 2);
      h.repository.pending[1].finish();
      await retry;
      expect(h.state.favorites, favorites);
    },
  );

  test(
    'obsolete prepared success cannot overwrite a newer saved setting',
    () async {
      final refreshing = h.state.clearTaskWordbook();
      await _until(() => h.repository.pending.length == 1);
      h.sql.execute(
        "UPDATE words SET entry_uid='saved-new' WHERE wordbook_id IN "
        "(SELECT id FROM wordbooks WHERE path='builtin:favorites')",
      );
      h.sql.execute('UPDATE settings SET value=? WHERE key=?', [
        '["entry:saved-new"]',
        'favorites',
      ]);
      h.repository.pending[0].finish();
      await _until(() => h.repository.pending.length == 2);
      expect(SettingsService(h.database).loadStringSet('favorites'), {
        'entry:saved-new',
      });
      h.repository.pending[1].finish();
      await refreshing;
      expect(h.state.favorites, {'entry:saved-new'});
    },
  );

  test('dispose during read never checks closed DB or reloads books', () async {
    final refreshing = h.state.clearTaskWordbook();
    await _until(() => h.repository.pending.length == 1);
    h.state.dispose();
    final versionReads = h.repository.versionReads;
    h.repository.pending[0].completion.completeError(
      StateError('disposed-read'),
    );
    await refreshing;
    expect(h.repository.versionReads, versionReads);
  });

  test(
    'reset during an older refresh cannot restore deleted memberships',
    () async {
      final refreshing = h.state.clearTaskWordbook();
      await _until(() => h.repository.pending.length == 1);
      final reset = h.state.resetUserData();
      await _until(() => h.state.favorites.isEmpty);
      h.repository.pending[0].finish();
      await _until(() => h.repository.pending.length == 2);
      h.repository.hold = false;
      h.repository.pending[1].finish();
      expect(await reset, isTrue);
      await refreshing;
      expect(h.state.favorites, isEmpty);
      expect(h.state.taskWords, isEmpty);
    },
  );
}
