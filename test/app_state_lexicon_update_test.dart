import 'dart:async';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_book_update_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';

import 'support/lexicon_package_fixture.dart';
import 'support/lexicon_update_fixture.dart';
import 'test_support/app_state_test_doubles.dart';
import 'test_support/pinned_practice_ui_harness.dart';

class _UpdatePlayback extends TrackingPlaybackService {
  bool failStop = false;
  int stops = 0;
  @override
  Future<void> stop() async {
    stops++;
    if (failStop) throw StateError('injected stop failure');
    await super.stop();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PinnedPracticeUiHarness h;
  late _UpdatePlayback playback;
  int book() => h.words.first.wordbookId;
  Future<void> until(bool Function() ready) async {
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    while (!ready()) {
      if (DateTime.now().isAfter(deadline)) {
        throw StateError('test gate timed out');
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  Future<LexiconPackageFixture> version(String name, List<int> members) =>
      createLexiconUpdateFixture(
        p.join(h.temp.path, name),
        h.fixture,
        members,
        lemma: name,
      );
  Future<LexiconBookUpdateV2> update(
    LexiconPackageFixture source, {
    int generation = 1,
    String? request,
  }) => h.state.updateLexiconBook(
    source.root.path,
    wordbookId: book(),
    expectedGeneration: generation,
    requestId: request ?? const Uuid().v4(),
  );
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    playback = _UpdatePlayback();
    h = PinnedPracticeUiHarness(playback: playback);
    await h.setUp();
    await h.state.init();
    await h.state.selectWordbook(
      h.database.getWordbooks().firstWhere((b) => b.id == book()),
    );
  });
  tearDown(() async {
    playback.failStop = false;
    await h.tearDown();
  });

  test(
    'real update refreshes identities, detail cache and current anchor; missing anchor falls back',
    () async {
      expect(h.state.lexiconBookGeneration(book()), 1);
      expect(
        h.state.lexiconBookGeneration(
          h.database.getSpecialWordbook('favorites')!.id,
        ),
        isNull,
      );
      final details = await h.state.wordDetailsForEntry(h.words.first);
      expect(details.word, 'alpha');
      final oldScope = (await h.state.practiceCollectionsAsync())!;
      final result = await update(await version('new source', [3, 4, 1]));
      expect(result.added, 1);
      expect(h.state.lexiconBookGeneration(book()), 2);
      expect(h.state.words.map((w) => w.word), [
        'gamma',
        'new source',
        'alpha',
      ]);
      expect(h.state.currentWord!.id, h.words.first.id);
      expect(h.state.currentWordIndex, 2);
      expect(oldScope.isSourceCurrent(), false);
      final after = await h.state.wordDetailsForEntry(h.words.first);
      expect(identical(after, details), false);
      expect(
        (await h.state.loadLexiconEditDraft(h.words.first)).conflicts,
        hasLength(2),
      );
      await update(await version('third source', [2, 4]), generation: 2);
      expect(h.state.words, hasLength(2));
      expect(h.state.currentWord!.id, h.words[1].id);
      expect(h.state.busy, false);
      expect(h.state.lexiconBookUpdateActive, false);
    },
  );

  test(
    'lost reply refreshes committed state and old receipt preserves the latest version',
    () async {
      final source = await version('two', [1, 4]);
      final request = const Uuid().v4();
      h.repository.loseUpdateReply = true;
      await expectLater(update(source, request: request), throwsStateError);
      expect(h.state.words.map((w) => w.word), ['alpha', 'two']);
      expect(h.state.lexiconBookGeneration(book()), 2);
      await update(await version('three', [3, 5]), generation: 2);
      final replay = await update(source, request: request);
      expect(replay.alreadyApplied, true);
      expect(replay.generation, 2);
      expect(h.state.lexiconBookGeneration(book()), 3);
      expect(h.state.words.map((w) => w.word), ['gamma', 'three']);
      expect(h.sql.select('SELECT * FROM v2_app_updates'), hasLength(2));
    },
  );

  test(
    'queued stale edit and frozen capture wait for update then recheck content and membership',
    () async {
      final source = await version('two', [1, 4]);
      final draft = await h.state.loadLexiconEditDraft(h.words.first);
      final gate = Completer<void>();
      h.repository.updateGate = gate;
      final pending = update(source);
      await until(() => h.repository.updateRequests.isNotEmpty);
      expect(h.state.busy, true);
      expect(h.state.words, isEmpty);
      await h.state.setSearchQuery('gift');
      expect(h.state.visibleWords, isEmpty);
      expect(h.state.visibleWordCount, 0);
      expect(h.state.getVisibleWordsPage(limit: 60), isEmpty);
      expect(h.state.currentWord, isNull);
      await h.state.setSearchQuery('two');
      final stale = expectLater(
        h.state.saveLexiconEditDraft(draft, [
          LexiconOverlayOp.set(['lemma'], 'stale'),
        ], eventId: 'stale-after-update'),
        throwsStateError,
      );
      final ids = [h.words[1].id!];
      final capture = expectLater(
        h.state.capturePinnedPracticeContent(
          wordbookId: book(),
          orderedIds: ids,
        ),
        throwsStateError,
      );
      ids[0] = h.words.first.id!;
      await Future<void>.delayed(Duration.zero);
      expect(h.repository.editRequests, isEmpty);
      expect(h.repository.captureRequests, isEmpty);
      gate.complete();
      await pending;
      await stale;
      await capture;
      expect(h.repository.captureRequests.single.$2, [h.words[1].id]);
      expect(h.state.words.map((w) => w.word), ['alpha', 'two']);
    },
  );

  test(
    'edit committed first is included in the queued version update',
    () async {
      final source = await version('two', [1, 4]);
      final draft = await h.state.loadLexiconEditDraft(h.words.first);
      final gate = Completer<void>();
      h.repository.editGate = gate;
      final editing = h.state.saveLexiconEditDraft(draft, [
        LexiconOverlayOp.set(['lemma'], 'latest personal'),
      ], eventId: 'edit-before-update');
      final pending = update(source);
      await Future<void>.delayed(Duration.zero);
      expect(h.repository.updateRequests, isEmpty);
      gate.complete();
      await editing;
      await pending;
      expect(h.state.words.first.word, 'latest personal');
      expect(
        (await h.state.loadLexiconEditDraft(h.words.first)).overlayVersion,
        2,
      );
    },
  );

  test(
    'old pinned answer queues behind update and still commits against the original content',
    () async {
      final saved = await h.pin(ids: [h.words[1].id!]);
      final controller = await h.state.openPinnedPracticeSession(
        saved.sessionId,
      );
      try {
        await controller.prepare();
        final answer = PracticeSessionSubmission(
          question: controller.question!,
          entry: controller.currentWord!,
          remembered: true,
          createdAt: DateTime.now(),
          recoveryView: saved.view,
          contentSnapshotId: saved.contentSnapshot.id,
        );
        final gate = Completer<void>();
        h.repository.updateGate = gate;
        final pending = update(await version('two', [1, 4]));
        await until(() => h.repository.updateRequests.isNotEmpty);
        final submitted = controller.submit(answer);
        await Future<void>.delayed(Duration.zero);
        expect(controller.checkpoint.cursor, 0);
        gate.complete();
        await pending;
        await submitted;
        expect(controller.checkpoint.cursor, 1);
        expect(
          h.database.getWordMemoryProgress(h.words[1].id!)!.timesCorrect,
          1,
        );
        expect(
          (await h.repository.readPracticeContent(
            saved.contentSnapshot.id,
            offset: 0,
            limit: 1,
          )).single.word,
          'beta',
        );
      } finally {
        await controller.close();
      }
    },
  );

  test(
    'selection during update is retained and old playback cannot restart',
    () async {
      final original = h.state.selectedWordbook!;
      await h.state.createWordbook('Other');
      final other = h.state.selectedWordbook!;
      expect(h.state.lexiconBookGeneration(other.id), isNull);
      await h.state.selectWordbook(original);
      await h.state.preparePlay();
      expect(playback.isPrepared, true);
      final gate = Completer<void>();
      h.repository.updateGate = gate;
      final pending = update(await version('two', [1, 4]));
      await until(() => h.repository.updateRequests.isNotEmpty);
      expect(playback.isPrepared, false);
      final plays = playback.playWordsCalls,
          prepares = playback.prepareCalls,
          previews = playback.speakTextCalls;
      await h.state.play();
      await h.state.preparePlay();
      await h.state.startPreparedPlay();
      await h.state.previewPronunciation('word');
      expect(playback.playWordsCalls, plays);
      expect(playback.prepareCalls, prepares);
      expect(playback.speakTextCalls, previews);
      await h.state.selectWordbook(other);
      expect(h.state.selectedWordbook!.id, other.id);
      gate.complete();
      await pending;
      expect(h.state.selectedWordbook!.id, other.id);
      expect(h.state.words, isEmpty);
      expect(h.state.busy, false);
    },
  );

  test(
    'failed playback stop leaves source intact and state can retry',
    () async {
      final source = await version('two', [1, 4]);
      playback.failStop = true;
      await expectLater(update(source), throwsStateError);
      expect(h.repository.updateRequests, isEmpty);
      expect(h.state.lexiconBookGeneration(book()), 1);
      expect(h.state.words, hasLength(3));
      expect(h.state.busy, false);
      playback.failStop = false;
      expect((await update(source)).generation, 2);
    },
  );

  test(
    'large update refreshes background search without retaining removed IDs',
    () async {
      await h.state.setSearchQuery('match');
      expect(h.state.visibleWords, isEmpty);
      await update(await version('match', List.generate(1502, (i) => i + 1)));
      expect(h.state.words, hasLength(1502));
      expect(h.state.visibleWords, hasLength(1499));
      expect(h.state.visibleWords.first.word, 'match');
      expect(h.state.selectedWordbook!.wordCount, 1502);
    },
  );

  test(
    'selection during delayed refresh cannot publish the old book over a new selection',
    () async {
      final original = h.state.selectedWordbook!;
      await h.state.createWordbook('Other');
      final other = h.state.selectedWordbook!;
      await h.state.selectWordbook(original);
      final source = await version('many', List.generate(1502, (i) => i + 1));
      final gate = Completer<void>();
      h.repository.loadGate = gate;
      final pending = update(source);
      await until(() => h.repository.loadRequests.isNotEmpty);
      await h.state.selectWordbook(other);
      gate.complete();
      await pending;
      expect(h.state.selectedWordbook!.id, other.id);
      expect(h.state.words, isEmpty);
      expect(h.state.busy, false);
    },
  );
}
