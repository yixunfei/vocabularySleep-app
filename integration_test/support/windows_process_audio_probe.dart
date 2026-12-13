import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class WindowsProcessAudioProbe {
  WindowsProcessAudioProbe._(this._root, this._observer, this._stop) {
    _received = _observer.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .forEach((line) => _samples.add(_PeakSample.parse(line)));
    _errors = _observer.stderr.transform(utf8.decoder).join();
  }

  static const signalFloor = 0.002;
  final String _root;
  final Process _observer;
  final File _stop;
  final _samples = <_PeakSample>[];
  late final Future<void> _received;
  late final Future<String> _errors;

  int get meterPid => _observer.pid;
  int get sampleCount => _samples.length;

  static Future<WindowsProcessAudioProbe> open(
    String root,
    String meterPath,
  ) async {
    if (!Platform.isWindows || !p.isAbsolute(meterPath)) {
      throw ArgumentError(
        'The Core Audio observer requires an absolute Windows path',
      );
    }
    final stop = File(p.join(root, 'audio-meter.stop'));
    final capture = File(p.join(root, 'audio-peaks.csv'));
    if (await stop.exists() || await capture.exists()) {
      throw StateError('Use a fresh audio evidence directory');
    }
    final observer = await Process.start(meterPath, ['$pid', stop.path]);
    return WindowsProcessAudioProbe._(root, observer, stop);
  }

  Future<int> waitForSignal(WidgetTester tester, int since) async {
    final deadline = DateTime.now().add(const Duration(seconds: 6));
    while (DateTime.now().isBefore(deadline)) {
      final voiced = _samples.where(
        (sample) => sample.time >= since && sample.peak >= signalFloor,
      );
      if (voiced.length >= 3) return voiced.first.time;
      await tester.pump(const Duration(milliseconds: 20));
    }
    throw StateError('No signal in the isolated Core Audio session');
  }

  Future<void> expectQuiet(
    WidgetTester tester,
    int since, {
    int bufferMs = 250,
  }) async {
    final begin = since + bufferMs;
    final end = begin + 500;
    while (DateTime.now().millisecondsSinceEpoch < end) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    final window = _samples.where(
      (sample) => sample.time >= begin && sample.time < end,
    );
    expect(window.length, greaterThanOrEqualTo(8));
    expect(window.every((sample) => sample.peak < signalFloor), isTrue);
  }

  Future<void> close() async {
    await _stop.create();
    final code = await _observer.exitCode.timeout(const Duration(seconds: 5));
    await _received;
    final lines = _samples.map((sample) => sample.raw).join('\n');
    await File(
      p.join(_root, 'audio-peaks.csv'),
    ).writeAsString('$lines\n', flush: true);
    final observerLog = await _errors;
    await File(
      p.join(_root, 'audio-meter.stderr.txt'),
    ).writeAsString(observerLog);
    expect(code, 0, reason: observerLog);
  }
}

class _PeakSample {
  _PeakSample.parse(this.raw) {
    final fields = raw.split(',');
    if (fields.length != 4 || int.parse(fields[1]) != pid) {
      throw FormatException('Audio sample did not belong to this process', raw);
    }
    time = int.parse(fields[0]);
    peak = double.parse(fields[3]);
    if (peak < 0 ||
        peak > 1 ||
        !peak.isFinite ||
        (peak > 0 && int.parse(fields[2]) < 1)) {
      throw FormatException('Invalid session peak', raw);
    }
  }

  final String raw;
  late final int time;
  late final double peak;
}
