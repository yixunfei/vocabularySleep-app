// Debug controller for the isolated directory update integration test.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:vm_service/vm_service.dart';
import 'package:vm_service/vm_service_io.dart';

const _worker = 'lexicon-book-update';
const _source = 'lib/src/services/lexicon_application_update_v2.dart';

Future<void> main(List<String> args) async {
  if (args.length != 2) {
    throw ArgumentError('Expected marked test root and interrupt point');
  }
  final root = Directory(args[0]).resolveSymbolicLinksSync();
  final base = Directory(
    Platform.environment['PRACTICE_PROCESS_TEST_BASE']!,
  ).resolveSymbolicLinksSync();
  if (!p.isWithin(base, root) ||
      !File(p.join(root, '.practice-process-test')).existsSync()) {
    throw StateError('Test root must be a marked child of the isolated base');
  }
  final lines = File(_source).readAsLinesSync();
  final point = args[1];
  final target = switch (point) {
    'before-receipt' => lines.indexWhere(
      (line) => line.contains('INSERT INTO v2_app_updates VALUES'),
    ),
    'after-commit' =>
      lines.indexWhere((line) => line.trim() == 'return result!;') + 1,
    _ => throw ArgumentError('Unknown update interrupt point'),
  };
  if (target <= 0 ||
      (point == 'before-receipt' &&
          lines[target - 1].trim() != 'db.execute(')) {
    throw StateError('Update breakpoint anchor changed');
  }
  final ready =
      jsonDecode(
            File(p.join(root, 'directory-fault-ready.json')).readAsStringSync(),
          )
          as Map;
  final uri = Uri.parse(ready['vm_service'] as String);
  if (uri.scheme != 'ws' ||
      !{'127.0.0.1', 'localhost', '::1'}.contains(uri.host)) {
    throw StateError('Expected a loopback VM service');
  }
  final service = await vmServiceConnectUri(uri.toString());
  final vm = await service.getVM();
  if (vm.pid != ready['pid']) {
    throw StateError('Test PID and debug endpoint differ');
  }
  final initial = vm.isolates!.map((isolate) => isolate.id).toSet();
  const pauseFlag = 'pause_isolates_on_start';
  final flag = (await service.getFlagList()).flags!.singleWhere(
    (flag) => flag.name == pauseFlag,
  );
  if (flag.valueAsString != 'false') {
    throw StateError('Expected running integration test isolates');
  }
  await service.setFlag(pauseFlag, 'true');
  final events = StreamController<Event>();
  final listener = service.onDebugEvent.listen(events.add);
  try {
    await service.streamListen(EventStreams.kDebug);
    File(
      p.join(root, 'directory-fault-go'),
    ).writeAsStringSync('go\n', flush: true);
    final worker = await _awaitWorker(service, initial);
    await service.setFlag(pauseFlag, 'false');
    final script = 'package:vocabulary_sleep_app/${_source.substring(4)}';
    final breakpoint = await service.addBreakpointWithScriptUri(
      worker,
      script,
      target,
    );
    await service.resume(worker);
    final hit = await events.stream
        .timeout(const Duration(seconds: 45))
        .firstWhere(
          (event) =>
              event.kind == EventKind.kPauseBreakpoint &&
              event.isolate?.id == worker,
        );
    final location = hit.topFrame?.location;
    if (location is! SourceLocation ||
        location.line != target ||
        location.script?.uri != script ||
        hit.pauseBreakpoints?.any((entry) => entry.id == breakpoint.id) !=
            true) {
      throw StateError('Unexpected update breakpoint at $location');
    }
    final marker = p.join(root, 'directory-fault-hit.json');
    final temporary = File('$marker.tmp');
    temporary.writeAsStringSync(
      jsonEncode({
        'pid': ready['pid'],
        'executable': ready['executable'],
        'point': point,
        'script': script,
        'line': target,
        'worker': worker,
      }),
      flush: true,
    );
    temporary.renameSync(marker);
    await Completer<void>().future; // The supervising test terminates this app.
  } finally {
    await listener.cancel();
    await service.dispose();
  }
}

Future<String> _awaitWorker(VmService service, Set<String?> existing) async {
  final clock = Stopwatch()..start();
  while (clock.elapsed < const Duration(seconds: 25)) {
    final isolates = (await service.getVM()).isolates!;
    for (final ref in isolates.where((ref) => !existing.contains(ref.id))) {
      final id = ref.id!;
      final isolate = await service.getIsolate(id);
      if (isolate.pauseEvent?.kind != EventKind.kPauseStart) continue;
      if (ref.name == _worker) return id;
      await service.resume(id);
      existing.add(id);
    }
    await Future<void>.delayed(const Duration(milliseconds: 60));
  }
  throw StateError('Update worker did not pause on start');
}
