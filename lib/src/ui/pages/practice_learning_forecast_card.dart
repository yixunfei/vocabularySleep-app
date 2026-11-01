import 'package:flutter/material.dart';

import '../../i18n/app_i18n.dart';
import '../../services/learning/learning_progress_service.dart';

class PracticeLearningForecastCard extends StatelessWidget {
  const PracticeLearningForecastCard({
    super.key,
    required this.i18n,
    required this.report,
    required this.scopeDescription,
  });

  final AppI18n i18n;
  final LearningProgressReport report;
  final String scopeDescription;

  @override
  Widget build(BuildContext context) => Card(
    key: const ValueKey('practice-learning-forecast'),
    child: ExpansionTile(
      title: Text(i18n.t('practice.learning.forecast_title')),
      childrenPadding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(scopeDescription),
        const SizedBox(height: 8),
        Text(i18n.t('practice.learning.forecast_hint')),
        const SizedBox(height: 12),
        for (var index = 0; index < report.dueNext7Days.length; index++)
          _day(index),
      ],
    ),
  );

  Widget _day(int index) {
    final at = report.generatedAt;
    final day = DateTime(at.year, at.month, at.day + index);
    final date = i18n.t(
      'practice.learning.forecast_date',
      params: {'month': day.month, 'day': day.day},
    );
    return Padding(
      key: ValueKey('learning-forecast-day-$index'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              index == 0
                  ? i18n.t(
                      'practice.learning.forecast_today',
                      params: {'date': date},
                    )
                  : date,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              i18n.t(
                'practice.learning.forecast_count',
                params: {'count': report.dueNext7Days[index]},
              ),
              textAlign: TextAlign.end,
            ),
          ),
        ],
      ),
    );
  }
}
