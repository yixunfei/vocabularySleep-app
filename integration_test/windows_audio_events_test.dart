import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Windows delivers global audio events to the Dart listener',
    (tester) async {
      final audio = AudioPlayer.global;
      await audio.ensureInitialized();
      const expected = 'Setting AudioContext is not supported on Windows';
      final message = audio.onLog
          .firstWhere((value) => value == expected)
          .timeout(const Duration(seconds: 8));
      await audio.setAudioContext(AudioContext());
      expect(await message, expected);
    },
    skip: !Platform.isWindows,
  );
}
