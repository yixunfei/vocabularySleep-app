const practiceSessionHistoryLimit = 365;

class PracticeSessionRecord {
  const PracticeSessionRecord({
    required this.title,
    required this.practicedAt,
    required this.total,
    required this.remembered,
    this.weakReasonCounts = const <String, int>{},
    this.qualityCounts = const <String, int>{},
    this.objectiveAnswered = 0,
    this.objectiveCorrect = 0,
  });

  final String title;
  final DateTime practicedAt;
  final int total;
  final int remembered;
  final Map<String, int> weakReasonCounts;
  final Map<String, int> qualityCounts;
  final int objectiveAnswered;
  final int objectiveCorrect;

  int get weakCount => (total - remembered).clamp(0, total);
  double get accuracy => total <= 0 ? 0 : (remembered / total).clamp(0.0, 1.0);

  Map<String, Object?> toMap() {
    return <String, Object?>{
      'title': title,
      'practicedAt': practicedAt.toIso8601String(),
      'total': total,
      'remembered': remembered,
      'weakReasonCounts': weakReasonCounts,
      if (qualityCounts.isNotEmpty) ...{
        'answerStatsVersion': 2,
        'qualityCounts': qualityCounts,
        'objectiveAnswered': objectiveAnswered,
        'objectiveCorrect': objectiveCorrect,
      },
    };
  }

  factory PracticeSessionRecord.fromMap(Map<String, Object?> map) {
    final rawReasonCounts = map['weakReasonCounts'];
    final parsedReasonCounts = <String, int>{};
    if (rawReasonCounts is Map) {
      for (final entry in rawReasonCounts.entries) {
        final key = '${entry.key}'.trim();
        if (key.isEmpty) {
          continue;
        }
        final value = switch (entry.value) {
          int() => entry.value as int,
          num() => (entry.value as num).toInt(),
          _ => int.tryParse('${entry.value}') ?? 0,
        };
        if (value > 0) {
          parsedReasonCounts[key] = value;
        }
      }
    }
    final practicedAt =
        DateTime.tryParse('${map['practicedAt'] ?? ''}') ?? DateTime.now();
    final total = switch (map['total']) {
      int() => map['total'] as int,
      num() => (map['total'] as num).toInt(),
      _ => int.tryParse('${map['total']}') ?? 0,
    };
    final remembered = switch (map['remembered']) {
      int() => map['remembered'] as int,
      num() => (map['remembered'] as num).toInt(),
      _ => int.tryParse('${map['remembered']}') ?? 0,
    };
    int count(Object? value) =>
        value is num ? value.toInt() : int.tryParse('$value') ?? 0;
    final hasStats = map['answerStatsVersion'] == 2;
    final objectiveTotal = hasStats
        ? count(map['objectiveAnswered']).clamp(0, total < 0 ? 0 : total)
        : 0;
    return PracticeSessionRecord(
      title: '${map['title'] ?? ''}'.trim(),
      practicedAt: practicedAt,
      total: total < 0 ? 0 : total,
      remembered: remembered < 0 ? 0 : remembered,
      weakReasonCounts: parsedReasonCounts,
      qualityCounts: {
        if (hasStats && map['qualityCounts'] is Map)
          for (final item in (map['qualityCounts'] as Map).entries)
            if (['again', 'hard', 'good', 'easy'].contains(item.key) &&
                item.value is int &&
                item.value > 0)
              item.key as String: item.value as int,
      },
      objectiveAnswered: objectiveTotal,
      objectiveCorrect: hasStats
          ? count(map['objectiveCorrect']).clamp(0, objectiveTotal)
          : 0,
    );
  }
}

const List<String> practiceWeakReasonIds = <String>[
  'recall',
  'meaning',
  'pronunciation',
  'spelling',
];
