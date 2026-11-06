import 'dart:developer' as developer;
import 'dart:ui';
import 'package:flutter/scheduler.dart';

/// Diagnostic timestamps share the VM/engine monotonic clock (PLAN572).
class LearningFrameCapture {
  final frames = <Map<String, Object?>>[];
  final intervals = <Map<String, Object?>>[];
  final durations = <String, int>{};
  late final int startedAt;
  String phase = 'betweenStages';

  void start() {
    startedAt = developer.Timeline.now;
    SchedulerBinding.instance.addTimingsCallback(_collect);
  }

  void stop() => SchedulerBinding.instance.removeTimingsCallback(_collect);

  Future<void> stage(String name, Future<void> Function() action) async {
    phase = name;
    final start = developer.Timeline.now;
    try {
      await action();
    } finally {
      final end = developer.Timeline.now;
      durations[name] = end - start;
      intervals.add({'name': name, 'startMicros': start, 'endMicros': end});
      phase = 'betweenStages';
    }
  }

  void _collect(List<FrameTiming> values) {
    final delivered = developer.Timeline.now;
    for (final frame in values) {
      frames.add({
        'frameNumber': frame.frameNumber,
        'phaseAtDelivery': phase,
        'deliveredAtMicros': delivered,
        'buildMicros': frame.buildDuration.inMicroseconds,
        'rasterMicros': frame.rasterDuration.inMicroseconds,
        'timestampsMicros': {
          for (final step in FramePhase.values)
            step.name: frame.timestampInMicroseconds(step),
        },
      });
    }
  }

  Map<String, Object?> toJson() => {
    'captureStartMicros': startedAt,
    'stageIntervals': intervals,
    'stagesMicros': durations,
    'frames': frames,
  };
}
