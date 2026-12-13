import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vocabulary_sleep_app/src/models/play_config.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';

import 'windows_process_audio_probe.dart';

const _tts = MethodChannel('flutter_tts');
const _speechUnavailable =
    'Audio is unavailable for this paragraph. You can continue reading the text.';

int _now() => DateTime.now().millisecondsSinceEpoch;

Future<void> runReadingWindowsAudioProbe(
  WidgetTester tester,
  String root,
  String meter,
  AppState state, {
  required Finder speechButton,
  required String bookName,
  required String queueWord,
}) async {
  final voiceList = (await _tts.invokeListMethod<Object?>(
    'getVoices',
  ))!.whereType<Map>().map((voice) => Map<String, String>.from(voice)).toList();
  final chinese = voiceList.firstWhere(
    (voice) => voice['locale']!.toLowerCase().startsWith('zh'),
  );
  expect(
    voiceList.any((voice) => voice['locale']!.toLowerCase().startsWith('en')),
    isTrue,
  );
  expect(
    voiceList.any((voice) => voice['locale']!.toLowerCase().startsWith('ja')),
    isFalse,
  );

  final book = state.wordbooks.singleWhere((book) => book.name == bookName);
  await state.selectWordbook(book, focusWord: queueWord);
  final queueEntry = state.words.singleWhere((word) => word.word == queueWord);
  await state.selectWordEntry(queueEntry);
  state.updateConfig(
    state.config.copyWith(
      repeats: const {'word': 6},
      fieldSettings: const {},
      overallRepeat: 1,
      order: PlayOrder.sequential,
      delayBetweenUnitsMs: 750,
      tts: state.config.tts.copyWith(
        provider: TtsProviderType.local,
        localVoice: chinese['name'],
        language: chinese['locale'],
        volume: 0.25,
        speed: 0.5,
      ),
    ),
  );
  await tester.ensureVisible(speechButton);
  await tester.pumpAndSettle();
  expect(speechButton.hitTestable(), findsOneWidget);

  final audio = await WindowsProcessAudioProbe.open(root, meter);
  final events = <String, int>{'baseline': _now()};
  try {
    await audio.expectQuiet(tester, events['baseline']!);
    events['paragraphTap'] = _now();
    await tester.tap(speechButton.hitTestable());
    events['paragraphSignal'] = await audio.waitForSignal(
      tester,
      events['paragraphTap']!,
    );
    await _waitForSpeechCompletion(tester);
    expect(find.text(_speechUnavailable), findsNothing);
    expect(state.config.tts.language, chinese['locale']);
    expect(state.config.tts.localVoice, chinese['name']);
    events['paragraphEnded'] = _now();
    await audio.expectQuiet(tester, events['paragraphEnded']!);

    events['missingVoice'] = _now();
    expect(
      await state.speakReadingParagraph('次の案内を待ってください。', 'ja-JP'),
      isFalse,
    );
    await audio.expectQuiet(tester, events['missingVoice']!, bufferMs: 0);

    state.updateConfig(
      state.config.copyWith(
        tts: state.config.tts.copyWith(language: 'en-US', localVoice: ''),
      ),
    );
    await _checkPlayback(tester, state, audio, events, speechButton, queueWord);
    expect(state.currentWord?.id, queueEntry.id);
  } finally {
    await audio.close();
  }
  await File(p.join(root, 'reading-native-audio.json')).writeAsString(
    jsonEncode({
      'pid': pid,
      'meterPid': audio.meterPid,
      'platform': Platform.operatingSystem,
      'paragraphLanguage': 'en',
      'paragraphNumber': 3,
      'previousVoice': chinese,
      'availableLocales': voiceList
          .map((voice) => voice['locale'])
          .toSet()
          .toList(),
      'missingLocale': 'ja-JP',
      'queueWord': queueWord,
      'queueWordId': queueEntry.id,
      'queueBookId': book.id,
      'signalFloor': WindowsProcessAudioProbe.signalFloor,
      'timingMs': events,
      'samples': audio.sampleCount,
    }),
    flush: true,
  );
}

Future<void> _waitForSpeechCompletion(WidgetTester tester) async {
  final deadline = DateTime.now().add(const Duration(seconds: 15));
  while (await _tts.invokeMethod<bool>('isSpeaking') != false) {
    if (DateTime.now().isAfter(deadline)) {
      throw StateError('Windows speech did not finish');
    }
    await tester.pump(const Duration(milliseconds: 40));
  }
}

Future<void> _checkPlayback(
  WidgetTester tester,
  AppState state,
  WindowsProcessAudioProbe audio,
  Map<String, int> events,
  Finder speechButton,
  String expectedWord,
) async {
  events['queueStart'] = _now();
  final playing = state.play();
  try {
    events['queueSignal'] = await audio.waitForSignal(
      tester,
      events['queueStart']!,
    );
    expect(state.playingWord, expectedWord);
    await state.pauseOrResume();
    events['paused'] = _now();
    expect(state.isPaused, isTrue);
    await audio.expectQuiet(tester, events['paused']!);
    events['pausedParagraphTap'] = _now();
    await tester.tap(speechButton.hitTestable());
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text(_speechUnavailable), findsOneWidget);
    expect(state.isPaused, isTrue);
    expect(state.playingWord, expectedWord);
    await audio.expectQuiet(tester, events['pausedParagraphTap']!, bufferMs: 0);
    events['resume'] = _now();
    await state.pauseOrResume();
    events['resumeSignal'] = await audio.waitForSignal(
      tester,
      events['resume']!,
    );
    expect(state.isPaused, isFalse);
    expect(state.playingWord, expectedWord);
  } finally {
    await state.stop();
    await playing.timeout(const Duration(seconds: 5));
  }
  events['stopped'] = _now();
  expect(state.isPlaying, isFalse);
  await audio.expectQuiet(tester, events['stopped']!);
}
