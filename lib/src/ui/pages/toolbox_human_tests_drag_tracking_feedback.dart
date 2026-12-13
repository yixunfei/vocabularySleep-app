part of 'toolbox_human_tests.dart';

class _DragHint extends StatelessWidget {
  const _DragHint({
    required this.text,
    required this.failed,
    required this.completed,
    required this.fullscreen,
  });

  final String text;
  final bool failed;
  final bool completed;
  final bool fullscreen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = failed
        ? theme.colorScheme.error
        : theme.colorScheme.onSurface;
    final body = Row(
      children: [
        Icon(
          failed
              ? Icons.undo_rounded
              : completed
              ? Icons.check_circle_outline_rounded
              : Icons.touch_app_outlined,
          size: 20,
          color: color,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            maxLines: fullscreen ? 2 : null,
            overflow: fullscreen ? TextOverflow.ellipsis : null,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontSize: 14,
              height: 1.25,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ),
      ],
    );
    // Reserve both lines to keep the canvas fixed when feedback changes.
    if (!fullscreen) return body;
    return SizedBox(
      height: MediaQuery.textScalerOf(context).scale(14) * 2.5 + 6,
      child: body,
    );
  }
}

class _DragStats extends StatelessWidget {
  const _DragStats({required this.attempt});

  final _DragAttempt attempt;

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: ToolboxMetricCard(
            label: i18n.t(
              'inline.ui.pages.toolbox_human_tests_drag_tracking.avg_deviation_74a634',
            ),
            value: '${attempt.averageDeviation.toStringAsFixed(1)} dp',
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: ToolboxMetricCard(
            label: i18n.t(
              'inline.ui.pages.toolbox_human_tests_drag_tracking.off_track_0fff30',
            ),
            value: '${attempt.excursions}',
          ),
        ),
      ],
    );
  }
}

class _DragReport extends StatelessWidget {
  const _DragReport({required this.options, required this.records});

  final _DragOptions options;
  final List<_DragTrackRecord> records;

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    final theme = Theme.of(context);
    final offTrack = records.fold<int>(
      0,
      (sum, row) => sum + row.offTrackEvents,
    );
    final interruptions = records.fold<int>(
      0,
      (sum, row) => sum + row.interruptions,
    );
    final average =
        records.fold<double>(0, (sum, row) => sum + row.averageDeviation) /
        records.length;
    final maxDeviation = records
        .map((row) => row.maxDeviation)
        .reduce(math.max);
    final bestMs = records.map((row) => row.milliseconds).reduce(math.min);
    final averageMs =
        records.fold<int>(0, (sum, row) => sum + row.milliseconds) /
        records.length;
    final stable =
        offTrack == 0 &&
        interruptions == 0 &&
        average <= options.trackWidth / 4;
    return _HumanReportDialogFrame(
      title: Text(
        i18n.t(
          'inline.ui.pages.toolbox_human_tests_drag_tracking.drag_tracking_report_1c3873',
        ),
      ),
      accent: FineDragTrackingTestPage._accent,
      children: [
        Text(options.summary(i18n), style: theme.textTheme.titleSmall),
        const SizedBox(height: 12),
        _HumanMetricWrap(
          metrics: [
            (
              i18n.t('toolbox.sleep.rhythm.completed'),
              '${records.length}/${options.rounds}',
            ),
            (
              i18n.t(
                'inline.ui.pages.toolbox_human_tests_drag_tracking.best_time_1330b3',
              ),
              _formatMilliseconds(bestMs),
            ),
            (
              i18n.t(
                'inline.ui.pages.toolbox_human_tests_cognition.avg_time_a74bf4',
              ),
              _formatMilliseconds(averageMs),
            ),
            (
              i18n.t(
                'inline.ui.pages.toolbox_human_tests_drag_tracking.avg_deviation_74a634',
              ),
              '${average.toStringAsFixed(1)} dp',
            ),
            (
              i18n.t('toolbox.human.drag.max_deviation'),
              '${maxDeviation.toStringAsFixed(1)} dp',
            ),
            (
              i18n.t(
                'inline.ui.pages.toolbox_human_tests_drag_tracking.off_track_total_1a308f',
              ),
              '$offTrack',
            ),
            (i18n.t('toolbox.human.drag.interruptions'), '$interruptions'),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          i18n.t('toolbox.human.drag.measurement'),
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        _HumanPanel(
          child: Text(
            stable
                ? i18n.t(
                    'inline.ui.pages.toolbox_human_tests_drag_tracking.control_is_stable_try_a_narrower_track_or_higher_difficu_315e7f',
                  )
                : i18n.t(
                    'inline.ui.pages.toolbox_human_tests_drag_tracking.lower_the_difficulty_and_focus_on_slow_continuous_moveme_c03585',
                  ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          i18n.t(
            'inline.ui.pages.toolbox_human_tests_hand_eye_reports.round_details_fd1be3',
          ),
          style: theme.textTheme.titleMedium,
        ),
        for (final (index, record) in records.indexed)
          Padding(
            key: ValueKey('fine-drag-round-$index'),
            padding: const EdgeInsets.only(top: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  i18n.t(
                    'roundProgress',
                    params: {'current': index + 1, 'total': options.rounds},
                  ),
                  style: theme.textTheme.titleSmall,
                ),
                Text(
                  i18n.t(
                    'toolbox.human.drag.round_stats',
                    params: {
                      'time': _formatMilliseconds(record.milliseconds),
                      'deviation': record.averageDeviation.toStringAsFixed(1),
                      'exits': record.offTrackEvents,
                      'pauses': record.interruptions,
                    },
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _DragTrackPainter extends CustomPainter {
  const _DragTrackPainter({
    required this.course,
    required this.cursor,
    required this.checkpoint,
    required this.trackWidth,
    required this.offTrack,
    required this.colors,
  });

  final _DragCourse course;
  final Offset? cursor;
  final double checkpoint;
  final double trackWidth;
  final bool offTrack;
  final ColorScheme colors;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final accent = colors.brightness == Brightness.dark
        ? const Color(0xFF8BDFB2)
        : const Color(0xFF226E4A);
    final background = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(18),
    );
    canvas.save();
    canvas.clipRRect(background);
    canvas.drawRRect(
      background,
      Paint()
        ..color = Color.alphaBlend(
          accent.withValues(alpha: 0.05),
          colors.surface,
        ),
    );
    final dots = Paint()..color = accent.withValues(alpha: 0.14);
    for (var x = 12.0; x < size.width; x += 20) {
      for (var y = 12.0; y < size.height; y += 20) {
        canvas.drawCircle(Offset(x, y), 1, dots);
      }
    }

    final path = Path()..addPolygon(course.points, false);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(
      path,
      stroke
        ..strokeWidth = trackWidth + 4
        ..color = accent.withValues(alpha: 0.50),
    );
    canvas.drawPath(
      path,
      stroke
        ..strokeWidth = trackWidth
        ..color = colors.surface,
    );
    canvas.drawPath(
      path,
      stroke
        ..strokeWidth = 1.5
        ..color = accent.withValues(alpha: 0.34),
    );
    final anchor = course.at(checkpoint);
    final finished = checkpoint >= course.points.length - 1;
    if (checkpoint > 0) {
      final trace = Path()
        ..addPolygon(course.points.sublist(0, checkpoint.floor() + 1), false)
        ..lineTo(anchor.dx, anchor.dy);
      canvas.drawPath(
        trace,
        stroke
          ..strokeWidth = trackWidth * 0.34
          ..color = accent,
      );
    }
    final finish = course.points.last;
    canvas.drawCircle(finish, 13, Paint()..color = colors.surface);
    canvas.drawCircle(
      finish,
      13,
      stroke
        ..color = accent
        ..strokeWidth = 2.5,
    );
    canvas.drawCircle(finish, 5, Paint()..color = accent);

    if (offTrack && cursor != null) {
      canvas.drawLine(
        cursor!,
        anchor,
        stroke
          ..color = colors.error
          ..strokeWidth = 2,
      );
      canvas.drawCircle(
        cursor!,
        13,
        Paint()..color = colors.error.withValues(alpha: 0.18),
      );
      canvas.drawCircle(cursor!, 7, Paint()..color = colors.error);
    }
    // While tracing, show the actual cursor, including small deviations.
    // The arrow only snaps to the saved checkpoint on pause or departure.
    final marker = offTrack ? anchor : cursor ?? anchor;
    canvas.drawCircle(
      marker,
      24,
      Paint()..color = accent.withValues(alpha: 0.16),
    );
    canvas.drawCircle(marker, 14, Paint()..color = accent);
    final symbol = finished
        ? [const Offset(-6, 0), const Offset(-2, 4), const Offset(6, -4)]
        : [const Offset(-2, -5), const Offset(3, 0), const Offset(-2, 5)];
    canvas.drawPath(
      Path()..addPolygon([for (final point in symbol) marker + point], false),
      stroke
        ..color = colors.surface
        ..strokeWidth = 2.5,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _DragTrackPainter oldDelegate) {
    return oldDelegate.course != course ||
        oldDelegate.cursor != cursor ||
        oldDelegate.checkpoint != checkpoint ||
        oldDelegate.trackWidth != trackWidth ||
        oldDelegate.offTrack != offTrack ||
        oldDelegate.colors != colors;
  }
}
