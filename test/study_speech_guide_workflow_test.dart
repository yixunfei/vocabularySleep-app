import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/models/play_config.dart';
import 'package:vocabulary_sleep_app/src/models/reading_draft.dart';
import 'package:vocabulary_sleep_app/src/models/reading_material.dart';
import 'package:vocabulary_sleep_app/src/models/study_sense_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/playback_service.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/follow_along_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/play_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_library_page.dart';

import 'test_support/app_state_test_doubles.dart';
import 'test_support/practice_recovery_harness.dart';

const _captured = 'At the bank, wait here.';
const _next = 'The ferry has arrived.';
const _phrasing = 'At the bank, / wait here.';
const _audioUnavailable =
    'Pronunciation audio is unavailable. You can practise with the text.';
const _paragraphAudioUnavailable =
    'Audio is unavailable for this paragraph. You can continue reading the text.';

class _LivePlayback extends TrackingPlaybackService {
  final operations = <String>[];
  List<WordEntry> scope = const [];
  WordChangeCallback? _changeWord;
  Completer<void>? _end;
  Completer<void>? previewGate;

  void advance(int index) => _changeWord?.call(index, scope[index]);

  @override
  Future<void> playWords({
    required List<WordEntry> words,
    required int startIndex,
    required PlayConfig config,
    WordResolveCallback? resolveWord,
    WordChangeCallback? onWordChanged,
    UnitChangeCallback? onUnitChanged,
    void Function()? onFinished,
  }) async {
    final end = _end = Completer<void>();
    scope = List.of(words);
    _changeWord = onWordChanged;
    advance(startIndex);
    await end.future;
    onFinished?.call();
  }

  @override
  Future<void> pause() async => operations.add('pause');

  @override
  Future<void> resume() async => operations.add('resume');

  @override
  Future<void> stop() async {
    operations.add('stop');
    _end?.complete();
    _end = null;
    _changeWord = null;
    await super.stop();
  }

  @override
  Future<void> speakText(
    String text,
    PlayConfig config, {
    bool requireLocalLanguage = false,
    bool Function()? shouldStartLocal,
  }) async {
    operations.add(text);
    await previewGate?.future;
    if (shouldStartLocal?.call() == false) return;
    await super.speakText(
      text,
      config,
      requireLocalLanguage: requireLocalLanguage,
      shouldStartLocal: shouldStartLocal,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PracticeRecoveryHarness h;
  late _LivePlayback playback;
  setUpAll(AppI18nCatalog.loadFromAssets);
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    playback = _LivePlayback();
    h = PracticeRecoveryHarness(playbackOverride: playback);
    await h.setUp();
    await h.database.importWordbook(
      sourcePath: 'custom:speech-guide',
      name: 'Phrase practice',
      entries: const [
        WordEntryPayload(
          word: _captured,
          primaryGloss: 'Wait beside the river.',
          fields: [
            WordFieldItem(
              key: 'pronunciations',
              label: 'IPA',
              value: ['ˈweɪt'],
            ),
          ],
        ),
        WordEntryPayload(
          word: _next,
          primaryGloss: 'The boat is here.',
          fields: [],
        ),
      ],
    );
    SettingsService(h.database).saveWeatherEnabled(false);
    await h.state.init();
    h.state.setUiLanguage('en');
    final book = h.state.wordbooks.singleWhere(
      (book) => book.path == 'custom:speech-guide',
    );
    await h.state.selectWordbook(book);
  });
  tearDown(() => h.tearDown());

  Finder getReplayButton() => find.descendant(
    of: find.byType(BottomSheet),
    matching: find.text('Play pronunciation'),
  );

  Future<void> openGuide(WidgetTester tester) async {
    final guide = find.text('Pronunciation and phrasing');
    if (guide.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        guide,
        160,
        scrollable: find.byType(Scrollable).first,
      );
    }
    await h.tap(tester, guide);
    expect(find.text(_phrasing, findRichText: true), findsOneWidget);
  }

  testWidgets(
    'guide retains the clicked phrase while automatic playback advances',
    (tester) async {
      await h.mount(
        tester,
        PlayPage(onOpenPractice: () {}, onOpenLibrary: () {}),
      );
      await h.drive(tester, () => unawaited(h.state.play()));
      expect(h.state.isPlaying, isTrue);
      expect(h.state.currentWord?.word, _captured);
      playback.operations.clear();
      await openGuide(tester);
      expect(find.text('ˈweɪt', findRichText: true), findsWidgets);

      await h.drive(tester, () => playback.advance(1));
      expect(h.state.currentWord?.word, _next);
      expect(find.text(_phrasing, findRichText: true), findsOneWidget);

      await h.tap(tester, getReplayButton());
      expect(playback.operations, ['pause', _captured, 'resume']);
      expect(h.state.isPlaying, isTrue);
      expect(h.state.isPaused, isFalse);
      expect(h.state.currentWord?.word, _next);
      expect(playback.scope.map((entry) => entry.word), [_captured, _next]);

      await h.drive(tester, h.state.pauseOrResume);
      playback.operations.clear();
      await h.tap(tester, getReplayButton());
      expect(playback.operations, [_captured]);
      expect(h.state.isPaused, isTrue);
      await h.drive(tester, h.state.pauseOrResume);
      playback.operations.clear();

      final gate = playback.previewGate = Completer<void>();
      try {
        await h.tap(tester, getReplayButton(), settle: false);
        expect(h.state.isPaused, isTrue);
        await h.drive(tester, h.state.stop);
      } finally {
        await h.drive(tester, gate.complete);
      }
      expect(playback.operations, ['pause', _captured, 'stop']);
      expect(h.state.isPlaying, isFalse);
      expect(h.state.currentWord?.word, _next);
      expect(h.state.practiceTotalReviewed, 0);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'the follow along panel keeps the text when pronunciation fails',
    (tester) async {
      final snapshot = (await tester.runAsync(
        () async => h.state.wordDetailsForEntry(h.state.currentWord!),
      ))!;
      playback.speakTextError = StateError('No offline voice');
      await h.mount(tester, FollowAlongPage(word: snapshot));
      await openGuide(tester);
      await h.tap(tester, getReplayButton());
      expect(playback.operations, [_captured]);
      expect(find.text(_audioUnavailable), findsOneWidget);
      expect(find.text(_phrasing, findRichText: true), findsOneWidget);
      expect(h.state.currentWord?.word, _captured);
      expect(h.state.practiceTotalReviewed, 0);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'only the explicitly collected playback word enters the reading draft',
    (tester) async {
      await h.mount(
        tester,
        PlayPage(onOpenPractice: () {}, onOpenLibrary: () {}),
      );
      await h.drive(tester, () => unawaited(h.state.play()));
      final selected = h.state.currentWord!;
      final store = h.database.readingLibrary;
      expect(store.draft(), isNull);
      final open = find.text('View and collect the current word');
      if (open.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          open,
          160,
          scrollable: find.byType(Scrollable).first,
        );
      }
      await h.tap(tester, open);
      await h.drive(tester, () => playback.advance(1));
      expect(h.state.currentWord?.word, _next);
      expect(store.draft(), isNull);
      final collect = find.text('Add to reading draft');
      await h.tap(tester, collect);
      await h.tap(tester, collect);
      final targets = ReadingDraft.decode(store.draft()!).targets;
      expect(targets, hasLength(1));
      expect(targets.single.word, _captured);
      expect(targets.single.wordId, selected.id);
      expect(targets.single.wordbookId, selected.wordbookId);
      expect(targets.single.meaning, 'Wait beside the river.');
      final earlier = store.loadDraft()!;
      final newer = store.saveDraft(
        ReadingDraft(targets: const [], topic: 'Another passage').encode(),
      );
      await h.tap(tester, collect);
      final collected = store.loadDraft(id: newer.id)!;
      final updated = ReadingDraft.decode(collected.payload);
      expect(collected.version.revision, newer.revision + 1);
      expect(updated.topic, 'Another passage');
      expect(updated.targets.single.wordId, selected.id);
      expect(store.loadDraft(id: earlier.version.id), earlier);
      expect(h.state.practiceTotalReviewed, 0);
      expect(h.sql.select('SELECT * FROM word_memory_events'), isEmpty);
      await h.drive(tester, h.state.stop);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'library speech uses the passage language and leaves the word queue intact',
    (tester) async {
      const japanese = '図書館で本を予約します。';
      const unknown = 'Book the room before Friday.';
      final store = h.database.readingLibrary;
      for (final (id, title, tag, term, meaning, body) in [
        ('1', 'Library notice', 'ja-JP', '予約', 'reserve', japanese),
        ('2', 'Untagged example', 'und', 'Book', 'reserve', unknown),
      ]) {
        store.save(
          ReadingMaterial(
            id: 'e8577a17-4705-4985-9dd3-895c2992700$id',
            createdAt: DateTime.utc(2026, 12, 2),
            source: ReadingMaterialSource.template,
            title: title,
            language: tag,
            targets: [
              StudySenseSnapshot(
                wordbookId: 0,
                identity: 'test:$id',
                senseIndex: 0,
                word: term,
                meaning: meaning,
                language: tag,
              ),
            ],
            paragraphs: [
              ReadingParagraph([ReadingSpan(body)]),
            ],
          ),
        );
      }
      await h.drive(tester, () {
        final config = h.state.config;
        h.state.updateConfig(
          config.copyWith(
            tts: config.tts.copyWith(
              language: 'en-US',
              localVoice: 'English voice',
            ),
          ),
        );
      });
      await h.mount(tester, const ReadingLibraryPage());
      final speak = find.text('Read this paragraph aloud');
      Future<void> back() async {
        await tester.pageBack();
        await tester.pumpAndSettle();
      }

      await h.tap(tester, find.text('Untagged example'));
      await h.tap(tester, speak);
      expect(playback.lastSpeakText, unknown);
      expect(playback.lastSpeakTextConfig?.tts.language, 'en-US');
      expect(playback.lastSpeakTextConfig?.tts.localVoice, 'English voice');
      expect(playback.lastSpeakTextRequiredLocalLanguage, isFalse);
      await back();

      await h.tap(tester, find.text('Library notice'));
      playback.speakTextError = StateError('No Japanese voice installed');
      await h.tap(tester, speak);
      expect(playback.lastSpeakText, japanese);
      expect(playback.lastSpeakTextConfig?.tts.language, 'ja-JP');
      expect(playback.lastSpeakTextConfig?.tts.localVoice, isEmpty);
      expect(playback.lastSpeakTextConfig?.tts.provider, TtsProviderType.local);
      expect(playback.lastSpeakTextRequiredLocalLanguage, isTrue);
      expect(find.text(_paragraphAudioUnavailable), findsOneWidget);
      expect(find.text(japanese, findRichText: true), findsOneWidget);
      await back();

      await h.drive(tester, () => unawaited(h.state.play()));
      expect(h.state.isPlaying, isTrue);
      final activeScope = List.of(playback.scope);
      final current = h.state.currentWord;
      playback.operations.clear();
      await h.tap(tester, find.text('Library notice'));
      await h.tap(tester, speak);
      await back();
      expect(playback.operations, isEmpty);
      expect(h.state.isPlaying, isTrue);
      expect(h.state.isPaused, isFalse);
      expect(h.state.currentWord?.id, current?.id);
      expect(playback.scope, activeScope);
      await h.drive(tester, h.state.stop);
      expect(h.sql.select('SELECT * FROM word_memory_events'), isEmpty);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'leaving a reader keeps late speech out of the library and queue',
    (tester) async {
      h.database.readingLibrary.save(
        ReadingMaterial(
          id: 'e8577a17-4705-4985-9dd3-895c29927006',
          createdAt: DateTime.utc(2026, 12, 2),
          source: ReadingMaterialSource.template,
          title: 'A short notice',
          language: 'en',
          targets: const [
            StudySenseSnapshot(
              wordbookId: 0,
              identity: 'fixture:wait',
              senseIndex: 0,
              word: 'wait',
              meaning: 'stay until the next departure',
              language: 'en',
            ),
          ],
          paragraphs: [
            ReadingParagraph(const [ReadingSpan('Please wait here.')]),
          ],
        ),
      );
      await h.mount(tester, const ReadingLibraryPage());
      await h.tap(tester, find.text('A short notice'));
      final preparing = playback.previewGate = Completer<void>();
      await h.tap(tester, find.text('Read this paragraph aloud'));
      expect(playback.operations, contains('Please wait here.'));
      await tester.pageBack();
      await tester.pump(const Duration(milliseconds: 30));
      preparing.completeError(StateError('Voice selection failed'));
      await tester.pumpAndSettle();
      expect(find.text('My reading materials'), findsOneWidget);
      expect(find.text(_paragraphAudioUnavailable), findsNothing);

      await h.tap(tester, find.text('A short notice'));
      final secondAttempt = playback.previewGate = Completer<void>();
      await h.tap(tester, find.text('Read this paragraph aloud'));
      await tester.pageBack();
      await tester.pumpAndSettle();
      await h.drive(tester, () => unawaited(h.state.play()));
      expect(h.state.isPlaying, isTrue);
      final original = h.state.playingWord;
      secondAttempt.complete();
      await tester.pumpAndSettle();
      expect(playback.speakTextTexts, isEmpty);
      expect(h.state.isPlaying, isTrue);
      expect(h.state.playingWord, original);
      expect(find.text(_paragraphAudioUnavailable), findsNothing);
      await h.drive(tester, h.state.stop);
      await h.disposeUi(tester);
    },
  );
}
