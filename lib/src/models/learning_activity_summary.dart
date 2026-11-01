/// Global learning habit counters, derived from committed local calendar days.
/// Answer attempts include unfinished rounds and repeated question positions.
class LearningActivitySummary {
  const LearningActivitySummary({
    required this.currentStreakDays,
    required this.reviewedToday,
  });

  final int currentStreakDays;
  final int reviewedToday;
}
