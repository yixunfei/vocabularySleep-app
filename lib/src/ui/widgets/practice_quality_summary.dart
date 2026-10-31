import 'package:flutter/material.dart';
import '../../i18n/app_i18n.dart';
import '../../models/answer_quality.dart';
import 'practice_quality_copy.dart';

class PracticeQualitySummary extends StatelessWidget {
  const PracticeQualitySummary({
    super.key,
    required this.i18n,
    required this.counts,
    required this.objectiveAnswered,
    required this.objectiveCorrect,
  });
  final AppI18n i18n;
  final Map<String, int> counts;
  final int objectiveAnswered;
  final int objectiveCorrect;

  @override
  Widget build(BuildContext context) => Column(
    key: const ValueKey('practice-quality-summary'),
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(i18n.t('practice.feedback.stats_note')),
      Wrap(
        spacing: 12,
        runSpacing: 4,
        children: [
          for (final quality in AnswerQuality.values)
            Text(
              i18n.t(
                'practice.feedback.quality_count',
                params: {
                  'quality': practiceQualityLabel(i18n, quality),
                  'count': counts[quality.storageValue] ?? 0,
                },
              ),
            ),
        ],
      ),
      if (objectiveAnswered > 0)
        Text(
          i18n.t(
            'practice.feedback.objective_count',
            params: {'correct': objectiveCorrect, 'total': objectiveAnswered},
          ),
        ),
    ],
  );
}
