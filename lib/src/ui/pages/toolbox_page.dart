import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/module_system/module_id.dart';
import '../../i18n/app_i18n.dart';
import '../../state/app_state.dart';
import '../../state/app_state_provider.dart';
import '../module/module_access.dart';
import '../widgets/back_intent_consumed_notification.dart';
import 'toolbox/toolbox_page_content.dart';
import 'toolbox/toolbox_page_models.dart';
import 'toolbox/toolbox_page_widgets.dart';
import 'toolbox/toolbox_quick_entries.dart';
import 'toolbox/toolbox_ui_components.dart';
import 'toolbox/toolbox_ui_tokens.dart';
import 'toolbox_tool_shell.dart';

class ToolboxPage extends ConsumerStatefulWidget {
  const ToolboxPage({super.key});

  @override
  ConsumerState<ToolboxPage> createState() => _ToolboxPageState();
}

class _ToolboxPageState extends ConsumerState<ToolboxPage> {
  bool _editing = false;
  bool _layoutDragActive = false;
  bool _quickDragActive = false;
  bool _childConsumedBackIntent = false;
  int _backIntentSerial = 0;
  ToolboxEntryData? _activeEntry;

  @override
  Widget build(BuildContext context) {
    final (state, language, layout, _) = ref.watch(
      appStateProvider.select(
        (state) => (
          state,
          state.uiLanguage,
          state.toolboxLayoutState,
          state.moduleToggleState,
        ),
      ),
    );
    final i18n = AppI18n(language);
    if (!state.isModuleEnabled(ModuleIds.toolbox)) {
      return ModuleDisabledView(i18n: i18n, moduleId: ModuleIds.toolbox);
    }

    final entries = ToolboxEntries.fromSections(
      buildAllToolboxSections(i18n),
      layoutState: layout,
      isModuleEnabled: state.isModuleEnabled,
    );
    final activeEntry = _activeEntry;
    final body = activeEntry != null
        ? _buildEmbeddedToolView(activeEntry)
        : _editing
        ? _buildEditingView(
            context: context,
            i18n: i18n,
            state: state,
            entries: entries,
          )
        : _buildHomeView(
            i18n: i18n,
            state: state,
            homeSection: ToolboxSectionData(
              title: i18n.t('toolbox.hub.page.section_title'),
              subtitle: i18n.t('toolbox.hub.page.subtitle'),
              entries: entries.visible,
            ),
            visibleEntries: entries.visible,
            hiddenEntries: entries.hidden,
            quickEntries: entries.quick,
            onOpenEntry: _openEntry,
          );

    return PopScope(
      canPop: !_editing && activeEntry == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          return;
        }
        _handleRootBackIntent();
      },
      child: NotificationListener<BackIntentConsumedNotification>(
        onNotification: (notification) {
          _childConsumedBackIntent = true;
          return false;
        },
        child: body,
      ),
    );
  }

  void _handleRootBackIntent() {
    final serial = ++_backIntentSerial;
    Future<void>.delayed(Duration.zero, () {
      if (!mounted || serial != _backIntentSerial) {
        return;
      }
      if (_childConsumedBackIntent) {
        _childConsumedBackIntent = false;
        return;
      }
      if (_activeEntry != null) {
        const BackIntentConsumedNotification().dispatch(context);
        _closeActiveEntry();
        return;
      }
      if (_editing) {
        const BackIntentConsumedNotification().dispatch(context);
        _exitEditMode();
      }
    });
  }

  Widget _buildEmbeddedToolView(ToolboxEntryData entry) {
    return ToolboxEmbeddedNavigation(
      onBack: _closeActiveEntry,
      child: KeyedSubtree(
        key: ValueKey<String>('toolbox_embedded_${entry.moduleId}'),
        child: entry.pageBuilder(),
      ),
    );
  }

  Widget _buildHomeView({
    required AppI18n i18n,
    required AppState state,
    required ToolboxSectionData homeSection,
    required List<ToolboxEntryData> visibleEntries,
    required List<ToolboxEntryData> hiddenEntries,
    required List<ToolboxEntryData> quickEntries,
    required ValueChanged<ToolboxEntryData> onOpenEntry,
  }) {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        ListView(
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
                    _buildHeader(i18n),
                    const SizedBox(height: ToolboxUiTokens.cardSpacing),
                    _buildIntroPanel(i18n),
                    const SizedBox(height: ToolboxUiTokens.cardSpacing),
                    ToolboxQuickEntryPanel(
                      i18n: i18n,
                      state: state,
                      quickEntries: quickEntries,
                      availableEntries: visibleEntries,
                      onOpenEntry: onOpenEntry,
                    ),
                    const SizedBox(height: ToolboxUiTokens.sectionSpacing),
                    if (visibleEntries.isEmpty)
                      _EmptyToolboxLayoutPanel(
                        i18n: i18n,
                        hiddenEntries: hiddenEntries,
                        onEdit: _enterEditMode,
                      )
                    else
                      ToolboxSection(
                        section: homeSection,
                        enableQuickDrag: true,
                        onEntryLongPress: (_) => _enterEditMode(),
                        onEntryOpen: onOpenEntry,
                        onQuickDragStarted: () => _setQuickDragActive(true),
                        onQuickDragEnded: () => _setQuickDragActive(false),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
        if (_quickDragActive)
          Positioned.fill(
            child: SafeArea(
              minimum: const EdgeInsets.fromLTRB(
                ToolboxUiTokens.pageHorizontalPadding,
                ToolboxUiTokens.pageTopPadding,
                ToolboxUiTokens.pageHorizontalPadding,
                0,
              ),
              child: Align(
                alignment: Alignment.topCenter,
                child: ToolboxQuickEntryDropOverlay(
                  i18n: i18n,
                  state: state,
                  quickEntries: quickEntries,
                  availableEntries: visibleEntries,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildEditingView({
    required BuildContext context,
    required AppI18n i18n,
    required AppState state,
    required ToolboxEntries entries,
  }) {
    final visibleEntries = entries.visible;
    final hiddenEntries = entries.hidden;
    final quickEntries = entries.quick;
    final colorScheme = Theme.of(context).colorScheme;
    return ReorderableListView.builder(
      padding: const EdgeInsets.fromLTRB(
        ToolboxUiTokens.pageHorizontalPadding,
        ToolboxUiTokens.pageTopPadding,
        ToolboxUiTokens.pageHorizontalPadding,
        ToolboxUiTokens.pageBottomPadding,
      ),
      buildDefaultDragHandles: false,
      onReorderStart: (_) => _setLayoutDragActive(true),
      onReorderEnd: (_) => _setLayoutDragActive(false),
      proxyDecorator: (child, index, animation) {
        return AnimatedBuilder(
          animation: animation,
          builder: (context, child) {
            final value = Curves.easeOutCubic.transform(animation.value);
            return Transform.translate(
              offset: Offset(0, -4 * value),
              child: Transform.scale(
                scale: 1 + value * 0.03,
                child: Material(
                  color: Colors.transparent,
                  elevation: 2 + value * 8,
                  shadowColor: colorScheme.primary.withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(
                    ToolboxUiTokens.cardRadius,
                  ),
                  child: child,
                ),
              ),
            );
          },
          child: child,
        );
      },
      header: _ToolboxPageWidth(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _buildHeader(i18n),
            const SizedBox(height: ToolboxUiTokens.cardSpacing),
            _buildIntroPanel(i18n),
            const SizedBox(height: ToolboxUiTokens.cardSpacing),
            ToolboxQuickEntryPanel(
              i18n: i18n,
              state: state,
              quickEntries: quickEntries,
              availableEntries: visibleEntries,
            ),
            const SizedBox(height: ToolboxUiTokens.sectionSpacing),
            _ToolboxLayoutSummaryCard(
              i18n: i18n,
              visibleEntries: visibleEntries,
              hiddenEntries: hiddenEntries,
            ),
            if (visibleEntries.isEmpty) ...<Widget>[
              const SizedBox(height: 12),
              _EmptyToolboxLayoutPanel(
                i18n: i18n,
                hiddenEntries: hiddenEntries,
              ),
            ],
            const SizedBox(height: 12),
          ],
        ),
      ),
      footer: _ToolboxPageWidth(
        child: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: _ToolboxLayoutActions(
            i18n: i18n,
            state: state,
            hiddenEntries: hiddenEntries,
            dragActive: _layoutDragActive,
            onExit: _exitEditMode,
          ),
        ),
      ),
      itemCount: visibleEntries.length,
      onReorderItem: (oldIndex, newIndex) {
        state.setToolboxEntryOrder(entries.reordered(oldIndex, newIndex));
      },
      itemBuilder: (context, index) {
        final entry = visibleEntries[index];
        return _ToolboxPageWidth(
          key: ValueKey<String>('toolbox_layout_${entry.moduleId}'),
          child: Padding(
            padding: const EdgeInsets.only(bottom: ToolboxUiTokens.cardSpacing),
            child: ToolboxEntryCard(
              entry: entry,
              editing: true,
              dragTooltip: i18n.t('toolbox.hub.edit.drag_tooltip'),
              removeTooltip: i18n.t('toolbox.hub.edit.remove_tooltip'),
              onRemove: () => _confirmRemoveEntry(context, i18n, state, entry),
              dragHandle: ReorderableDelayedDragStartListener(
                index: index,
                child: Icon(
                  Icons.drag_handle_rounded,
                  color: entry.accent,
                  size: 26,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(AppI18n i18n) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              i18n.t('toolbox.hub.page.title'),
              style: Theme.of(
                context,
              ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Align(
            alignment: Alignment.centerRight,
            child: _ToolboxEditToggle(
              i18n: i18n,
              editing: _editing,
              onTap: _editing ? _exitEditMode : _enterEditMode,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildIntroPanel(AppI18n i18n) {
    return ToolboxIntroPanel(
      title: _editing
          ? i18n.t('toolbox.hub.intro.title_editing')
          : i18n.t('toolbox.hub.intro.title_idle'),
      summary: _editing
          ? i18n.t('toolbox.hub.intro.summary_editing')
          : i18n.t('toolbox.hub.intro.summary_idle'),
      details: _editing
          ? i18n.t('toolbox.hub.intro.details_editing')
          : i18n.t('toolbox.hub.intro.details_idle'),
      highlights: <String>[
        i18n.t('toolbox.hub.intro.highlight_edit'),
        i18n.t('toolbox.hub.intro.highlight_reorder'),
        i18n.t('toolbox.hub.intro.highlight_shortcuts'),
        i18n.t('toolbox.hub.intro.highlight_restorable'),
      ],
      helpTooltip: i18n.t('toolbox.hub.intro.help_tooltip'),
    );
  }

  void _enterEditMode() {
    setState(() {
      _editing = true;
      _layoutDragActive = false;
      _quickDragActive = false;
    });
  }

  void _exitEditMode() {
    setState(() {
      _editing = false;
      _layoutDragActive = false;
      _quickDragActive = false;
    });
  }

  void _openEntry(ToolboxEntryData entry) {
    final state = ref.read(appStateProvider);
    if (!ensureModuleRouteAccess(
      context,
      state: state,
      moduleId: entry.moduleId,
    )) {
      return;
    }
    if (entry.moduleId == ModuleIds.toolboxLifeTools) {
      setState(() {
        _editing = false;
        _layoutDragActive = false;
        _quickDragActive = false;
        _activeEntry = entry;
      });
      return;
    }
    pushModuleRoute<void>(
      context,
      state: state,
      moduleId: entry.moduleId,
      builder: (_) => entry.pageBuilder(),
    );
  }

  void _closeActiveEntry() {
    setState(() {
      _activeEntry = null;
    });
  }

  void _setLayoutDragActive(bool value) {
    if (_layoutDragActive == value) {
      return;
    }
    setState(() {
      _layoutDragActive = value;
    });
  }

  void _setQuickDragActive(bool value) {
    if (_quickDragActive == value) {
      return;
    }
    setState(() {
      _quickDragActive = value;
    });
  }

  Future<void> _confirmRemoveEntry(
    BuildContext context,
    AppI18n i18n,
    AppState state,
    ToolboxEntryData entry,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(
            i18n.t(
              'toolbox.hub.edit.confirm_remove_title',
              params: <String, Object?>{'title': entry.title},
            ),
          ),
          content: Text(i18n.t('toolbox.hub.edit.confirm_remove_desc')),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(i18n.t('cancel')),
            ),
            FilledButton.tonalIcon(
              onPressed: () => Navigator.of(context).pop(true),
              icon: const Icon(Icons.visibility_off_rounded),
              label: Text(i18n.t('toolbox.hub.edit.remove_action')),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !context.mounted) {
      return;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    final quickIndex = state.toolboxLayoutState.quick.indexOf(entry.moduleId);
    state.hideToolboxEntry(entry.moduleId);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 3),
        dismissDirection: DismissDirection.horizontal,
        behavior: SnackBarBehavior.floating,
        showCloseIcon: true,
        content: Text(
          i18n.t(
            'toolbox.hub.edit.snackbar_hidden',
            params: <String, Object?>{'title': entry.title},
          ),
        ),
        action: SnackBarAction(
          label: i18n.t('toolbox.hub.edit.snackbar_restore'),
          onPressed: () {
            if (!mounted || !state.toolboxLayoutState.isHidden(entry.moduleId)) {
              return;
            }
            state.restoreToolboxEntry(entry.moduleId);
            if (quickIndex >= 0) {
              final pins = state.toolboxLayoutState.quick.toList();
              pins.insert(quickIndex.clamp(0, pins.length), entry.moduleId);
              state.setToolboxQuickEntries(pins);
            }
          },
        ),
      ),
    );
  }
}

class _ToolboxEditToggle extends StatelessWidget {
  const _ToolboxEditToggle({
    required this.i18n,
    required this.editing,
    required this.onTap,
  });

  final AppI18n i18n;
  final bool editing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ToolboxSelectablePill(
      selected: editing,
      tint: colorScheme.primary,
      onTap: onTap,
      tooltip: editing
          ? i18n.t('toolbox.hub.edit.toggle_exit')
          : i18n.t('toolbox.hub.edit.toggle_enter'),
      leading: Icon(
        editing ? Icons.close_rounded : Icons.dashboard_customize_rounded,
        size: 18,
      ),
      label: Text(
        editing
            ? i18n.t('toolbox.hub.edit.toggle_exit')
            : i18n.t('toolbox.hub.edit.toggle_enter'),
      ),
    );
  }
}

class _ToolboxPageWidth extends StatelessWidget {
  const _ToolboxPageWidth({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: ToolboxUiTokens.contentMaxWidth,
        ),
        child: child,
      ),
    );
  }
}

class _ToolboxLayoutSummaryCard extends StatelessWidget {
  const _ToolboxLayoutSummaryCard({
    required this.i18n,
    required this.visibleEntries,
    required this.hiddenEntries,
  });

  final AppI18n i18n;
  final List<ToolboxEntryData> visibleEntries;
  final List<ToolboxEntryData> hiddenEntries;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return ToolboxSurfaceCard(
      padding: const EdgeInsets.all(16),
      radius: ToolboxUiTokens.sectionPanelRadius,
      color: colorScheme.surfaceContainerLowest,
      borderColor: colorScheme.outlineVariant.withValues(alpha: 0.78),
      shadowOpacity: 0.05,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer.withValues(alpha: 0.62),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: colorScheme.primary.withValues(alpha: 0.16),
                  ),
                ),
                child: Icon(Icons.tune_rounded, color: colorScheme.primary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  i18n.t('toolbox.hub.edit.section_title'),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              _ToolboxLayoutStatusChip(
                icon: Icons.visibility_rounded,
                label: i18n.t('toolbox.hub.edit.status_visible'),
                value: '${visibleEntries.length}',
                tint: colorScheme.primary,
              ),
              _ToolboxLayoutStatusChip(
                icon: Icons.visibility_off_rounded,
                label: i18n.t('toolbox.hub.edit.status_hidden'),
                value: '${hiddenEntries.length}',
                tint: hiddenEntries.isEmpty
                    ? colorScheme.outline
                    : colorScheme.tertiary,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            i18n.t('toolbox.hub.edit.layout_instructions'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }
}

class _ToolboxLayoutActions extends StatelessWidget {
  const _ToolboxLayoutActions({
    required this.i18n,
    required this.state,
    required this.hiddenEntries,
    required this.dragActive,
    required this.onExit,
  });

  final AppI18n i18n;
  final AppState state;
  final List<ToolboxEntryData> hiddenEntries;
  final bool dragActive;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: <Widget>[
        FilledButton.icon(
          onPressed: dragActive ? null : onExit,
          icon: const Icon(Icons.close_rounded),
          label: Text(i18n.t('toolbox.hub.edit.exit_button')),
        ),
        OutlinedButton.icon(
          key: const ValueKey<String>('toolbox_restore_entries_button'),
          onPressed: hiddenEntries.isEmpty
              ? null
              : () => _showRestoreSheet(context, i18n, state, hiddenEntries),
          icon: const Icon(Icons.add_circle_outline_rounded),
          label: Text(i18n.t('toolbox.hub.edit.restore_button')),
        ),
        TextButton.icon(
          onPressed: () => state.resetToolboxLayout(),
          icon: const Icon(Icons.restart_alt_rounded),
          label: Text(i18n.t('toolbox.hub.edit.reset_button')),
        ),
      ],
    );
  }
}

class _ToolboxLayoutStatusChip extends StatelessWidget {
  const _ToolboxLayoutStatusChip({
    required this.icon,
    required this.label,
    required this.value,
    required this.tint,
  });

  final IconData icon;
  final String label;
  final String value;
  final Color tint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Semantics(
      label: '$label $value',
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tint.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(ToolboxUiTokens.pillRadius),
          border: Border.all(color: tint.withValues(alpha: 0.22)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 16, color: tint),
              const SizedBox(width: 6),
              Text(
                label,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                value,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: tint,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyToolboxLayoutPanel extends StatelessWidget {
  const _EmptyToolboxLayoutPanel({
    required this.i18n,
    required this.hiddenEntries,
    this.onEdit,
  });

  final AppI18n i18n;
  final List<ToolboxEntryData> hiddenEntries;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ToolboxSurfaceCard(
      color: colorScheme.surfaceContainerLowest,
      borderColor: colorScheme.outlineVariant,
      shadowOpacity: 0.04,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: colorScheme.primaryContainer.withValues(alpha: 0.58),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(Icons.inventory_2_outlined, color: colorScheme.primary),
          ),
          const SizedBox(height: 12),
          Text(
            i18n.t('toolbox.hub.edit.empty_title'),
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          Text(
            hiddenEntries.isEmpty
                ? i18n.t('toolbox.hub.edit.empty_desc_no_hidden')
                : i18n.t('toolbox.hub.edit.empty_desc_has_hidden'),
          ),
          if (hiddenEntries.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            ToolboxInfoPill(
              text: i18n.t(
                'toolbox.hub.edit.empty_hidden_count',
                params: <String, Object?>{'count': '${hiddenEntries.length}'},
              ),
              accent: colorScheme.tertiary,
              backgroundColor: colorScheme.tertiaryContainer.withValues(
                alpha: 0.36,
              ),
              textColor: colorScheme.onSurface,
            ),
          ],
          if (onEdit != null && hiddenEntries.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: onEdit,
              icon: const Icon(Icons.dashboard_customize_rounded),
              label: Text(i18n.t('toolbox.hub.edit.empty_edit_button')),
            ),
          ],
        ],
      ),
    );
  }
}

void _showRestoreSheet(
  BuildContext context,
  AppI18n i18n,
  AppState state,
  List<ToolboxEntryData> hiddenEntries,
) {
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    constraints: const BoxConstraints(
      maxWidth: ToolboxUiTokens.contentMaxWidth,
    ),
    builder: (context) {
      final theme = Theme.of(context);
      return SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          children: <Widget>[
            Text(
              i18n.t('toolbox.hub.edit.restore_section_title'),
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            ToolboxSurfaceCard(
              padding: const EdgeInsets.all(12),
              radius: ToolboxUiTokens.cardRadius,
              color: theme.colorScheme.surfaceContainerLow,
              borderColor: theme.colorScheme.outlineVariant,
              shadowOpacity: 0,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(
                    Icons.info_outline_rounded,
                    size: 20,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      i18n.t('toolbox.hub.edit.restore_notice'),
                      style: theme.textTheme.bodySmall?.copyWith(height: 1.35),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            for (final entry in hiddenEntries)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: ToolboxSurfaceCard(
                  padding: EdgeInsets.zero,
                  radius: ToolboxUiTokens.cardRadius,
                  color: theme.colorScheme.surfaceContainerLowest,
                  borderColor: entry.accent.withValues(alpha: 0.2),
                  shadowColor: entry.accent,
                  shadowOpacity: 0.04,
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    leading: CircleAvatar(
                      backgroundColor: entry.accent.withValues(alpha: 0.16),
                      foregroundColor: entry.accent,
                      child: Icon(entry.icon),
                    ),
                    title: Text(entry.title),
                    subtitle: Text(entry.subtitle),
                    onTap: () {
                      state.restoreToolboxEntry(entry.moduleId);
                      Navigator.of(context).pop();
                    },
                    trailing: Icon(
                      Icons.add_circle_outline_rounded,
                      semanticLabel: i18n.t('toolbox.hub.edit.restore_action'),
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}
