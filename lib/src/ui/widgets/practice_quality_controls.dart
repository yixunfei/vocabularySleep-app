import 'package:flutter/material.dart';
import '../../i18n/app_i18n.dart';
import '../../models/answer_quality.dart';
import 'practice_quality_copy.dart';

class PracticeQualityControls extends StatelessWidget {
  const PracticeQualityControls({
    super.key,
    required this.i18n,
    required this.quality,
    required this.objectiveCorrect,
    required this.suggestionLabel,
    required this.fromHistory,
    required this.adviceDecision,
    required this.onQuality,
    required this.onAdopt,
    required this.onIgnore,
  });
  final AppI18n i18n;
  final AnswerQuality quality;
  final bool? objectiveCorrect;
  final String suggestionLabel;
  final bool fromHistory;
  final String adviceDecision;
  final ValueChanged<AnswerQuality> onQuality;
  final VoidCallback onAdopt;
  final VoidCallback onIgnore;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SizedBox(height: 12),
      Text(i18n.t('practice.feedback.quality_title')),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final q in AnswerQuality.values)
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: ChoiceChip(
                key: ValueKey('practice-quality-${q.storageValue}'),
                materialTapTargetSize: MaterialTapTargetSize.padded,
                label: Text(practiceQualityLabel(i18n, q)),
                selected: quality == q,
                onSelected:
                    objectiveCorrect == false && q != AnswerQuality.again
                    ? null
                    : (_) => onQuality(q),
              ),
            ),
        ],
      ),
      if (objectiveCorrect == false)
        Text(i18n.t('practice.feedback.wrong_again')),
      if (quality == AnswerQuality.again) ...[
        Text(
          i18n.t(
            fromHistory
                ? 'practice.feedback.suggest_history'
                : 'practice.feedback.suggest_question',
            params: {'reason': suggestionLabel},
          ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            TextButton(
              key: const ValueKey('practice-advice-adopt'),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: onAdopt,
              child: Text(i18n.t('practice.feedback.adopt')),
            ),
            TextButton(
              key: const ValueKey('practice-advice-ignore'),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: onIgnore,
              child: Text(i18n.t('practice.feedback.ignore')),
            ),
          ],
        ),
        if (adviceDecision != 'none')
          Text(practiceAdviceDecisionLabel(i18n, adviceDecision)),
      ],
    ],
  );
}
