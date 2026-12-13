part of 'toolbox_human_tests.dart';

/// One scroll owner for reports, confirmations and option panels. Dialog
/// already removes the keyboard insets and showDialog handles the safe area.
class _HumanDialog extends StatelessWidget {
  const _HumanDialog({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
    this.accent,
  });

  final Widget title;
  final Widget content;
  final List<Widget> actions;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tint = accent ?? scheme.primary;
    return Theme(
      data: _humanChallengeTheme(theme),
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        clipBehavior: Clip.antiAlias,
        constraints: const BoxConstraints(maxWidth: 600, maxHeight: 780),
        child: LayoutBuilder(
          builder: (context, bounds) {
            final small = bounds.maxHeight < 400;
            final side = bounds.maxWidth < 400 ? 14.0 : 20.0;
            final header = Container(
              padding: EdgeInsets.fromLTRB(
                side,
                small ? 10 : 16,
                side,
                small ? 10 : 14,
              ),
              color: tint.withValues(alpha: .07),
              child: Semantics(
                namesRoute: true,
                header: true,
                child: DefaultTextStyle(
                  style: theme.textTheme.titleMedium!.copyWith(
                    fontWeight: FontWeight.w800,
                    color: scheme.onSurface,
                  ),
                  child: title,
                ),
              ),
            );
            final body = Padding(
              padding: EdgeInsets.symmetric(horizontal: side, vertical: 12),
              child: DefaultTextStyle(
                style: theme.textTheme.bodyMedium!,
                child: content,
              ),
            );
            final footer = Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: OverflowBar(
                alignment: MainAxisAlignment.end,
                overflowAlignment: OverflowBarAlignment.end,
                spacing: 8,
                children: actions,
              ),
            );
            // Long button labels and the IME may leave no room for a pinned footer.
            final scrollAll =
                bounds.maxHeight < 245 ||
                (bounds.maxHeight < 420 && actions.length > 1) ||
                MediaQuery.textScalerOf(context).scale(16) > 27;
            final sections = Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [header, body, if (scrollAll) footer],
            );
            return SizedBox(
              key: const ValueKey('human_dialog_surface'),
              width: double.infinity,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Flexible(
                    child: SingleChildScrollView(
                      primary: false,
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      child: sections,
                    ),
                  ),
                  if (!scrollAll) ...[
                    Divider(height: 1, color: scheme.outlineVariant),
                    footer,
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _HumanReportDialogFrame extends StatelessWidget {
  const _HumanReportDialogFrame({
    required this.title,
    required this.children,
    required this.accent,
  });

  final Widget title;
  final List<Widget> children;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return _HumanDialog(
      title: title,
      accent: accent,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(MaterialLocalizations.of(context).okButtonLabel),
        ),
      ],
    );
  }
}

// Compute from the successful trials only. No reference population is assumed.
int? _medianLatency(Iterable<int> milliseconds) {
  final values = milliseconds.toList()..sort();
  if (values.isEmpty) return null;
  final mid = values.length ~/ 2;
  if (values.length.isOdd) return values[mid];
  return ((values[mid - 1] + values[mid]) / 2).round();
}

String _formatMedianLatency(Iterable<int> milliseconds) {
  final median = _medianLatency(milliseconds);
  return median == null ? '-' : _formatMilliseconds(median);
}
