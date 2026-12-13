import 'dart:developer';
import 'package:flutter/foundation.dart';

/// Explicit profiling only. Labels are static stage names, never user content.
abstract final class LearningPerformanceTrace {
  static const enabled =
      !kReleaseMode && bool.fromEnvironment('LEARNING_PERFORMANCE_TRACE');
  static List<Map<String, Object?>>? _capture;

  static T sync<T>(String name, T Function() action) {
    if (!enabled) return action();
    final label = 'learning.$name';
    final capture = _capture;
    final id = _captureStart(capture, label);
    try {
      return Timeline.timeSync(label, action);
    } finally {
      _captureEnd(capture, label, id);
    }
  }

  static Future<T> async<T>(
    String name,
    Future<T> Function() action, {
    Map<String, Object?>? arguments,
  }) {
    if (!enabled) return action();
    return _record(name, action, arguments);
  }

  static void instant(String name) {
    if (!enabled) return;
    _capture?.add({'name': 'learning.$name', 'ph': 'i', 'ts': Timeline.now});
    Timeline.instantSync('learning.$name');
  }

  /// Records diagnostic events from this isolate without using the VM service.
  static Future<List<Map<String, Object?>>> capture(
    Future<void> Function() action,
  ) async {
    if (!enabled || _capture != null) {
      throw StateError('Learning performance capture unavailable');
    }
    final events = <Map<String, Object?>>[];
    _capture = events;
    try {
      await action();
      return events;
    } finally {
      _capture = null;
    }
  }

  static Future<T> _record<T>(
    String name,
    Future<T> Function() action,
    Map<String, Object?>? arguments,
  ) async {
    final label = 'learning.$name';
    final task = TimelineTask()..start(label, arguments: arguments);
    final capture = _capture;
    final id = _captureStart(capture, label, arguments);
    try {
      return await action();
    } finally {
      _captureEnd(capture, label, id);
      task.finish();
    }
  }

  static int? _captureStart(
    List<Map<String, Object?>>? capture,
    String label, [
    Map<String, Object?>? arguments,
  ]) {
    final id = capture?.length;
    capture?.add({
      'name': label,
      'ph': 'b',
      'ts': Timeline.now,
      'id': id,
      'args': ?arguments,
    });
    return id;
  }

  static void _captureEnd(
    List<Map<String, Object?>>? capture,
    String label,
    int? id,
  ) {
    capture?.add({'name': label, 'ph': 'e', 'ts': Timeline.now, 'id': id});
  }
}
