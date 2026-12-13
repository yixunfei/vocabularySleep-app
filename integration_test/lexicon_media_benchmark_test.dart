import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;

import 'support/lexicon_media_benchmark.dart';
import 'support/practice_process_sandbox.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Android large media package detail and pinned reads',
    (tester) async {
      expect(Platform.isAndroid, isTrue);
      final sandbox = PracticeProcessSandbox.open();
      final root = sandbox.root.path;
      expect(await File(sandbox.databasePath).exists(), isFalse);
      final network = HttpOverrides.current;
      HttpOverrides.global = OfflineProcessHttpOverrides();
      try {
        await Directory(p.dirname(sandbox.databasePath)).create();
        await measureLexiconMedia(
          source: p.join(root, 'fixture'),
          application: sandbox.databasePath,
          contentRoot: p.join(root, 'content'),
          output: File(p.join(root, 'benchmark.json')),
        );
      } finally {
        HttpOverrides.global = network;
      }
    },
    timeout: lexiconMediaBenchmarkTimeout,
  );
}
