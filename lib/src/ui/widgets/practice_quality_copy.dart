import '../../i18n/app_i18n.dart';
import '../../models/answer_quality.dart';

String practiceQualityLabel(AppI18n i18n, AnswerQuality quality) =>
    i18n.t(switch (quality) {
      AnswerQuality.again => 'practice.feedback.again',
      AnswerQuality.hard => 'practice.feedback.hard',
      AnswerQuality.good => 'practice.feedback.good',
      AnswerQuality.easy => 'practice.feedback.easy',
    });

String practiceAdviceDecisionLabel(AppI18n i18n, String decision) =>
    i18n.t(switch (decision) {
      'accepted' => 'practice.feedback.advice_accepted',
      'modified' => 'practice.feedback.advice_modified',
      _ => 'practice.feedback.advice_ignored',
    });
