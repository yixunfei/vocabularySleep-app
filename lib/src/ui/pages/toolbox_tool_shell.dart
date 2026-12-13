import 'package:flutter/material.dart';

import 'toolbox/toolbox_ui_components.dart';
import 'toolbox/toolbox_ui_tokens.dart';

class ToolboxEmbeddedNavigation extends InheritedWidget {
  const ToolboxEmbeddedNavigation({
    super.key,
    required this.onBack,
    required super.child,
  });

  final VoidCallback onBack;

  static ToolboxEmbeddedNavigation? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<ToolboxEmbeddedNavigation>();
  }

  @override
  bool updateShouldNotify(ToolboxEmbeddedNavigation oldWidget) {
    return onBack != oldWidget.onBack;
  }
}

class ToolboxToolPage extends StatelessWidget {
  const ToolboxToolPage({
    super.key,
    required this.title,
    required this.subtitle,
    required this.child,
    this.appBarActions,
    this.backgroundColor,
    this.scrollController,
    this.floatingActionButton,
    this.showPageHeader = true,
  });

  final String title;
  final String subtitle;
  final Widget child;
  final List<Widget>? appBarActions;
  final Color? backgroundColor;
  final ScrollController? scrollController;
  final Widget? floatingActionButton;
  final bool showPageHeader;

  @override
  Widget build(BuildContext context) {
    final embeddedNavigation = ToolboxEmbeddedNavigation.maybeOf(context);
    return Scaffold(
      backgroundColor: backgroundColor,
      appBar: AppBar(
        automaticallyImplyLeading: embeddedNavigation == null,
        leading: embeddedNavigation == null
            ? null
            : IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                onPressed: embeddedNavigation.onBack,
                icon: const Icon(Icons.arrow_back_rounded),
              ),
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: appBarActions,
      ),
      floatingActionButton: floatingActionButton,
      body: ListView(
        controller: scrollController,
        padding: const EdgeInsets.fromLTRB(
          ToolboxUiTokens.pageHorizontalPadding,
          ToolboxUiTokens.pageTopPadding,
          ToolboxUiTokens.pageHorizontalPadding,
          ToolboxUiTokens.pageBottomPadding,
        ),
        children: <Widget>[
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: ToolboxUiTokens.contentMaxWidth,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  if (showPageHeader && subtitle.trim().isNotEmpty) ...[
                    ToolboxSurfaceCard(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      radius: ToolboxUiTokens.shellCardRadius,
                      color: Theme.of(context).colorScheme.surfaceContainerLow,
                      borderColor: Theme.of(context).colorScheme.outlineVariant,
                      shadowOpacity: 0,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.info_outline_rounded,
                            size: 20,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              subtitle,
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: ToolboxUiTokens.cardSpacing),
                  ],
                  child,
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class ToolboxMetricCard extends StatelessWidget {
  const ToolboxMetricCard({
    super.key,
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      constraints: const BoxConstraints(minWidth: 92),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(ToolboxUiTokens.shellCardRadius),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(label, style: theme.textTheme.labelMedium),
          const SizedBox(height: 4),
          Text(
            value,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}
