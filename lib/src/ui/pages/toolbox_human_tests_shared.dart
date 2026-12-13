part of 'toolbox_human_tests.dart';

ThemeData _humanChallengeTheme(ThemeData theme) {
  final scheme = theme.colorScheme;
  return theme.copyWith(
    chipTheme: theme.chipTheme.copyWith(
      showCheckmark: true,
      selectedColor: scheme.secondaryContainer,
      checkmarkColor: scheme.onSecondaryContainer,
      secondaryLabelStyle: theme.textTheme.labelLarge?.copyWith(
        fontWeight: FontWeight.w700,
        color: scheme.onSecondaryContainer,
      ),
      side: BorderSide.none,
      backgroundColor: scheme.surfaceContainerHighest.withValues(alpha: .54),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
  );
}

class _HumanTestEntry {
  const _HumanTestEntry({
    required this.id,
    required this.title,
    required this.shortTitle,
    required this.subtitle,
    required this.icon,
    required this.accent,
    required this.pageBuilder,
  });

  final String id;
  final String title;
  final String shortTitle;
  final String subtitle;
  final IconData icon;
  final Color accent;
  final Widget Function() pageBuilder;
}

class _HumanTestEntryCard extends StatelessWidget {
  const _HumanTestEntryCard({
    required this.entry,
    this.compact = false,
    this.highlighted = false,
    this.dragging = false,
  });

  final _HumanTestEntry entry;
  final bool compact;
  final bool highlighted;
  final bool dragging;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final radius = BorderRadius.circular(compact ? 18 : 20);
    final card = AnimatedScale(
      scale: dragging ? 1.045 : (highlighted ? 1.015 : 1),
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: dragging
              ? <BoxShadow>[
                  BoxShadow(
                    color: entry.accent.withValues(alpha: 0.22),
                    blurRadius: 24,
                    offset: const Offset(0, 14),
                  ),
                ]
              : const <BoxShadow>[],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: radius,
            onTap: dragging
                ? null
                : () {
                    FocusScope.of(context).unfocus();
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => entry.pageBuilder(),
                      ),
                    );
                  },
            child: Ink(
              padding: EdgeInsets.all(compact ? 10 : 16),
              decoration: BoxDecoration(
                borderRadius: radius,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: <Color>[
                    entry.accent.withValues(
                      alpha: dragging ? 0.20 : (highlighted ? 0.17 : 0.075),
                    ),
                    colorScheme.surfaceContainerLowest,
                    colorScheme.surface,
                  ],
                ),
                border: Border.all(
                  color: entry.accent.withValues(
                    alpha: dragging ? 0.58 : (highlighted ? 0.52 : 0.14),
                  ),
                ),
                boxShadow: highlighted && !dragging
                    ? <BoxShadow>[
                        BoxShadow(
                          color: entry.accent.withValues(alpha: 0.14),
                          blurRadius: 16,
                          offset: const Offset(0, 8),
                        ),
                      ]
                    : const <BoxShadow>[],
              ),
              child: compact
                  ? Stack(
                      alignment: Alignment.center,
                      children: [
                        Align(
                          alignment: AlignmentDirectional.topEnd,
                          child: Icon(
                            Icons.arrow_forward_rounded,
                            size: 16,
                            color: entry.accent.withValues(alpha: .76),
                          ),
                        ),
                        Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              width: 42,
                              height: 42,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: entry.accent.withValues(alpha: .12),
                                borderRadius: BorderRadius.circular(15),
                              ),
                              child: Icon(
                                entry.icon,
                                color: entry.accent,
                                size: 24,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              entry.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                                height: 1.16,
                                color: colorScheme.onSurface,
                              ),
                            ),
                          ],
                        ),
                      ],
                    )
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: entry.accent.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          alignment: Alignment.center,
                          child: Icon(entry.icon, color: entry.accent),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                entry.title,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                entry.subtitle,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  height: 1.35,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Icon(Icons.chevron_right_rounded),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
    if (!compact) {
      return card;
    }
    return Tooltip(
      message: '${entry.title}\n${entry.subtitle}',
      excludeFromSemantics: true,
      child: Semantics(button: true, hint: entry.subtitle, child: card),
    );
  }
}

class _HumanPanel extends StatelessWidget {
  const _HumanPanel({super.key, required this.child, this.padding});

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: padding ?? const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(22),
      ),
      child: child,
    );
  }
}

class _HumanPointerDragBoundary extends StatelessWidget {
  const _HumanPointerDragBoundary({
    super.key,
    required this.child,
    this.enabled = true,
    this.onPointerDown,
    this.onPointerMove,
    this.onPointerUp,
    this.onPointerCancel,
    this.behavior = HitTestBehavior.opaque,
  });

  final Widget child;
  final bool enabled;
  final PointerDownEventListener? onPointerDown;
  final PointerMoveEventListener? onPointerMove;
  final PointerUpEventListener? onPointerUp;
  final PointerCancelEventListener? onPointerCancel;
  final HitTestBehavior behavior;

  @override
  Widget build(BuildContext context) {
    final listener = Listener(
      behavior: behavior,
      onPointerDown: enabled ? onPointerDown : null,
      onPointerMove: enabled ? onPointerMove : null,
      onPointerUp: enabled ? onPointerUp : null,
      onPointerCancel: enabled ? onPointerCancel : null,
      child: child,
    );
    if (!enabled) {
      return listener;
    }
    return RawGestureDetector(
      behavior: behavior,
      gestures: <Type, GestureRecognizerFactory>{
        EagerGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
              EagerGestureRecognizer.new,
              (EagerGestureRecognizer instance) {},
            ),
      },
      child: listener,
    );
  }
}

class _HumanSettingsSection extends StatefulWidget {
  const _HumanSettingsSection({
    required this.title,
    required this.child,
    this.subtitle,
    this.initiallyExpanded = false,
    this.primaryContent = false,
  });

  final String title;
  final String? subtitle;
  final Widget child;
  final bool initiallyExpanded;
  final bool primaryContent;

  @override
  State<_HumanSettingsSection> createState() => _HumanSettingsSectionState();
}

class _HumanSettingsSectionState extends State<_HumanSettingsSection> {
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded;
  }

  _HumanTestScaffoldState? _page;
  bool _direct = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!widget.primaryContent) {
      _page = context.findAncestorStateOfType<_HumanTestScaffoldState>();
      _page?._sections.add(this);
    }
  }

  @override
  void deactivate() {
    _page?._sections.remove(this);
    _page = null;
    super.deactivate();
  }

  void _reveal() {
    setState(() {
      _expanded = true;
      _direct = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final page = _page;
      if (!mounted || page == null || !_expanded || !page._showOptions) return;
      page._settingsAnchor = page._settingsTop();
      Scrollable.ensureVisible(
        context,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final focused = _HumanStageScope.focusedOf(context);
    // A microphone session and a multi-card draw are live content, not preferences.
    if (widget.primaryContent) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!focused) ...[
            Text(widget.title, style: theme.textTheme.titleSmall),
            if (widget.subtitle != null)
              Text(widget.subtitle!, style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
          ],
          widget.child,
        ],
      );
    }
    if (focused) return const SizedBox.shrink();
    return Material(
      key: const ValueKey('human_settings_group'),
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            expanded: _expanded,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () {
                setState(() {
                  _direct = false;
                  _expanded = !_expanded;
                });
                if (!_expanded) _page?._onSectionClosed(this);
              },
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 52),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.tune_rounded, color: colors.primary, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          widget.title,
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: colors.onSurface,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Icon(
                        _expanded
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                        color: colors.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          TweenAnimationBuilder<double>(
            tween: Tween(end: _expanded ? 1.0 : 0.0),
            curve: Curves.easeInOutCubic,
            duration: _direct || MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 200),
            builder: (context, value, child) => ClipRect(
              child: Align(
                alignment: Alignment.topCenter,
                heightFactor: value,
                child: child,
              ),
            ),
            child: ExcludeFocus(
              excluding: !_expanded,
              child: ExcludeSemantics(
                excluding: !_expanded,
                child: IgnorePointer(
                  ignoring: !_expanded,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (widget.subtitle != null) ...[
                          Text(
                            widget.subtitle!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              height: 1.4,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 14),
                        ],
                        ChipTheme(
                          data: ChipTheme.of(context).copyWith(
                            side: BorderSide.none,
                            backgroundColor: Colors.transparent,
                            labelStyle: theme.textTheme.labelLarge?.copyWith(
                              color: colors.primary,
                              fontWeight: FontWeight.w600,
                            ),
                            selectedColor: colors.primaryContainer,
                            checkmarkColor: colors.onPrimaryContainer,
                            secondaryLabelStyle: theme.textTheme.labelLarge
                                ?.copyWith(
                                  color: colors.onPrimaryContainer,
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                          child: widget.child,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// Settings can leave the start button visible with the board above the viewport.
void _revealHumanBoard(GlobalKey key) {
  final board = key.currentContext;
  if (board == null || ModalRoute.of(board)?.isCurrent != true) return;
  Scrollable.ensureVisible(board, alignment: .16);
}

class _HumanPill extends StatelessWidget {
  const _HumanPill({required this.text, required this.accent});

  final String text;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: accent.withValues(alpha: 0.12),
      ),
      child: Text(
        text,
        style: theme.textTheme.labelMedium?.copyWith(
          color: accent,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

class _HumanMetricWrap extends StatelessWidget {
  const _HumanMetricWrap({required this.metrics});

  final List<(String, String)> metrics;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final focused = _HumanStageScope.focusedOf(context);
    final large = MediaQuery.textScalerOf(context).scale(14) > 18;
    return LayoutBuilder(
      builder: (context, bounds) {
        final maxColumns = (bounds.maxWidth / (large ? 121 : 98)).floor().clamp(
          1,
          4,
        );
        final count = math.max(1, math.min(metrics.length, maxColumns));
        final visible = focused ? metrics.take(count) : metrics;
        final width = (bounds.maxWidth - 8 * (count - 1)) / count;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final metric in visible)
              SizedBox(
                width: width,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: focused ? 5 : 9,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        metric.$1,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        metric.$2,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _HumanActionButton extends StatelessWidget {
  const _HumanActionButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      onPressed: onPressed,
      icon: Icon(icon),
      label: Text(label),
      style: FilledButton.styleFrom(
        minimumSize: const Size(120, 48),
        textStyle: const TextStyle(fontWeight: FontWeight.w800),
      ),
    );
  }
}

String _formatMilliseconds(num value) => '${value.round()} ms';

String _formatSeconds(num value) => '${value.toStringAsFixed(2)} s';

T _sample<T>(math.Random random, List<T> values) {
  return values[random.nextInt(values.length)];
}
