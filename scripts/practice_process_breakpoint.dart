// Debug-only controller for isolated desktop or forwarded Android targets.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:vm_service/vm_service.dart';
import 'package:vm_service/vm_service_io.dart';

Future<void> main(List<String> args) async {
  if (args.length != 2 &&
      !(args.length == 3 && args[2] == '--android-forwarded')) {
    throw ArgumentError('Expected test root and fault point');
  }
  final root = Directory(args[0]).resolveSymbolicLinksSync();
  final base = Directory(
    p.join(
      Directory.current.path,
      'build',
      args.length == 3
          ? 'android_practice_process_runs'
          : 'practice_process_runs',
    ),
  ).resolveSymbolicLinksSync();
  if (!p.isWithin(base, root) ||
      !File(p.join(root, '.practice-process-test')).existsSync()) {
    throw StateError('Only a marked test directory may be controlled');
  }
  final point = args[1];
  final ready =
      jsonDecode(File(p.join(root, 'fault-ready.json')).readAsStringSync())
          as Map;
  final uri = Uri.parse(ready['vm_service'] as String);
  if (uri.scheme != 'ws' ||
      !{'127.0.0.1', 'localhost', '::1'}.contains(uri.host)) {
    throw StateError('VM service must be a local debug endpoint');
  }
  final service = await vmServiceConnectUri(uri.toString());
  final vm = await service.getVM();
  final workers = vm.isolates!
      .where((i) => i.name?.contains('_practiceWriterMain') == true)
      .toList();
  if (workers.length != 1) {
    throw StateError(
      'Expected one practice worker; found ${vm.isolates!.map((i) => i.name).toList()}',
    );
  }
  final isolate = workers.single.id!;
  final source = point == 'transaction'
      ? 'lib/src/repositories/native_practice_session_ledger.dart'
      : 'lib/src/services/learning/practice_session_writer.dart';
  final lines = File(source).readAsLinesSync();
  int line;
  if (point == 'transaction') {
    final sql = lines.indexWhere(
      (s) => s.contains('UPDATE practice_sessions SET cursor=cursor+1'),
    );
    if (sql < 1 || !lines[sql - 1].contains('db.execute(')) {
      throw StateError('Transaction breakpoint anchor changed');
    }
    line = sql; // previous line, converted to one-based numbering
  } else if (point == 'before' || point == 'ownership') {
    final anchors = [
      for (var i = 0; i < lines.length; i++)
        if (lines[i].contains('() => ledger!.commit(')) i + 1,
    ];
    if (anchors.length != 1) {
      throw StateError('Expected one traced commit breakpoint anchor');
    }
    line = anchors.single;
  } else if (point == 'ack' || point == 'consumed' || point == 'final') {
    line =
        lines.indexWhere(
          (s) => s.contains('replies.send([id, true, result]);'),
        ) +
        1;
  } else {
    throw ArgumentError('Unknown fault point: $point');
  }
  if (line <= 0) throw StateError('Breakpoint anchor not found');
  final script = 'package:vocabulary_sleep_app/${source.substring(4)}';
  final events = StreamController<Event>();
  final subscription = service.onDebugEvent.listen(events.add);
  await service.streamListen(EventStreams.kDebug);
  final breakpoint = await service.addBreakpointWithScriptUri(
    isolate,
    script,
    line,
  );
  File(p.join(root, 'fault-go')).writeAsStringSync('go\n', flush: true);
  await for (final event in events.stream.timeout(
    const Duration(seconds: 60),
  )) {
    if (event.kind != EventKind.kPauseBreakpoint ||
        event.isolate?.id != isolate) {
      continue;
    }
    if (point == 'ack' || point == 'consumed' || point == 'final') {
      final frame = (await service.getStack(isolate)).frames!.first;
      final command = frame.vars!.singleWhere((v) => v.name == 'command').value;
      if (command is! InstanceRef || command.id == null) {
        throw StateError('Command local is unavailable at reply');
      }
      final value = await service.getObject(
        isolate,
        command.id!,
        offset: 1,
        count: 1,
      );
      final operation =
          value is Instance && value.elements?.single is InstanceRef
          ? (value.elements!.single as InstanceRef).valueAsString
          : null;
      if (operation != (point == 'consumed' ? 'consumeTasks' : 'submit')) {
        await service.resume(isolate);
        continue;
      }
    }
    final location = event.topFrame?.location;
    if (location is! SourceLocation || location.line != line) {
      throw StateError(
        'Breakpoint did not resolve to requested line $line: $location',
      );
    }
    final marker = p.join(root, 'fault-hit.json');
    File('$marker.tmp').writeAsStringSync(
      jsonEncode({
        'pid': ready['pid'],
        'executable': ready['executable'],
        'point': point,
        'script': script,
        'line': line,
        'breakpoint': breakpoint.id,
        'isolate': isolate,
      }),
      flush: true,
    );
    File('$marker.tmp').renameSync(marker);
    if (point == 'ownership') {
      final resume = File(p.join(root, 'fault-resume'));
      for (var attempt = 0; attempt < 600 && !resume.existsSync(); attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (!resume.existsSync()) {
        throw StateError('Ownership test did not release worker');
      }
      await service.resume(isolate);
      await subscription.cancel();
      await service.dispose();
      return;
    }
    // The controller keeps the worker paused until the parent kills the app.
    await Completer<void>().future;
  }
  await subscription.cancel();
  await service.dispose();
}
