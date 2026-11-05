import 'dart:async';
import 'dart:io';
import 'dart:isolate';

/// Process RSS sampled off the UI isolate. This is sampled, not exact peak RSS.
class LearningRssSampler {
  LearningRssSampler._(this._port, this._messages, this._receive);
  final SendPort _port;
  final StreamIterator<dynamic> _messages;
  final ReceivePort _receive;

  static Future<LearningRssSampler> start() async {
    final receive = ReceivePort();
    final messages = StreamIterator<dynamic>(receive);
    await Isolate.spawn(_sample, receive.sendPort);
    await messages.moveNext();
    return LearningRssSampler._(
      messages.current as SendPort,
      messages,
      receive,
    );
  }

  void phase(String name) => _port.send(name);

  Future<List<Map<String, Object?>>> stop() async {
    _port.send(null);
    await _messages.moveNext();
    final rows = (_messages.current as List).cast<Map<String, Object?>>();
    await _messages.cancel();
    _receive.close();
    return rows;
  }

  static void _sample(SendPort parent) {
    final commands = ReceivePort();
    final watch = Stopwatch()..start();
    final rows = <Map<String, Object?>>[];
    var phase = 'baseline';
    void take() => rows.add({
      'elapsedMicros': watch.elapsedMicroseconds,
      'phase': phase,
      'rssBytes': ProcessInfo.currentRss,
    });
    take();
    final timer = Timer.periodic(
      const Duration(milliseconds: 50),
      (_) => take(),
    );
    parent.send(commands.sendPort);
    commands.listen((message) {
      if (message == null) {
        take();
        timer.cancel();
        commands.close();
        parent.send(rows);
      } else {
        phase = message as String;
        take();
      }
    });
  }
}
