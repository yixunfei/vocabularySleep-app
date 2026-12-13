import 'dart:developer' as developer;
import 'dart:io';
import 'dart:isolate';
import 'package:vm_service/vm_service_io.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object> profileStats(List<int> samples) {
  if (samples.isEmpty) throw StateError('No measured samples');
  final values = [...samples]..sort();
  return {
    'count': values.length,
    'minMicros': values.first,
    'p50Micros': values[((values.length - 1) * .5).round()],
    'p95Micros': values[((values.length - 1) * .95).round()],
    'maxMicros': values.last,
  };
}

Future<void> profileUntil(
  WidgetTester tester,
  bool Function() ready, {
  Duration timeout = const Duration(seconds: 45),
}) async {
  final elapsed = Stopwatch()..start();
  while (!ready()) {
    if (elapsed.elapsed > timeout) {
      throw StateError('Timed out waiting for real page readiness');
    }
    await tester.pump(const Duration(milliseconds: 16));
  }
}

bool answerEnabled(WidgetTester tester) {
  final button = find.widgetWithText(FilledButton, 'Remembered');
  return button.evaluate().length == 1 &&
      tester.widget<FilledButton>(button).onPressed != null;
}

// Deny external requests while allowing this process to inspect its local VM.
class ProfileOfflineHttp extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.connectionFactory = (uri, proxyHost, proxyPort) {
      if (proxyHost == null &&
          ['127.0.0.1', 'localhost', '::1'].contains(uri.host)) {
        return Socket.startConnect(uri.host, uri.port);
      }
      return Future.error(const SocketException('Profile fixture is offline'));
    };
    return client;
  }
}

Future<Map<String, Object?>> samplePageHeap({
  bool inspectRetainers = false,
}) async {
  if (kProfileMode) {
    return {
      'rssBytes': ProcessInfo.currentRss,
      'heapSampling': 'Debug-only; see separate Debug run',
    };
  }
  final info = await developer.Service.getInfo();
  final uri = info.serverUri;
  if (uri == null) throw StateError('Debug VM required for heap evidence');
  final service = await vmServiceConnectUri(
    uri.replace(scheme: 'ws', path: '${uri.path}ws').toString(),
  );
  try {
    final vm = await service.getVM();
    final mainId = developer.Service.getIsolateId(Isolate.current)!;
    final profile = await service.getAllocationProfile(mainId, gc: true);
    final states = profile.members!.where(
      (c) => c.classRef?.name == '_PracticeSessionPageState',
    );
    final retaining = <Object?>[];
    for (final type in states.where((_) => inspectRetainers)) {
      if ((type.instancesCurrent ?? 0) <= 0) continue;
      final instances = await service.getInstances(
        mainId,
        type.classRef!.id!,
        3,
      );
      for (final instance in instances.instances!) {
        retaining.add(
          (await service.getRetainingPath(mainId, instance.id!, 100)).toJson(),
        );
      }
    }
    return {
      'retainingPaths': retaining,
      'heapBytesAfterGc': profile.memoryUsage?.heapUsage,
      'pageStatesAfterGc': states.fold<int>(
        0,
        (n, c) => n + (c.instancesCurrent ?? 0),
      ),
      'practiceWorkers': vm.isolates!
          .where((i) => i.name?.contains('_practiceWriterMain') == true)
          .length,
      'rssBytes': ProcessInfo.currentRss,
    };
  } finally {
    await service.dispose();
  }
}
