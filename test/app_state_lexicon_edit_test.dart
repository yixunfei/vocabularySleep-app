import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_edit_draft_v2.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'test_support/pinned_practice_ui_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PinnedPracticeUiHarness h;
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    h = PinnedPracticeUiHarness();
    await h.setUp();
    await h.state.init();
    await h.state.selectWordbook(
      h.database.getWordbooks().firstWhere(
        (b) => b.id == h.words.first.wordbookId,
      ),
    );
  });
  tearDown(() => h.tearDown());

  test(
    'lost edit reply still refreshes cached details and retry writes once',
    () async {
      final draft = await h.state.loadLexiconEditDraft(h.words.first);
      expect((await h.state.wordDetailsForEntry(h.words.first)).word, 'alpha');
      final ops = [
        ...draft.operations,
        LexiconOverlayOp.set(['lemma'], 'durable'),
      ];
      h.repository.loseEditReply = true;
      await expectLater(
        h.state.saveLexiconEditDraft(draft, ops, eventId: 'lost'),
        throwsStateError,
      );
      expect(h.state.words.first.word, 'durable');
      expect(
        (await h.state.wordDetailsForEntry(h.words.first)).word,
        'durable',
      );
      expect(
        await h.state.saveLexiconEditDraft(draft, ops, eventId: 'lost'),
        2,
      );
      expect(
        h.sql.select("SELECT * FROM v2_mutations WHERE event_id='lost'"),
        hasLength(1),
      );
    },
  );

  test(
    'draft retains complete canonical data and existing overlay operations',
    () async {
      final draft = await h.state.loadLexiconEditDraft(h.words.first);
      expect(draft.upstream.data, h.fixture.entries.single);
      expect(draft.current.lemma, 'alpha');
      expect(draft.overlayVersion, 1);
      expect(draft.operations, hasLength(2));
      expect(draft.conflicts, isEmpty);
      expect(() => draft.operations.clear(), throwsUnsupportedError);
      expect(() => draft.current.data['lemma'] = 'bad', throwsUnsupportedError);
      final ops = [
        ...draft.operations,
        LexiconOverlayOp.set(['lemma'], 'renamed'),
      ];
      expect(
        await h.state.saveLexiconEditDraft(draft, ops, eventId: 'rename'),
        2,
      );
      final after = await h.state.loadLexiconEditDraft(h.words.first);
      expect(after.current.lemma, 'renamed');
      expect(after.current.senses, draft.current.senses);
      for (final key in draft.current.data.keys.where(
        (key) => key != 'lemma',
      )) {
        expect(after.current.data[key], draft.current.data[key]);
      }
    },
  );

  test(
    'save refreshes loaded membership, selected summary and active search',
    () async {
      final draft = await h.state.loadLexiconEditDraft(h.words.first);
      await h.state.toggleTaskWord(h.words.first);
      final collections = (await h.state.practiceCollectionsAsync())!;
      final oldWords = h.state.words;
      await h.state.setSearchQuery('edited');
      expect(h.state.visibleWords, isEmpty);
      await h.state.saveLexiconEditDraft(draft, [
        ...draft.operations,
        LexiconOverlayOp.set(['lemma'], 'edited'),
      ], eventId: 'refresh');
      expect(identical(h.state.words, oldWords), isFalse);
      expect(h.state.words.first.word, 'edited');
      expect(h.state.visibleWords.map((w) => w.id), [h.words.first.id]);
      expect(collections.isSourceCurrent(), isFalse);
      expect(
        (await h.state.practiceCollectionsAsync())!.taskWords.single.id,
        h.words.first.id,
      );
    },
  );

  test(
    'stale draft rejects new edit but original event can be retried',
    () async {
      final original = await h.state.loadLexiconEditDraft(h.words.first);
      final first = [
        ...original.operations,
        LexiconOverlayOp.set(['lemma'], 'one'),
      ];
      expect(
        await h.state.saveLexiconEditDraft(original, first, eventId: 'one'),
        2,
      );
      final current = await h.state.loadLexiconEditDraft(h.words.first);
      await h.state.saveLexiconEditDraft(current, [
        ...current.operations,
        LexiconOverlayOp.set(['lemma'], 'two'),
      ], eventId: 'two');
      await expectLater(
        h.state.saveLexiconEditDraft(original, first, eventId: 'stale'),
        throwsStateError,
      );
      expect(
        await h.state.saveLexiconEditDraft(original, first, eventId: 'one'),
        3,
      );
      expect(h.state.words.first.word, 'two');
    },
  );
  test(
    'queued edits recheck version after the first writer releases',
    () async {
      final draft = await h.state.loadLexiconEditDraft(h.words.first);
      final gate = Completer<void>();
      h.repository.editGate = gate;
      final first = h.state.saveLexiconEditDraft(draft, [
        ...draft.operations,
        LexiconOverlayOp.set(['lemma'], 'first-writer'),
      ], eventId: 'queued-first');
      final second = h.state.saveLexiconEditDraft(draft, [
        ...draft.operations,
        LexiconOverlayOp.set(['lemma'], 'second-writer'),
      ], eventId: 'queued-second');
      final rejected = expectLater(second, throwsStateError);
      await Future<void>.delayed(Duration.zero);
      expect(h.repository.editRequests, ['queued-first']);
      gate.complete();
      expect(await first, 2);
      await rejected;
      expect(h.repository.editRequests, ['queued-first', 'queued-second']);
      expect(h.state.words.first.word, 'first-writer');
      expect(
        h.sql.select(
          "SELECT 1 FROM v2_mutations WHERE event_id='queued-second'",
        ),
        isEmpty,
      );
    },
  );

  test(
    'finishing an edit refreshes the new selection without switching back',
    () async {
      final original = h.state.selectedWordbook!;
      await h.state.createWordbook('Other selection');
      final other = h.state.selectedWordbook!;
      expect(other.id, isNot(original.id));
      await h.state.selectWordbook(original);
      final draft = await h.state.loadLexiconEditDraft(h.words.first);
      final gate = Completer<void>();
      h.repository.editGate = gate;
      final saving = h.state.saveLexiconEditDraft(draft, [
        ...draft.operations,
        LexiconOverlayOp.set(['lemma'], 'background-edit'),
      ], eventId: 'switch-during-edit');
      await Future<void>.delayed(Duration.zero);
      expect(h.repository.editRequests, ['switch-during-edit']);
      await h.state.selectWordbook(other);
      gate.complete();
      expect(await saving, 2);
      expect(h.state.selectedWordbook!.id, other.id);
      expect(h.state.words, isEmpty);
      expect(
        (await h.state.loadLexiconEditDraft(h.words.first)).current.lemma,
        'background-edit',
      );
    },
  );

  test(
    'conflict choices preserve missing versus null and unrelated values',
    () async {
      final draft = await h.state.loadLexiconEditDraft(h.words.first);
      final review = LexiconEditDraftV2(
        summary: draft.summary,
        upstream: draft.upstream,
        current: draft.current,
        overlayVersion: draft.overlayVersion,
        operations: draft.operations,
        conflicts: [
          LexiconOverlayConflict(
            ['lemma'],
            LexiconValueSlot(true, 'old'),
            LexiconValueSlot(true, 'source'),
            LexiconValueSlot(true, 'alpha'),
          ),
          LexiconOverlayConflict(
            ['extensions', 'source', 'nothing'],
            LexiconValueSlot(true, null),
            LexiconValueSlot(false, null),
            LexiconValueSlot(true, null),
          ),
          LexiconOverlayConflict(
            ['extensions', 'source', 'count'],
            LexiconValueSlot(true, 1),
            LexiconValueSlot(true, null),
            LexiconValueSlot(true, 0),
          ),
        ],
      );
      final resolved = review.resolveConflicts([false, true, true]);
      expect(resolved.lemma, 'alpha');
      final source = (resolved.data['extensions'] as Map)['source'] as Map;
      expect(source.containsKey('nothing'), isFalse);
      expect(source.containsKey('count'), isTrue);
      expect(source['count'], isNull);
      expect(source['enabled'], isFalse);
      expect(resolved.senses, draft.current.senses);
      expect(
        ((draft.current.data['extensions'] as Map)['source'] as Map)['count'],
        0,
      );
      expect(() => review.resolveConflicts([true]), throwsFormatException);
    },
  );

  test(
    'overlapping choices must agree rather than silently discard a selection',
    () async {
      final draft = await h.state.loadLexiconEditDraft(h.words.first);
      final user = (draft.current.data['extensions'] as Map)['source'] as Map;
      final review = LexiconEditDraftV2(
        summary: draft.summary,
        upstream: draft.upstream,
        current: draft.current,
        overlayVersion: draft.overlayVersion,
        operations: draft.operations,
        conflicts: [
          LexiconOverlayConflict(
            ['extensions', 'source'],
            LexiconValueSlot(true, user),
            LexiconValueSlot(true, {...user, 'enabled': true}),
            LexiconValueSlot(true, user),
          ),
          LexiconOverlayConflict(
            ['extensions', 'source', 'enabled'],
            LexiconValueSlot(true, false),
            LexiconValueSlot(true, true),
            LexiconValueSlot(true, false),
          ),
        ],
      );
      expect(
        () => review.resolveConflicts([true, false]),
        throwsFormatException,
      );
      final resolved = review.resolveConflicts([true, true]);
      expect(
        ((resolved.data['extensions'] as Map)['source'] as Map)['enabled'],
        isTrue,
      );
    },
  );
}
