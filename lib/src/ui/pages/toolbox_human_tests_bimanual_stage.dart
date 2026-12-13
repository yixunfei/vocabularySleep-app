part of 'toolbox_human_tests.dart';

class _BrainSplitStage extends StatelessWidget {
  const _BrainSplitStage({
    super.key,
    required this.state,
    required this.plan,
    required this.dense,
    required this.onLaneResult,
  });
  final _BimanualBrainSplitGameState state;
  final _BrainSplitRoundPlan plan;
  final bool dense;
  final void Function(_BimanualSide, _BrainSplitLaneResult) onLaneResult;

  @override
  Widget build(BuildContext context) {
    Widget lane(_BimanualSide side) {
      final left = side == _BimanualSide.left;
      final active = left ? plan.leftActive : plan.rightActive;
      final spec = left ? plan.left : plan.right;
      final progress = left ? state._leftProgress : state._rightProgress;
      final label = side.name;
      final result = left ? state._leftResult : state._rightResult;
      void complete(_BrainSplitLaneResult value) => onLaneResult(side, value);
      final playing = state._playing && active && result == null;
      return Expanded(
        flex: active ? 5 : 1,
        child: RepaintBoundary(
          key: ValueKey('brain_split_${label}_slot'),
          child: !active
              ? _RestingLane()
              : switch (spec.type) {
                  _BimanualTaskType.trace => _BrainSplitTraceLane(
                    spec: spec,
                    progress: progress,
                    running: playing,
                    onCompleted: complete,
                    denseFullscreen: dense,
                  ),
                  _BimanualTaskType.bounce => _BrainSplitBounceLane(
                    spec: spec,
                    progress: progress,
                    running: playing,
                    onCompleted: complete,
                    denseFullscreen: dense,
                  ),
                  _BimanualTaskType.climb => _BrainSplitClimbLane(
                    spec: spec,
                    progress: progress,
                    running: playing,
                    onCompleted: complete,
                    denseFullscreen: dense,
                    holdTargetMs: state._holdTargetMs,
                  ),
                },
        ),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        lane(_BimanualSide.left),
        SizedBox(width: dense ? 6 : 10),
        lane(_BimanualSide.right),
      ],
    );
  }
}

class _RestingLane extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    final message = i18n.t(
      'inline.ui.pages.toolbox_human_tests_bimanual.resting_during_single_side_practice_5ae4e2',
    );
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: message,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Center(
          child: Icon(
            Icons.pause_circle_outline_rounded,
            color: scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

// Each side owns the first pointer until it ends. A second touch cannot
// steal a drag or release a charge on this side or on the adjacent board.
class _LaneTouchSurface extends StatefulWidget {
  const _LaneTouchSurface({
    required this.enabled,
    required this.onDown,
    this.onMove,
    this.onUp,
    this.onCancel,
    required this.child,
  });
  final bool enabled;
  final ValueChanged<Offset> onDown;
  final ValueChanged<Offset>? onMove;
  final VoidCallback? onUp;
  final VoidCallback? onCancel;
  final Widget child;

  @override
  State<_LaneTouchSurface> createState() => _LaneTouchSurfaceState();
}

class _LaneTouchSurfaceState extends State<_LaneTouchSurface> {
  int? _owner;

  @override
  void didUpdateWidget(covariant _LaneTouchSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) _owner = null;
  }

  void _release(int pointer, {required bool cancelled}) {
    if (pointer != _owner) return;
    _owner = null;
    if (cancelled) {
      widget.onCancel?.call();
    } else {
      widget.onUp?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    return _HumanPointerDragBoundary(
      enabled: widget.enabled,
      onPointerDown: (event) {
        if (_owner != null) return;
        _owner = event.pointer;
        widget.onDown(event.localPosition);
      },
      onPointerMove: (event) {
        if (_owner == event.pointer) widget.onMove?.call(event.localPosition);
      },
      onPointerUp: (event) => _release(event.pointer, cancelled: false),
      onPointerCancel: (event) => _release(event.pointer, cancelled: true),
      child: widget.child,
    );
  }
}

class _BrainSplitLaneFrame extends StatelessWidget {
  const _BrainSplitLaneFrame({
    required this.accent,
    required this.title,
    required this.subtitle,
    required this.progressText,
    required this.progressValue,
    required this.statusText,
    required this.child,
    required this.denseFullscreen,
    this.failed = false,
    this.completed = false,
  });

  final Color accent;
  final String title;
  final String subtitle;
  final String progressText;
  final double progressValue;
  final String statusText;
  final Widget child;
  final bool denseFullscreen;
  final bool failed;
  final bool completed;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, bounds) {
        final scheme = Theme.of(context).colorScheme;
        final theme = Theme.of(context);
        final dense = denseFullscreen || bounds.maxHeight < 355;
        final color = failed ? scheme.error : accent;
        final label = completed || dense ? statusText : title;
        final showDetail = !dense && bounds.maxHeight > 445;
        return Container(
          padding: EdgeInsets.all(dense ? 6 : 10),
          decoration: BoxDecoration(
            color: Color.alphaBlend(
              color.withValues(alpha: .055),
              scheme.surfaceContainerLowest,
            ),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: color.withValues(alpha: .35)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (bounds.maxHeight > 88)
                Row(
                  children: [
                    if (completed)
                      Icon(
                        failed
                            ? Icons.cancel_outlined
                            : Icons.check_circle_outline,
                        size: 18,
                        color: color,
                      ),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: bounds.maxWidth * .36,
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          progressText,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              if (!dense && !completed)
                Text(
                  statusText,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium,
                ),
              if (showDetail && !completed)
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              const SizedBox(height: 4),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: child,
                ),
              ),
              const SizedBox(height: 4),
              LinearProgressIndicator(
                value: progressValue.clamp(0, 1).toDouble(),
                minHeight: dense ? 4 : 6,
                borderRadius: BorderRadius.circular(8),
                backgroundColor: scheme.surfaceContainerHighest,
                color: color,
              ),
            ],
          ),
        );
      },
    );
  }
}
