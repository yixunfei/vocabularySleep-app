import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vocabulary_sleep_app/src/models/play_config.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';

import 'android_audio_probe_evidence.dart';
import 'learning_page_profile_support.dart';

const _tts = MethodChannel('flutter_tts');
const _speechUnavailable =
    'Audio is unavailable for this paragraph. You can continue reading the text.';

Future<void> runReadingAndroidAudioProbe(
  WidgetTester tester,
  String root,
  AppState state, {
  required Finder speechButton,
  required String bookName,
  required String queueWord,
}) async {
  final engine = await _tts.invokeMethod<String>('getDefaultEngine');
  final installed = await _tts.invokeMethod<bool>(
    'isLanguageInstalled',
    'en-US',
  );
  final defaultVoice = await _tts.invokeMapMethod<String, String>(
    'getDefaultVoice',
  );
  expect(engine, isNotEmpty);
  expect(installed, isTrue);
  expect(defaultVoice, isNotNull);

  final book = state.wordbooks.singleWhere((book) => book.name == bookName);
  await state.selectWordbook(book, focusWord: queueWord);
  final word = state.words.singleWhere((word) => word.word == queueWord);
  await state.selectWordEntry(word);
  state.updateConfig(
    state.config.copyWith(
      repeats: const {'word': 6},
      fieldSettings: const {},
      overallRepeat: 1,
      order: PlayOrder.sequential,
      delayBetweenUnitsMs: 750,
      tts: state.config.tts.copyWith(
        provider: TtsProviderType.local,
        language: 'ja-JP',
        localVoice: '',
        volume: 0.55,
        speed: 0.45,
      ),
    ),
  );
  await tester.ensureVisible(speechButton);
  await tester.pumpAndSettle();
  expect(speechButton.hitTestable(), findsOneWidget);

  final probe = AndroidAudioEvidence(tester, p.join(root, 'audio-save'));
  if (await probe.directory.exists()) {
    throw StateError('Use a fresh Android audio evidence directory');
  }
  await probe.directory.create();
  await probe.write('ready', {
    'phase': 'save',
    'pid': pid,
    'engine': engine,
    'installedEnUs': installed,
    'defaultVoice': defaultVoice,
    'paragraphNumber': 3,
    'paragraphLanguage': 'en',
    'word': word.word,
    'wordId': word.id,
    'wordbookId': book.id,
  });
  await probe.waitFor('armed');
  await probe.mark('preview');
  await tester.tap(speechButton.hitTestable());
  await probe.waitFor('heard-preview');
  final voice = await _tts.invokeMapMethod<String, String>('getCurrentVoice');
  expect(voice?['locale'], startsWith('en'));
  expect(voice?['network_required'], '0');
  expect(
    (voice?['features'] ?? '').split('\t'),
    isNot(contains('notInstalled')),
  );
  expect(state.config.tts.language, 'ja-JP');
  await probe.write('reading-voice', voice!);
  await probe.waitFor('quiet-preview');
  await probe.mark('preview-end');
  expect(find.text(_speechUnavailable), findsNothing);

  state.updateConfig(
    state.config.copyWith(tts: state.config.tts.copyWith(language: 'en-US')),
  );
  await _verifyQueue(tester, state, probe, speechButton, queueWord);
  expect(state.currentWord?.id, word.id);
  await probe.mark('finished');
}

Future<void> _verifyQueue(
  WidgetTester tester,
  AppState state,
  AndroidAudioEvidence probe,
  Finder speechButton,
  String queueWord,
) async {
  await probe.mark('queue');
  final playing = state.play();
  try {
    await probe.waitFor('heard-queue');
    expect(state.isPlaying, isTrue);
    expect(state.playingWord, queueWord);
    await state.pauseOrResume();
    expect(state.isPaused, isTrue);
    await probe.mark('paused');
    await probe.waitFor('quiet-paused');

    await probe.mark('paused-reading');
    await tester.tap(speechButton.hitTestable());
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text(_speechUnavailable), findsOneWidget);
    expect(state.isPaused, isTrue);
    expect(state.playingWord, queueWord);
    final quiet = Stopwatch()..start();
    await profileUntil(
      tester,
      () => quiet.elapsed >= const Duration(seconds: 1),
    );
    await probe.mark('paused-reading-end');

    await probe.mark('resume');
    await state.pauseOrResume();
    expect(state.isPaused, isFalse);
    await probe.waitFor('heard-resume');
    expect(state.playingWord, queueWord);
  } finally {
    await state.stop();
    await playing.timeout(const Duration(seconds: 5));
  }
  expect(state.isPlaying, isFalse);
  await probe.mark('stopped');
  await probe.waitFor('quiet-stopped');
}
