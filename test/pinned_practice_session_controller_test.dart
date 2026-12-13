import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_practice_content_snapshot_v2.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_pinned_recovery_checkpoint.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/learning/pinned_practice_session_controller.dart';

void main() {
  final view = PracticeSessionPreferences.defaults.toJsonMap();
  late PracticeRecoveryContext context;
  late PracticePinnedRecoveryCheckpoint stored;
  late PinnedPracticeSessionController controller;
  final reads = <(int, int)>[];
  var writes = 0;
  Future<List<WordEntry>> Function(int, int)? loader;
  Future<PracticePinnedRecoveryCheckpoint> Function(PracticeSessionSubmission)?
  writer;
  WordEntry word(int position) => WordEntry(
    id: 1,
    wordbookId: 3,
    entryUid: 'study',
    word: 'word$position',
    fields: const [],
    sourcePayloadJson: jsonEncode({
      'schema': 'lexicon.ref.v2',
      'entry_id': 'entry',
      'study_id': 'study',
      'book_id': 'book',
      'book_item_id': 'item',
      'revision': 'revision',
      'package_id': 'package',
      'gloss_language': 'zh',
      'overlay_revision': null,
    }),
  );
  PracticePinnedRecoveryCheckpoint checkpoint(int cursor, {String? status}) =>
      PracticePinnedRecoveryCheckpoint(
        definition: context.definition,
        view: view,
        status:
            status ??
            (cursor == context.contentSnapshot!.length
                ? 'completed'
                : 'active'),
        cursor: cursor,
        remembered: cursor,
      );
  PracticeSessionSubmission answer() => PracticeSessionSubmission(
    question: controller.question!,
    entry: controller.currentWord!,
    remembered: true,
    createdAt: DateTime(2026, 11, 12),
    recoveryView: view,
    contentSnapshotId: context.contentSnapshot!.id,
  );
  setUp(() {
    context = PracticeRecoveryContext.pinned(
      sessionId: 'session',
      title: 'Pinned',
      shuffled: false,
      contentSnapshot: const LexiconPracticeContentSnapshotV2(
        '11111111-1111-4111-8111-111111111111',
        3,
        50000,
      ),
    );
    stored = checkpoint(0);
    reads.clear();
    writes = 0;
    loader = null;
    writer = null;
    controller = PinnedPracticeSessionController(
      checkpoint: stored,
      readPage: (id, {required offset, required limit}) async {
        expect(id, context.contentSnapshot!.id);
        reads.add((offset, limit));
        return loader == null
            ? List.generate(limit, (i) => word(offset + i))
            : await loader!(offset, limit);
      },
      commit: (input) async {
        if (writer != null) return writer!(input);
        writes++;
        stored = checkpoint(input.questionIndex + 1);
        return stored;
      },
      refresh: () async => stored,
      setStatus: (status) async {
        stored = checkpoint(stored.cursor, status: status);
        return stored;
      },
      saveView: (cursor, value) async {
        expect(cursor, stored.cursor);
        return stored;
      },
    );
  });
  tearDown(() async => controller.close());

  test(
    '50k session reads only its window and keeps repeated identities by position',
    () async {
      await controller.prepare();
      expect(reads, [(0, 8)]);
      expect(controller.cachedEntryCount, 8);
      for (var i = 0; i < 10; i++) {
        expect(controller.question!.index, i);
        expect(controller.currentWord!.word, 'word$i');
        await controller.submit(answer());
        expect(controller.cachedEntryCount, lessThanOrEqualTo(8));
      }
      expect(reads, [(0, 8), (8, 8)]);
      expect(writes, 10);
      expect(controller.checkpoint.cursor, 10);
      expect(controller.pendingSubmission, isNull);
    },
  );

  test(
    'page byte budget lowers only that read; corruption is not retried',
    () async {
      loader = (offset, limit) async {
        if (limit > 1) throw const PracticeContentPageLimitException();
        return [word(offset)];
      };
      await controller.prepare();
      expect(reads, [(0, 8), (0, 4), (0, 2), (0, 1)]);
      expect(controller.cachedEntryCount, 1);
      loader = (offset, limit) async =>
          throw const FormatException('corrupt content');
      await expectLater(controller.submit(answer()), throwsFormatException);
      expect(reads.last, (1, 8));
      expect(reads.length, 5);
      expect(controller.checkpoint.cursor, 1);
      expect(controller.pendingSubmission, isNull);
      expect(writes, 1);
      expect(controller.phase, PinnedPracticePhase.failed);
      loader = (offset, limit) async =>
          List.generate(limit, (i) => word(offset + i));
      await controller.prepare();
      expect(controller.currentWord!.word, 'word1');
      expect(writes, 1);
    },
  );

  test(
    'lost acknowledgement retains identical submission and rejects changed intent',
    () async {
      await controller.prepare();
      final input = answer();
      var attempts = 0;
      writer = (candidate) async {
        expect(identical(candidate, input), true);
        attempts++;
        if (attempts == 1) {
          writes++;
          stored = checkpoint(1);
          throw StateError('ack lost');
        }
        return stored;
      };
      await expectLater(controller.submit(input), throwsStateError);
      expect(controller.checkpoint.cursor, 0);
      expect(controller.pendingSubmission, same(input));
      await expectLater(controller.submit(answer()), throwsStateError);
      await expectLater(controller.refresh(), throwsStateError);
      expect(controller.pendingSubmission, same(input));
      await controller.retrySubmission();
      expect(controller.checkpoint.cursor, 1);
      expect(writes, 1);
      expect(attempts, 2);
    },
  );

  test(
    'single entry byte failure stays retryable without changing progress',
    () async {
      loader = (offset, limit) async =>
          throw const PracticeContentPageLimitException();
      await expectLater(
        controller.prepare(),
        throwsA(isA<PracticeContentPageLimitException>()),
      );
      expect(reads.last, (0, 1));
      expect(controller.checkpoint.cursor, 0);
      expect(controller.cachedEntryCount, 0);
      expect(writes, 0);
    },
  );

  test(
    'pause resume refresh and completion need no historical content arrays',
    () async {
      await controller.pause();
      expect(controller.phase, PinnedPracticePhase.paused);
      expect(reads, isEmpty);
      await controller.resume();
      expect(controller.phase, PinnedPracticePhase.ready);
      stored = checkpoint(49999);
      loader = (offset, limit) async => [word(offset)];
      await controller.refresh();
      expect(controller.question!.index, 49999);
      await controller.submit(answer());
      expect(controller.phase, PinnedPracticePhase.completed);
      expect(controller.cachedEntryCount, 0);
      expect(controller.question, isNull);
      expect(reads, [(0, 8), (49999, 8)]);
    },
  );

  test(
    'close waits for an accepted write without publishing late progress',
    () async {
      await controller.prepare();
      final gate = Completer<PracticePinnedRecoveryCheckpoint>();
      writer = (input) {
        writes++;
        return gate.future;
      };
      final submission = controller.submit(answer());
      var notifications = 0;
      controller.addListener(() => notifications++);
      final closing = controller.close();
      gate.complete(checkpoint(1));
      await submission;
      await closing;
      expect(writes, 1);
      expect(notifications, 0);
      expect(controller.phase, PinnedPracticePhase.closed);
      expect(controller.cachedEntryCount, 0);
      expect(controller.pendingSubmission, isNull);
    },
  );

  test('close drains a live read and ignores its late content', () async {
    final gate = Completer<List<WordEntry>>();
    loader = (offset, limit) => gate.future;
    final preparation = controller.prepare();
    await expectLater(controller.prepare(), throwsStateError);
    var closed = false;
    final closing = controller.close().then((_) {
      closed = true;
    });
    await Future<void>.delayed(Duration.zero);
    expect(closed, false);
    gate.complete(List.generate(8, word));
    await preparation;
    await closing;
    expect(controller.phase, PinnedPracticePhase.closed);
    expect(controller.cachedEntryCount, 0);
    await expectLater(controller.prepare(), throwsStateError);
  });

  test(
    'incomplete windows and regressing checkpoints do not replace current state',
    () async {
      loader = (offset, limit) async => [];
      await expectLater(controller.prepare(), throwsStateError);
      loader = null;
      await controller.prepare();
      await controller.submit(answer());
      stored = checkpoint(0);
      await expectLater(controller.refresh(), throwsStateError);
      expect(controller.checkpoint.cursor, 1);
      expect(controller.currentWord!.word, 'word1');
    },
  );
}
