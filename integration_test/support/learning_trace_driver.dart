import 'dart:convert';
import 'dart:io';
import 'package:flutter_driver/flutter_driver.dart';
import 'package:integration_test/common.dart';
import 'package:path/path.dart' as p;

Future<void> main() async {
  final base = Directory(
    Platform.environment['PRACTICE_PROCESS_TEST_BASE']!,
  ).resolveSymbolicLinksSync();
  final root = Directory(Platform.environment['PRACTICE_PROCESS_TEST_ROOT']!);
  if (!p.isWithin(base, root.resolveSymbolicLinksSync()) ||
      !File('${root.path}/.practice-process-test').existsSync()) {
    throw StateError('Only marked test roots are allowed');
  }
  final driver = await FlutterDriver.connect();
  try {
    late Response response;
    final timeline = await driver.traceAction(
      () async {
        response = Response.fromJson(
          await driver.requestData(null, timeout: const Duration(minutes: 10)),
        );
      },
      streams: [
        TimelineStream.dart,
        TimelineStream.embedder,
        TimelineStream.gc,
      ],
    );
    File(
      '${root.path}/timeline.json',
    ).writeAsStringSync(jsonEncode(timeline.json));
    if (!response.allTestsPassed) {
      throw StateError(response.formattedFailureDetails);
    }
  } finally {
    await driver.close();
  }
}
