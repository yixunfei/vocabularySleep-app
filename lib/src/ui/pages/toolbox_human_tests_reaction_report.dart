part of 'toolbox_human_tests.dart';

class _ReactionCompletionReportDialog extends StatelessWidget {
  const _ReactionCompletionReportDialog({
    required this.attempts,
    required this.roundTarget,
    required this.successCount,
    required this.falseStarts,
    required this.wrongDirections,
    required this.wrongColors,
    required this.accuracy,
    required this.averageMs,
    required this.bestMs,
    required this.medianMs,
    required this.modeLabel,
    required this.paceLabel,
    required this.streak,
    required this.accent,
  });

  final List<_ReactionAttempt> attempts;
  final int roundTarget;
  final int successCount;
  final int falseStarts;
  final int wrongDirections;
  final int wrongColors;
  final double? accuracy;
  final int? averageMs;
  final int? bestMs;
  final int? medianMs;
  final String modeLabel;
  final String paceLabel;
  final int streak;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    final accuracyText = accuracy == null
        ? '-'
        : '${(accuracy! * 100).round()}%';
    final averageText = averageMs == null
        ? '-'
        : _formatMilliseconds(averageMs!);
    final bestText = bestMs == null ? '-' : _formatMilliseconds(bestMs!);
    final medianText = medianMs == null ? '-' : _formatMilliseconds(medianMs!);
    final analysis = _analysisText(i18n);
    return _HumanReportDialogFrame(
      title: Text(
        i18n.t(
          'inline.ui.pages.toolbox_human_tests_reaction.reaction_test_report_57a5c4',
        ),
      ),
      accent: accent,
      children: <Widget>[
        _HumanMetricWrap(
          metrics: <(String, String)>[
            (i18n.t('toolbox.sound.piano.mode'), modeLabel),
            (
              i18n.t(
                'inline.ui.pages.toolbox_human_tests_cognition.pace_194760',
              ),
              paceLabel,
            ),
            (i18n.t('rounds'), '${attempts.length}/$roundTarget'),
            (
              i18n.t(
                'inline.ui.pages.toolbox_human_tests_reaction.successes_93fe69',
              ),
              '$successCount',
            ),
            (
              i18n.t(
                'inline.ui.pages.toolbox_human_tests_auditory.false_starts_9a365d',
              ),
              '$falseStarts',
            ),
            (
              i18n.t(
                'inline.ui.pages.toolbox_human_tests_reaction.wrong_direction_e67d8e',
              ),
              '$wrongDirections',
            ),
            (
              i18n.t(
                'inline.ui.pages.toolbox_human_tests_reaction.wrong_color_2430f5',
              ),
              '$wrongColors',
            ),
            (
              i18n.t('inline.ui.pages.practice_review_page.accuracy_8cf5a1'),
              accuracyText,
            ),
            (
              i18n.t(
                'inline.ui.pages.toolbox_human_tests_reaction.average_68111e',
              ),
              averageText,
            ),
            (i18n.t('toolbox.breathing.best'), bestText),
            (i18n.t('toolbox.human.report.median'), medianText),
            (
              i18n.t(
                'inline.ui.pages.toolbox_human_tests_reaction.streak_78b2bd',
              ),
              '$streak',
            ),
          ],
        ),
        const SizedBox(height: 14),
        _HumanPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                i18n.t(
                  'inline.ui.pages.toolbox_human_tests_memory.analysis_b0b53c',
                ),
                style: Theme.of(
                  context,
                ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 8),
              Text(
                analysis,
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(height: 1.35),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _HumanPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                i18n.t(
                  'inline.ui.pages.toolbox_human_tests_reaction.set_trail_69ed01',
                ),
                style: Theme.of(
                  context,
                ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: attempts
                    .map(
                      (attempt) => Chip(
                        label: Text(_attemptLabel(i18n, attempt)),
                        avatar: Icon(
                          attempt.success
                              ? Icons.check_circle_rounded
                              : Icons.close_rounded,
                          size: 18,
                          color: attempt.success
                              ? accent
                              : Theme.of(context).colorScheme.error,
                        ),
                      ),
                    )
                    .toList(growable: false),
              ),
            ],
          ),
        ),
      ],
    );
  }

  String _analysisText(AppI18n i18n) {
    if (falseStarts > 0 && falseStarts >= wrongDirections + wrongColors) {
      return i18n.t(
        'inline.ui.pages.toolbox_human_tests_reaction.false_starts_are_the_main_issue_stabilize_timing_before_51253a',
      );
    }
    if (accuracy != null && accuracy! < 0.7) {
      return i18n.t(
        'inline.ui.pages.toolbox_human_tests_reaction.accuracy_is_still_low_make_the_action_clean_first_then_r_d55829',
      );
    }
    if ((averageMs ?? 9999) <= 240 && (accuracy ?? 0) >= 0.85) {
      return i18n.t(
        'inline.ui.pages.toolbox_human_tests_reaction.the_rhythm_is_steady_move_to_a_faster_pace_to_keep_trimm_8e6ccc',
      );
    }
    if (wrongDirections > 0 || wrongColors > 0) {
      return i18n.t(
        'inline.ui.pages.toolbox_human_tests_reaction.most_misses_come_from_direction_or_color_choice_practice_b14c70',
      );
    }
    return i18n.t(
      'inline.ui.pages.toolbox_human_tests_reaction.overall_performance_is_steady_keep_the_current_mode_and_c9f13c',
    );
  }

  String _attemptLabel(AppI18n i18n, _ReactionAttempt attempt) {
    if (attempt.success && attempt.milliseconds != null) {
      return _formatMilliseconds(attempt.milliseconds!);
    }
    if (attempt.falseStart) {
      return i18n.t(
        'inline.ui.pages.toolbox_human_tests_reaction.early_0766fc',
      );
    }
    if (attempt.wrongDirection) {
      return i18n.t(
        'inline.ui.pages.toolbox_human_tests_reaction.wrong_2a4363',
      );
    }
    if (attempt.wrongColor) {
      return i18n.t(
        'inline.ui.pages.toolbox_human_tests_reaction.wrong_color_2430f5',
      );
    }
    return i18n.t('inline.ui.pages.toolbox_human_tests_bimanual.miss_7876fa');
  }
}
