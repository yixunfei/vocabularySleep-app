import 'dart:developer';
import 'package:flutter/foundation.dart';

/// Explicit profiling only. Labels are static stage names, never user content.
abstract final class LearningPerformanceTrace {
  static const enabled =
      !kReleaseMode && bool.fromEnvironment('LEARNING_PERFORMANCE_TRACE');

  static T sync<T>(String name, T Function() action) {
    if (!enabled) return action();
    return Timeline.timeSync('learning.$name', action);
  }

  static Future<T> async<T>(String name, Future<T> Function() action) {
    if (!enabled) return action();
    return _record(name, action);
  }

  static Future<T> _record<T>(String name, Future<T> Function() action) async {
    final task = TimelineTask()..start('learning.$name');
    try {
      return await action();
    } finally {
      task.finish();
    }
  }
}
