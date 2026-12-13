import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'learning_page_profile_support.dart';

class AndroidAudioEvidence {
  AndroidAudioEvidence(this.tester, String path) : directory = Directory(path);

  final WidgetTester tester;
  final Directory directory;

  Future<void> write(String name, Map<String, Object?> values) async {
    final path = p.join(directory.path, '$name.json');
    final draft = File('$path.tmp');
    await draft.writeAsString(jsonEncode(values), flush: true);
    await draft.rename(path);
  }

  Future<void> mark(String name) =>
      write(name, {'epochMs': DateTime.now().millisecondsSinceEpoch});

  Future<void> waitFor(String name) => profileUntil(
    tester,
    () => File(p.join(directory.path, '$name.ack')).existsSync(),
    timeout: const Duration(seconds: 25),
  );
}
