import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vocabulary_sleep_app/src/models/play_config.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/app_shell.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/voice_settings_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/word_detail_page.dart';
import 'package:vocabulary_sleep_app/src/ui/widgets/word_card.dart';

import 'android_audio_probe_evidence.dart';
import 'learning_page_profile_support.dart';
import 'windows_process_audio_probe.dart';

int _now() => DateTime.now().millisecondsSinceEpoch;

Future<WordEntry> _prepareLocalPlayback(
  AppState state, {
  double speed = 0.4,
  String? voice,
  String language = 'en-US',
}) async {
  final target = state.words.singleWhere((word) => word.word == 'everything');
  await state.selectWordEntry(target);
  state.updateConfig(
    state.config.copyWith(
      repeats: const {'word': 1},
      fieldSettings: const {},
      overallRepeat: 1,
      order: PlayOrder.sequential,
      delayBetweenUnitsMs: 750,
      tts: state.config.tts.copyWith(
        provider: TtsProviderType.local,
        language: language,
        localVoice: voice,
        speed: speed,
        volume: 0.25,
      ),
    ),
  );
  return target;
}

Future<void> runLexiconNativeAudioProbe(
  WidgetTester tester,
  String root,
  String meterPath,
  AppState state,
) async {
  final target = await _prepareLocalPlayback(state);
  final detail = await state.wordDetailsForEntry(target);
  expect(detail.entryUid, isNotNull);
  expect(state.currentWord?.entryUid, detail.entryUid);

  final audio = await WindowsProcessAudioProbe.open(root, meterPath);
  final events = <String, int>{};
  try {
    await audio.expectQuiet(tester, _now());
    final navigator = Navigator.of(tester.element(find.byType(AppShell)));
    await _previewFromDetails(tester, navigator, target, audio, events);
    await _pauseResumeAndStop(tester, state, audio, events);
  } finally {
    await audio.close();
  }
  await File(p.join(root, 'lexicon-native-audio.json')).writeAsString(
    jsonEncode({
      'pid': pid,
      'meterPid': audio.meterPid,
      'platform': 'windows',
      'scope': 'isolated_application_process',
      'word': detail.word,
      'studyItemId': detail.entryUid,
      'wordbookId': target.wordbookId,
      'provider': state.config.tts.provider.name,
      'language': state.config.tts.language,
      'volume': state.config.tts.volume,
      'signalFloor': WindowsProcessAudioProbe.signalFloor,
      'timingMs': events,
      'samples': audio.sampleCount,
      'releaseAllowed': false,
    }),
    flush: true,
  );
}

Future<void> _previewFromDetails(
  WidgetTester tester,
  NavigatorState navigator,
  WordEntry word,
  WindowsProcessAudioProbe audio,
  Map<String, int> events,
) async {
  final button = await _openAudioDetails(tester, navigator, word);
  events['previewTap'] = _now();
  await tester.tap(button);
  events['previewSignal'] = await audio.waitForSignal(
    tester,
    events['previewTap']!,
  );
  // Keep the detail open until the utterance ends and the meter is quiet.
  await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
  await audio.expectQuiet(tester, _now());
  events['previewQuiet'] = _now();
  navigator.pop();
  await tester.pumpAndSettle();
}

Future<Finder> _openAudioDetails(
  WidgetTester tester,
  NavigatorState navigator,
  WordEntry word,
) async {
  unawaited(
    navigator.push<void>(
      MaterialPageRoute(
        builder: (_) =>
            WordDetailPage(initialWord: word, lockToInitialEntry: true),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final button = find.descendant(
    of: find.byType(WordCard),
    matching: find.byIcon(Icons.volume_up_rounded),
  );
  expect(button, findsOneWidget);
  await tester.ensureVisible(button);
  return button;
}

Future<void> runLexiconAndroidAudioProbe(
  WidgetTester tester,
  String root,
  String phase,
  AppState state, {
  bool selectVoice = false,
}) async {
  if (!Platform.isAndroid || !['install', 'reopen'].contains(phase)) {
    throw ArgumentError('Android native audio requires install or reopen');
  }
  expect(state.words, hasLength(47));
  const channel = MethodChannel('flutter_tts');
  final engine = await channel.invokeMethod<String>('getDefaultEngine');
  final installed = await channel.invokeMethod<bool>(
    'isLanguageInstalled',
    'en-US',
  );
  final defaultVoice = await channel.invokeMapMethod<String, String>(
    'getDefaultVoice',
  );
  expect(engine, isNotNull);
  final navigator = Navigator.of(tester.element(find.byType(AppShell)));
  final selection = selectVoice
      ? await _AndroidVoiceWitness.configure(
          tester,
          navigator,
          state,
          phase,
          defaultVoice!,
        )
      : null;
  final target = await _prepareLocalPlayback(
    state,
    speed: 0.25,
    voice: selection == null ? '' : null,
    language: selection == null ? 'en-US' : 'auto',
  );
  final detail = await state.wordDetailsForEntry(target);
  expect(detail.entryUid, isNotNull);
  expect(state.currentWord?.entryUid, detail.entryUid);
  final probe = AndroidAudioEvidence(tester, p.join(root, 'audio-$phase'));
  if (await probe.directory.exists()) {
    throw StateError('Use a fresh audio evidence directory');
  }
  await probe.directory.create();
  await probe.write('ready', {
    'phase': phase,
    'pid': pid,
    'engine': engine,
    'installedEnUs': installed,
    'defaultVoice': defaultVoice,
    if (selection != null) 'selectedVoice': selection.expected,
    'word': detail.word,
    'studyItemId': detail.entryUid,
    'wordbookId': target.wordbookId,
  });
  await probe.waitFor('armed');
  final button = await _openAudioDetails(tester, navigator, target);
  await probe.mark('preview');
  await tester.tap(button);
  await probe.waitFor('heard-preview');
  await selection?.observe('preview');
  await probe.waitFor('quiet-preview');
  await probe.mark('preview-end');
  navigator.pop();
  await tester.pumpAndSettle();
  await _verifyAndroidAudioQueue(state, probe, selection);
  if (selection != null) {
    await probe.write('voice', selection.observed);
  }
  await probe.mark('finished');
}

Future<void> _verifyAndroidAudioQueue(
  AppState state,
  AndroidAudioEvidence probe,
  _AndroidVoiceWitness? selection,
) async {
  await probe.mark('queue');
  final playback = state.play();
  try {
    await probe.waitFor('heard-queue');
    await selection?.observe('queue');
    expect(state.isPlaying, isTrue);
    expect(state.playingWord, 'everything');
    await state.pauseOrResume();
    expect(state.isPaused, isTrue);
    await probe.mark('paused');
    await probe.waitFor('quiet-paused');
    await probe.mark('resume');
    await state.pauseOrResume();
    expect(state.isPaused, isFalse);
    await probe.waitFor('heard-resume');
    await selection?.observe('resume');
    expect(state.playingWord, 'everything');
  } finally {
    await state.stop();
    await playback.timeout(const Duration(seconds: 5));
  }
  expect(state.isPlaying, isFalse);
  await probe.mark('stopped');
  await probe.waitFor('quiet-stopped');
}

class _AndroidVoiceWitness {
  _AndroidVoiceWitness(this.expected);

  static const _channel = MethodChannel('flutter_tts');
  final Map<String, String> expected;
  final observed = <String, Map<String, String>>{};

  static Future<_AndroidVoiceWitness> configure(
    WidgetTester tester,
    NavigatorState navigator,
    AppState state,
    String phase,
    Map<String, String> defaultVoice,
  ) async {
    final inventory = await _channel.invokeListMethod<Object?>('getVoices');
    final available =
        inventory!
            .whereType<Map>()
            .map((voice) => Map<String, String>.from(voice))
            .where(
              (voice) =>
                  voice['name'] != defaultVoice['name'] &&
                  voice['locale'] == 'en-US' &&
                  voice['network_required'] == '0' &&
                  !(voice['features'] ?? '')
                      .split('\t')
                      .contains('notInstalled'),
            )
            .toList()
          ..sort((a, b) => a['name']!.compareTo(b['name']!));
    expect(
      available,
      isNotEmpty,
      reason: 'An installed non-default US voice is required',
    );
    final selected = phase == 'install'
        ? available.first
        : available.singleWhere(
            (voice) => voice['name'] == state.config.tts.localVoice,
          );
    if (phase == 'install') {
      await _chooseVoice(tester, navigator, selected['name']!);
    }
    expect(state.config.tts.localVoice, selected['name']);
    expect(state.config.tts.language, 'auto');
    return _AndroidVoiceWitness(selected);
  }

  static Future<void> _chooseVoice(
    WidgetTester tester,
    NavigatorState navigator,
    String name,
  ) async {
    unawaited(
      navigator.push<void>(
        MaterialPageRoute(builder: (_) => const VoiceSettingsPage()),
      ),
    );
    final field = find.byKey(const ValueKey('tts-local-voice-'));
    final option = find.text(name);
    await profileUntil(tester, () => field.evaluate().length == 1);
    await tester.ensureVisible(field);
    await tester.pumpAndSettle();
    expect(field.hitTestable(), findsOneWidget);
    await tester.tap(field.hitTestable());
    await tester.pumpAndSettle();
    final visibleOption = option.hitTestable();
    if (visibleOption.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        visibleOption,
        320,
        scrollable: find.byType(Scrollable).last,
        maxScrolls: 120,
      );
    }
    await tester.tap(visibleOption.last);
    await tester.pumpAndSettle();
    navigator.pop();
    await tester.pumpAndSettle();
  }

  Future<void> observe(String transition) async {
    final actual = await _channel.invokeMapMethod<String, String>(
      'getCurrentVoice',
    );
    expect(actual?['name'], expected['name']);
    expect(actual?['locale'], expected['locale']);
    expect(actual?['network_required'], '0');
    observed[transition] = actual!;
  }
}

Future<void> _pauseResumeAndStop(
  WidgetTester tester,
  AppState state,
  WindowsProcessAudioProbe audio,
  Map<String, int> events,
) async {
  events['queueStart'] = _now();
  final playback = state.play();
  try {
    events['queueSignal'] = await audio.waitForSignal(
      tester,
      events['queueStart']!,
    );
    expect(state.isPlaying, isTrue);
    expect(state.playingWord, 'everything');
    await state.pauseOrResume();
    events['paused'] = _now();
    expect(state.isPaused, isTrue);
    await audio.expectQuiet(tester, events['paused']!);

    events['resume'] = _now();
    await state.pauseOrResume();
    expect(state.isPaused, isFalse);
    events['resumeSignal'] = await audio.waitForSignal(
      tester,
      events['resume']!,
    );
    expect(state.playingWord, 'everything');
  } finally {
    await state.stop();
    await playback.timeout(const Duration(seconds: 5));
  }
  events['stopped'] = _now();
  expect(state.isPlaying, isFalse);
  await audio.expectQuiet(tester, events['stopped']!);
  events['stopQuiet'] = _now();
}
