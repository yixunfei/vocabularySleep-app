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
  if (driver is! VMServiceFlutterDriver) {
    await driver.close();
    throw StateError('Native VM service required');
  }
  final service = driver.serviceClient;
  final chunks = <Map<String, Object?>>[];
  final errors = <Map<String, Object?>>[];
  final names = <String, String>{};
  final cursors = <String, int>{};
  var stopped = false;
  Future<void> collect() async {
    while (!stopped) {
      final vm = await service.getVM();
      final now = (await service.getVMTimelineMicros()).timestamp!;
      for (final isolate in vm.isolates ?? []) {
        final id = isolate.id!;
        names[id] = isolate.name ?? '';
        if (isolate.name != '_practiceWriterMain') continue;
        final start = cursors[id] ?? now - 1000000;
        try {
          final samples = await service.getCpuSamples(id, start, now - start);
          if ((samples.sampleCount ?? 0) > 0) {
            final functions = samples.functions ?? [];
            final hits = <String, Map<String, Object?>>{};
            var recoverySamples = 0;
            var truncated = 0;
            for (final sample in samples.samples ?? []) {
              final stack = [
                for (final index in sample.stack ?? <int>[])
                  '${functions[index].function?.name ?? '<unknown>'}',
              ];
              if (!stack.any(
                (name) =>
                    name.contains('PracticeSessionRecoveryStore.readRecovery'),
              )) {
                continue;
              }
              recoverySamples++;
              if (sample.truncated == true) truncated++;
              for (final name in stack.toSet()) {
                final hit = hits.putIfAbsent(
                  name,
                  () => {'name': name, 'inclusive': 0, 'exclusive': 0},
                );
                hit['inclusive'] = (hit['inclusive'] as int) + 1;
                if (name == stack.first) {
                  hit['exclusive'] = (hit['exclusive'] as int) + 1;
                }
              }
            }
            chunks.add({
              'isolateId': id,
              'name': isolate.name,
              'requestedStart': start,
              'requestedEnd': now,
              'samplePeriod': samples.samplePeriod,
              'sampleCount': samples.sampleCount,
              'recoverySamples': recoverySamples,
              'truncatedRecoverySamples': truncated,
              'functions': hits.values.toList(),
            });
          }
        } catch (error) {
          // Short-lived workers can exit between getVM and getCpuSamples.
          errors.add({'isolateId': id, 'at': now, 'error': '$error'});
        }
        // CPU API bounds are inclusive; do not count a boundary sample twice.
        cursors[id] = now + 1;
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }

  Future<void>? sampling;
  try {
    await service.setFlag('profiler', 'true');
    sampling = collect();
    final response = Response.fromJson(
      await driver.requestData(null, timeout: const Duration(minutes: 10)),
    );
    if (!response.allTestsPassed) {
      throw StateError(response.formattedFailureDetails);
    }
  } finally {
    stopped = true;
    try {
      await sampling;
    } finally {
      File('${root.path}/cpu-samples.json').writeAsStringSync(
        jsonEncode({
          'isolates': names,
          'chunks': chunks,
          'pollErrors': errors,
          'limitations':
              '500ms polling, exited isolates may lose the final '
              'window. CPU samples are statistical and profiling adds overhead. '
              'Only writer stacks containing readRecovery are aggregated; '
              'inclusive function counts overlap. No user arguments captured.',
        }),
      );
      await driver.close();
    }
  }
  if (!chunks.any((chunk) => (chunk['recoverySamples'] as int) > 0)) {
    throw StateError('No recovery CPU samples captured');
  }
}
