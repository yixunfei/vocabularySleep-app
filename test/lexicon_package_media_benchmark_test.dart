import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../integration_test/support/lexicon_media_benchmark.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final source = Platform.environment['LEXICON_MEDIA_BENCHMARK_PACKAGE'];
  final output = Platform.environment['LEXICON_MEDIA_BENCHMARK_RESULT'];

  test(
    'large media package detail and pinned reads',
    () async {
      final report = File(output!).absolute;
      final root = await report.parent.createTemp('media-benchmark-');
      try {
        await measureLexiconMedia(
          source: source!,
          application: p.join(root.path, 'benchmark.sqlite'),
          contentRoot: p.join(root.path, 'content'),
          output: report,
        );
      } finally {
        await root.delete(recursive: true);
      }
    },
    skip: source == null || output == null,
    timeout: lexiconMediaBenchmarkTimeout,
  );
}
