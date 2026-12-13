import 'dart:io';

import 'learning_page_profile_support.dart';
import 'learning_rss_sampler.dart';

class LexiconReal50kMetrics {
  LexiconReal50kMetrics(this.sampler);

  final LearningRssSampler sampler;
  final elapsed = <String, int>{};
  final rssStart = <String, int>{};
  final rssEnd = <String, int>{};

  Future<T> measure<T>(String phase, Future<T> Function() action) async {
    sampler.phase(phase);
    rssStart[phase] = ProcessInfo.currentRss;
    final clock = Stopwatch()..start();
    try {
      return await action();
    } finally {
      elapsed[phase] = clock.elapsedMicroseconds;
      rssEnd[phase] = ProcessInfo.currentRss;
      sampler.phase('idle');
    }
  }

  Future<Map<String, Object>> finish() async {
    final samples = await sampler.stop();
    final peaks = <String, int>{...rssStart};
    for (final sample in samples) {
      final phase = sample['phase'] as String;
      final rss = sample['rssBytes'] as int;
      if (peaks.containsKey(phase) && rss > peaks[phase]!) peaks[phase] = rss;
    }
    for (final end in rssEnd.entries) {
      if (end.value > peaks[end.key]!) peaks[end.key] = end.value;
    }
    return {
      'elapsedMicros': elapsed,
      'rssStart': rssStart,
      'rssEnd': rssEnd,
      'sampledRssPeak': peaks,
      'processRssHighWater': ProcessInfo.maxRss,
      'rssSamples': samples,
    };
  }
}

Future<Map<String, Object>> measureReal50kWarm(
  Future<void> Function(int sample) action,
) async {
  final times = <int>[];
  for (var i = 0; i < 30; i++) {
    final clock = Stopwatch()..start();
    await action(i);
    if (i >= 5) times.add(clock.elapsedMicroseconds);
  }
  return profileStats(times);
}
