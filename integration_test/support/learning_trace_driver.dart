import 'dart:convert';
import 'dart:async';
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
  final streamEnabled = Platform.environment['LEARNING_TRACE_STREAM'] == '1';
  final streamed = <Map<String, dynamic>>[];
  StreamSubscription<dynamic>? subscription;
  StreamSubscription<dynamic>? extensionSubscription;
  final snapshotTimings = <Map<String, dynamic>>[];
  try {
    extensionSubscription = driver.serviceClient.onExtensionEvent.listen((
      event,
    ) {
      if (event.extensionKind == 'learning.snapshot.completed') {
        snapshotTimings.add(
          Map<String, dynamic>.from(event.extensionData!.data),
        );
      }
    });
    await driver.serviceClient.streamListen('Extension');
    if (streamEnabled) {
      subscription = driver.serviceClient.onTimelineEvent.listen((event) {
        for (final item in event.timelineEvents ?? []) {
          if (item.json != null) streamed.add(item.json!);
        }
      });
      await driver.serviceClient.streamListen('Timeline');
    }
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
    final output = Map<String, dynamic>.of(timeline.json);
    if (streamEnabled) {
      // Streaming preserves early blocks after the VM ring overwrites them.
      // The final ring also supplies the not-yet-streamed tail; exact JSON
      // deduplication removes the overlap without merging different threads.
      final unique = <String, Map<String, dynamic>>{};
      final tail = (output['traceEvents'] as List).cast<Map<String, dynamic>>();
      for (final event in [...streamed, ...tail]) {
        unique.putIfAbsent(jsonEncode(event), () => event);
      }
      output['traceEvents'] = unique.values.toList();
      output['streamedEventCount'] = streamed.length;
      output['tailEventCount'] = tail.length;
    }
    File('${root.path}/timeline.json').writeAsStringSync(jsonEncode(output));
    File(
      '${root.path}/snapshot-timings.json',
    ).writeAsStringSync(jsonEncode(snapshotTimings));
    if (!response.allTestsPassed) {
      throw StateError(response.formattedFailureDetails);
    }
  } finally {
    await extensionSubscription?.cancel();
    await driver.serviceClient.streamCancel('Extension');
    await subscription?.cancel();
    if (streamEnabled) await driver.serviceClient.streamCancel('Timeline');
    await driver.close();
  }
}
