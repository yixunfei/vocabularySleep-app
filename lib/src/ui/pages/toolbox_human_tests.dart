import 'dart:async';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:record/record.dart';
import 'package:sensors_plus/sensors_plus.dart';

import '../../i18n/app_i18n.dart';
import '../../services/app_log_service.dart';
import '../../services/audio_player_source_helper.dart';
import '../../services/toolbox_human_balance_controller.dart';
import '../../services/toolbox_audio_volume_service.dart';
import '../../state/app_state_provider.dart';
import '../widgets/section_header.dart';
import 'toolbox_tool_shell.dart';

part 'toolbox_human_tests_action.dart';
part 'toolbox_human_tests_aim.dart';
part 'toolbox_human_tests_aim_widgets.dart';
part 'toolbox_human_tests_attention.dart';
part 'toolbox_human_tests_auditory.dart';
part 'toolbox_human_tests_auditory_lab.dart';
part 'toolbox_human_tests_balance.dart';
part 'toolbox_human_tests_balance_stage.dart';
part 'toolbox_human_tests_balance_widgets.dart';
part 'toolbox_human_tests_bimanual.dart';
part 'toolbox_human_tests_bimanual_bounce.dart';
part 'toolbox_human_tests_bimanual_climb.dart';
part 'toolbox_human_tests_bimanual_fullscreen.dart';
part 'toolbox_human_tests_bimanual_plans.dart';
part 'toolbox_human_tests_bimanual_report.dart';
part 'toolbox_human_tests_bimanual_rhythm.dart';
part 'toolbox_human_tests_bimanual_rhythm_widgets.dart';
part 'toolbox_human_tests_bimanual_settings.dart';
part 'toolbox_human_tests_bimanual_stage.dart';
part 'toolbox_human_tests_bimanual_trace.dart';
part 'toolbox_human_tests_bimanual_trace_painter.dart';
part 'toolbox_human_tests_cognition.dart';
part 'toolbox_human_tests_dialog.dart';
part 'toolbox_human_tests_drag_tracking.dart';
part 'toolbox_human_tests_drag_tracking_course.dart';
part 'toolbox_human_tests_drag_tracking_feedback.dart';
part 'toolbox_human_tests_dynamic_vision.dart';
part 'toolbox_human_tests_dynamic_vision_parts.dart';
part 'toolbox_human_tests_dynamic_vision_ui.dart';
part 'toolbox_human_tests_entries.dart';
part 'toolbox_human_tests_hand_eye.dart';
part 'toolbox_human_tests_hand_eye_fullscreen.dart';
part 'toolbox_human_tests_hand_eye_joystick.dart';
part 'toolbox_human_tests_hand_eye_parts.dart';
part 'toolbox_human_tests_hand_eye_reports.dart';
part 'toolbox_human_tests_hand_eye_settings.dart';
part 'toolbox_human_tests_hand_eye_stage.dart';
part 'toolbox_human_tests_memory.dart';
part 'toolbox_human_tests_number_memory.dart';
part 'toolbox_human_tests_number_memory_models.dart';
part 'toolbox_human_tests_number_memory_view.dart';
part 'toolbox_human_tests_number_memory_widgets.dart';
part 'toolbox_human_tests_reaction.dart';
part 'toolbox_human_tests_reaction_report.dart';
part 'toolbox_human_tests_scaffold.dart';
part 'toolbox_human_tests_shared.dart';
part 'toolbox_human_tests_switching.dart';
part 'toolbox_human_tests_time_perception.dart';
part 'toolbox_human_tests_typing.dart';
part 'toolbox_human_tests_typing_copy.dart';
part 'toolbox_human_tests_typing_data.dart';
part 'toolbox_human_tests_typing_widgets.dart';
part 'toolbox_human_tests_verbal_memory.dart';
part 'toolbox_human_tests_verbal_memory_data.dart';
part 'toolbox_human_tests_verbal_memory_models.dart';
part 'toolbox_human_tests_verbal_memory_view.dart';
part 'toolbox_human_tests_verbal_memory_widgets.dart';
part 'toolbox_human_tests_visual.dart';
part 'toolbox_human_tests_visual_memory.dart';
part 'toolbox_human_tests_visual_memory_widgets.dart';
part 'toolbox_human_tests_visual_search.dart';
part 'toolbox_human_tests_visual_widgets.dart';

class HumanTestsToolPage extends StatelessWidget {
  const HumanTestsToolPage({super.key});

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    return ToolboxToolPage(
      title: i18n.t('toolbox.hub.entry.tests.title'),
      subtitle: i18n.t('toolbox.hub.entry.tests.subtitle'),
      showPageHeader: false,
      appBarActions: [
        IconButton(
          tooltip: i18n.t(
            'inline.ui.pages.toolbox_human_tests.test_hub_7a77cf',
          ),
          icon: const Icon(Icons.help_outline_rounded),
          onPressed: () => showDialog<void>(
            context: context,
            builder: (context) => _HumanDialog(
              title: Text(
                i18n.t('inline.ui.pages.toolbox_human_tests.test_hub_7a77cf'),
              ),
              content: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    i18n.t(
                      'inline.ui.pages.toolbox_human_tests.a_set_of_quick_tests_for_reaction_memory_visual_search_h_42d9fd',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    i18n.t(
                      'inline.ui.pages.toolbox_human_tests.choose_a_test_to_begin_results_stay_on_this_screen_for_q_215aaa',
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(
                    MaterialLocalizations.of(context).closeButtonLabel,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
      child: const _HumanTestsHub(),
    );
  }
}

class _HumanTestsHub extends StatefulWidget {
  const _HumanTestsHub();

  @override
  State<_HumanTestsHub> createState() => _HumanTestsHubState();
}

class _HumanTestsHubState extends State<_HumanTestsHub> {
  static List<String> _storedEntryOrder = const <String>[];
  static Set<String> _storedQuickEntryIds = const <String>{};

  List<String> _entryOrder = const <String>[];
  List<String> _previewEntryOrder = const <String>[];
  Set<String> _quickEntryIds = const <String>{};
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  final GlobalKey _quickDockLayoutKey = GlobalKey();
  String? _draggingEntryId;
  String? _hoveredEntryId;
  bool _quickTargetActive = false;

  @override
  void initState() {
    super.initState();
    _entryOrder = List<String>.from(_storedEntryOrder);
    _previewEntryOrder = List<String>.from(_storedEntryOrder);
    _quickEntryIds = Set<String>.from(_storedQuickEntryIds);
  }

  void _persistLayout() {
    _storedEntryOrder = List<String>.from(_entryOrder);
    _storedQuickEntryIds = Set<String>.from(_quickEntryIds);
  }

  static bool _sameStringList(List<String> a, List<String> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i += 1) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }

  late Map<String, _HumanTestEntry> _catalog;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    _catalog = {for (final entry in _humanTestEntries(i18n)) entry.id: entry};
  }

  List<String> _normalizeEntryOrder(Iterable<String> preferred) => {
    ...preferred.where(_catalog.containsKey),
    ..._catalog.keys,
  }.toList(growable: false);

  static const _defaultOrder = <String>[
    'reaction',
    'visual_memory',
    'dynamic_vision',
    'balance',
    'joystick',
    'hand_eye',
    'color_vision',
    'sequence_memory',
    'chimp',
    'stroop',
    'bimanual',
    'luck',
    'time_perception',
    'aim',
    'visual_search',
    'number_memory',
    'verbal_memory',
    'tap_speed',
    'auditory',
    'acoustic_experiment',
    'dual_task',
    'calculation',
    'sustained_attention',
    'fine_drag',
    'typing',
  ];

  List<_HumanTestEntry> _orderedEntries() {
    final normalizedCommittedIds = _normalizeEntryOrder(
      _entryOrder.isEmpty ? _defaultOrder : _entryOrder,
    );

    if (_draggingEntryId == null) {
      if (_entryOrder.isEmpty ||
          normalizedCommittedIds.length != _entryOrder.length ||
          !_sameStringList(normalizedCommittedIds, _entryOrder)) {
        _entryOrder = normalizedCommittedIds;
        _persistLayout();
      }
      if (_previewEntryOrder.isEmpty ||
          _previewEntryOrder.length != normalizedCommittedIds.length ||
          !_sameStringList(_previewEntryOrder, normalizedCommittedIds)) {
        _previewEntryOrder = List<String>.from(normalizedCommittedIds);
      }
      return normalizedCommittedIds
          .map((id) => _catalog[id]!)
          .toList(growable: false);
    }

    final previewSource = _previewEntryOrder.isEmpty
        ? normalizedCommittedIds
        : _previewEntryOrder;
    final normalizedPreviewIds = _normalizeEntryOrder(previewSource);
    return normalizedPreviewIds
        .map((id) => _catalog[id]!)
        .toList(growable: false);
  }

  List<_HumanTestEntry> _quickEntries(List<_HumanTestEntry> orderedEntries) {
    final normalizedQuickIds = _quickEntryIds
        .where(_catalog.containsKey)
        .toSet();
    if (normalizedQuickIds.length != _quickEntryIds.length) {
      _quickEntryIds = normalizedQuickIds;
      _persistLayout();
    }
    return orderedEntries
        .where((entry) => normalizedQuickIds.contains(entry.id))
        .toList(growable: false);
  }

  void _startDrag(String entryId) {
    setState(() {
      _previewEntryOrder = List<String>.from(_entryOrder);
      _draggingEntryId = entryId;
      _hoveredEntryId = entryId;
      _quickTargetActive = false;
    });
  }

  void _endDrag({bool accepted = false}) {
    if (_draggingEntryId == null &&
        _hoveredEntryId == null &&
        !_quickTargetActive &&
        _previewEntryOrder.isEmpty) {
      return;
    }
    final quickEntryId = _quickTargetActive ? _draggingEntryId : null;
    final shouldAddQuickEntry =
        quickEntryId != null && !_quickEntryIds.contains(quickEntryId);
    final shouldCommit =
        accepted || !_sameStringList(_previewEntryOrder, _entryOrder);
    final nextOrder = _previewEntryOrder.isEmpty
        ? List<String>.from(_entryOrder)
        : List<String>.from(_previewEntryOrder);
    setState(() {
      if (shouldAddQuickEntry) {
        _quickEntryIds = <String>{..._quickEntryIds, quickEntryId};
      }
      if (shouldCommit) {
        _entryOrder = nextOrder;
        _previewEntryOrder = List<String>.from(nextOrder);
      } else {
        _previewEntryOrder = List<String>.from(_entryOrder);
      }
      _draggingEntryId = null;
      _hoveredEntryId = null;
      _quickTargetActive = false;
    });
    if (shouldCommit || shouldAddQuickEntry) {
      _persistLayout();
    }
  }

  void _previewMoveEntry(String draggedId, String targetId) {
    if (draggedId == targetId || _hoveredEntryId == targetId) {
      return;
    }
    setState(() {
      final nextOrder = List<String>.from(_previewEntryOrder);
      final oldIndex = nextOrder.indexOf(draggedId);
      final targetIndex = nextOrder.indexOf(targetId);
      if (oldIndex < 0 || targetIndex < 0) {
        return;
      }
      nextOrder.removeAt(oldIndex);
      nextOrder.insert(targetIndex, draggedId);
      _previewEntryOrder = nextOrder;
      _hoveredEntryId = targetId;
    });
  }

  bool _quickDockContains(Offset globalPosition) {
    final renderObject = _quickDockLayoutKey.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) {
      return false;
    }
    final localPosition = renderObject.globalToLocal(globalPosition);
    return (Offset.zero & renderObject.size).contains(localPosition);
  }

  void _handleEntryDragPosition(String entryId, Offset globalPosition) {
    final shouldActivate =
        !_quickEntryIds.contains(entryId) && _quickDockContains(globalPosition);
    if (_quickTargetActive == shouldActivate) {
      return;
    }
    setState(() => _quickTargetActive = shouldActivate);
  }

  void _addQuickEntry(String entryId) {
    setState(() {
      _quickEntryIds = <String>{..._quickEntryIds, entryId};
      _previewEntryOrder = List<String>.of(_entryOrder);
      _draggingEntryId = null;
      _hoveredEntryId = null;
      _quickTargetActive = false;
    });
    _persistLayout();
  }

  void _removeQuickEntry(String entryId) {
    setState(() {
      final nextIds = <String>{..._quickEntryIds}..remove(entryId);
      _quickEntryIds = nextIds;
    });
    _persistLayout();
  }

  void _showAddQuickEntrySheet(
    BuildContext context,
    AppI18n i18n,
    List<_HumanTestEntry> entries,
  ) {
    final availableEntries = entries
        .where((entry) => !_quickEntryIds.contains(entry.id))
        .toList(growable: false);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: BoxConstraints(
        maxWidth: 600,
        maxHeight: MediaQuery.sizeOf(context).height * .85,
      ),
      builder: (context) {
        final theme = Theme.of(context);
        final colorScheme = theme.colorScheme;
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
            children: <Widget>[
              Text(
                i18n.t('inline.plan294.life_hub.add_quick_tool_881c5f49'),
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                i18n.t(
                  'inline.ui.pages.toolbox_human_tests.choose_common_tests_for_the_top_bar_or_drag_a_card_upwar_90f049',
                ),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 12),
              if (availableEntries.isEmpty)
                _HumanPanel(
                  child: Text(
                    i18n.t(
                      'inline.ui.pages.toolbox_human_tests.all_tests_are_already_in_my_tools_edd94d',
                    ),
                  ),
                )
              else
                for (final entry in availableEntries)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Material(
                      color: Colors.transparent,
                      child: ListTile(
                        onTap: () {
                          _addQuickEntry(entry.id);
                          Navigator.of(context).pop();
                        },
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: BorderSide(
                            color: entry.accent.withValues(alpha: 0.20),
                          ),
                        ),
                        tileColor: entry.accent.withValues(alpha: 0.06),
                        leading: CircleAvatar(
                          backgroundColor: entry.accent.withValues(alpha: 0.16),
                          foregroundColor: entry.accent,
                          child: Icon(entry.icon),
                        ),
                        title: Text(entry.title),
                        subtitle: Text(entry.subtitle),
                        trailing: const Icon(Icons.add_circle_outline_rounded),
                      ),
                    ),
                  ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    final entries = _orderedEntries();
    final quickEntries = _quickEntries(entries);
    final matches = <_HumanTestEntry>[];
    if (_query.isNotEmpty) {
      final descriptions = <_HumanTestEntry>[];
      for (final entry in entries) {
        if (entry.title.toLowerCase().contains(_query) ||
            entry.shortTitle.toLowerCase().contains(_query)) {
          matches.add(entry);
        } else if (entry.subtitle.toLowerCase().contains(_query)) {
          descriptions.add(entry);
        }
      }
      matches.addAll(descriptions);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        TextField(
          key: const ValueKey('human_search'),
          controller: _search,
          textInputAction: TextInputAction.search,
          onChanged: (value) =>
              setState(() => _query = value.trim().toLowerCase()),
          onTapOutside: (_) => FocusScope.of(context).unfocus(),
          decoration: InputDecoration(
            hintText: i18n.t('toolbox.human.search'),
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: _search.text.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.clear_rounded),
                    tooltip: i18n.t(
                      'inline.plan295.life.clear_search.afdf6389103c',
                    ),
                    onPressed: () {
                      _search.clear();
                      setState(() => _query = '');
                      FocusScope.of(context).unfocus();
                    },
                  ),
          ),
        ),
        const SizedBox(height: 12),
        if (_query.isNotEmpty) ...[
          if (matches.isEmpty)
            _HumanPanel(child: Text(i18n.t('toolbox.human.no_match'))),
          for (final entry in matches)
            Padding(
              key: ValueKey('human_match_${entry.id}'),
              padding: const EdgeInsets.only(bottom: 12),
              child: _HumanTestEntryCard(entry: entry),
            ),
        ] else ...[
          _HumanTestQuickDock(
            layoutKey: _quickDockLayoutKey,
            i18n: i18n,
            entries: quickEntries,
            active: _quickTargetActive,
            onAddTap: () => _showAddQuickEntrySheet(context, i18n, entries),
            onAccept: _addQuickEntry,
            onRemove: _removeQuickEntry,
            onDragEntered: () {
              if (!_quickTargetActive) {
                setState(() => _quickTargetActive = true);
              }
            },
            onDragExited: () {
              if (_quickTargetActive) {
                setState(() => _quickTargetActive = false);
              }
            },
            onDragEnd: () => _endDrag(accepted: true),
          ),
          const SizedBox(height: 14),
          _HumanTestReorderGrid(
            entries: entries,
            draggingEntryId: _draggingEntryId,
            hoveredEntryId: _hoveredEntryId,
            onDragStarted: _startDrag,
            onDragEnd: _endDrag,
            onDragPosition: _handleEntryDragPosition,
            onHover: _previewMoveEntry,
          ),
        ],
      ],
    );
  }
}

class _HumanTestQuickDock extends StatelessWidget {
  const _HumanTestQuickDock({
    required this.layoutKey,
    required this.i18n,
    required this.entries,
    required this.active,
    required this.onAddTap,
    required this.onAccept,
    required this.onRemove,
    required this.onDragEntered,
    required this.onDragExited,
    required this.onDragEnd,
  });

  final Key layoutKey;
  final AppI18n i18n;
  final List<_HumanTestEntry> entries;
  final bool active;
  final VoidCallback onAddTap;
  final ValueChanged<String> onAccept;
  final ValueChanged<String> onRemove;
  final VoidCallback onDragEntered;
  final VoidCallback onDragExited;
  final VoidCallback onDragEnd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Padding(
      key: layoutKey,
      padding: EdgeInsets.zero,
      child: DragTarget<String>(
        onWillAcceptWithDetails: (details) {
          onDragEntered();
          return entries.every((entry) => entry.id != details.data);
        },
        onLeave: (_) => onDragExited(),
        onAcceptWithDetails: (details) {
          onAccept(details.data);
        },
        builder: (context, candidateData, rejectedData) {
          final highlighted = active || candidateData.isNotEmpty;
          return AnimatedContainer(
            key: const ValueKey<String>('human_tests_quick_dock'),
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[
                  colorScheme.primaryContainer.withValues(
                    alpha: highlighted ? 0.46 : 0.20,
                  ),
                  colorScheme.surfaceContainerLow,
                ],
              ),
              border: Border.all(
                color: highlighted
                    ? colorScheme.primary.withValues(alpha: 0.48)
                    : colorScheme.outlineVariant.withValues(alpha: 0.55),
              ),
              boxShadow: highlighted
                  ? <BoxShadow>[
                      BoxShadow(
                        color: colorScheme.primary.withValues(alpha: 0.10),
                        blurRadius: 20,
                        offset: const Offset(0, 10),
                      ),
                    ]
                  : <BoxShadow>[
                      BoxShadow(
                        color: colorScheme.shadow.withValues(alpha: 0.04),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: colorScheme.primary.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        Icons.widgets_rounded,
                        color: colorScheme.primary,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            i18n.t(
                              'inline.ui.pages.toolbox_human_tests.my_tools_23590a',
                            ),
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          Text(
                            entries.isEmpty
                                ? i18n.t(
                                    'inline.ui.pages.toolbox_human_tests.no_quick_tools_yet_878194',
                                  )
                                : i18n.t(
                                    'inline.ui.pages.toolbox_human_tests.add_or_drag_tests_7074f3',
                                  ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton.filledTonal(
                      key: const ValueKey<String>(
                        'human_tests_add_quick_button',
                      ),
                      onPressed: onAddTap,
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      tooltip: i18n.t(
                        'inline.plan294.life_hub.add_quick_tool_881c5f49',
                      ),
                      icon: const Icon(Icons.add_rounded),
                    ),
                  ],
                ),
                if (entries.isEmpty && highlighted)
                  Center(
                    child: Text(
                      i18n.t(
                        'inline.ui.pages.toolbox_human_tests.release_to_add_12ede1',
                      ),
                    ),
                  )
                else if (entries.isNotEmpty)
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: entries
                        .map(
                          (entry) => _HumanTestQuickTile(
                            entry: entry,
                            onRemove: () => onRemove(entry.id),
                          ),
                        )
                        .toList(growable: false),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _HumanTestQuickTile extends StatelessWidget {
  const _HumanTestQuickTile({required this.entry, required this.onRemove});

  final _HumanTestEntry entry;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey<String>('human_tests_quick_${entry.id}'),
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => entry.pageBuilder()));
        },
        onLongPress: onRemove,
        child: Ink(
          width: 84,
          height: math.max(
            68,
            42 + MediaQuery.textScalerOf(context).scale(10.5) * 2.2,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          decoration: BoxDecoration(
            color: entry.accent.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(15),
            border: Border.all(color: entry.accent.withValues(alpha: 0.18)),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(entry.icon, size: 20, color: entry.accent),
              const SizedBox(height: 4),
              Text(
                entry.shortTitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelSmall?.copyWith(
                  height: 1.05,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: colorScheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HumanTestReorderGrid extends StatefulWidget {
  const _HumanTestReorderGrid({
    required this.entries,
    required this.draggingEntryId,
    required this.hoveredEntryId,
    required this.onDragStarted,
    required this.onDragEnd,
    required this.onDragPosition,
    required this.onHover,
  });

  final List<_HumanTestEntry> entries;
  final String? draggingEntryId;
  final String? hoveredEntryId;
  final ValueChanged<String> onDragStarted;
  final void Function({bool accepted}) onDragEnd;
  final void Function(String entryId, Offset globalPosition) onDragPosition;
  final void Function(String draggedId, String targetId) onHover;

  @override
  State<_HumanTestReorderGrid> createState() => _HumanTestReorderGridState();
}

class _HumanTestReorderGridState extends State<_HumanTestReorderGrid> {
  final GlobalKey _gridKey = GlobalKey();

  String? _targetEntryIdForPosition(
    Offset localPosition,
    List<_HumanTestEntry> entries,
    int columns,
    double cardWidth,
    double cardHeight,
    double spacing,
  ) {
    if (entries.isEmpty) {
      return null;
    }
    var bestIndex = 0;
    var bestDistance = double.infinity;
    for (var index = 0; index < entries.length; index += 1) {
      final center = Offset(
        (index % columns) * (cardWidth + spacing) + cardWidth / 2,
        (index ~/ columns) * (cardHeight + spacing) + cardHeight / 2,
      );
      final distance =
          (localPosition.dx - center.dx) * (localPosition.dx - center.dx) +
          (localPosition.dy - center.dy) * (localPosition.dy - center.dy);
      if (distance < bestDistance) {
        bestDistance = distance;
        bestIndex = index;
      }
    }
    return entries[bestIndex].id;
  }

  void _handleDragPosition({
    required String draggedId,
    required Offset globalPosition,
    required List<_HumanTestEntry> entries,
    required int columns,
    required double cardWidth,
    required double cardHeight,
    required double spacing,
  }) {
    widget.onDragPosition(draggedId, globalPosition);
    final renderObject = _gridKey.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) {
      return;
    }
    final targetId = _targetEntryIdForPosition(
      renderObject.globalToLocal(globalPosition),
      entries,
      columns,
      cardWidth,
      cardHeight,
      spacing,
    );
    if (targetId == null) {
      return;
    }
    widget.onHover(draggedId, targetId);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final spacing = constraints.maxWidth < 360
            ? 8.0
            : constraints.maxWidth < 500
            ? 10.0
            : 12.0;
        final scaler = MediaQuery.textScalerOf(context);
        // Keep the drag targets and feedback aligned with the two text lines.
        final cardHeight = 118.0 + math.max(0.0, (scaler.scale(14) - 14) * 2.4);
        final columns = constraints.maxWidth < 260 ? 1 : 2;
        final cardWidth =
            (constraints.maxWidth - spacing * (columns - 1)) / columns;
        final rowCount = (widget.entries.length / columns).ceil();
        final height = rowCount * cardHeight + (rowCount - 1) * spacing;

        final isReordering = widget.draggingEntryId != null;
        return SizedBox(
          key: _gridKey,
          height: height,
          child: Stack(
            clipBehavior: Clip.none,
            children: <Widget>[
              for (var index = 0; index < widget.entries.length; index += 1)
                AnimatedPositioned(
                  key: ValueKey<String>(
                    'human_tests_grid_slot_${widget.entries[index].id}',
                  ),
                  duration: Duration(milliseconds: isReordering ? 150 : 0),
                  curve: Curves.easeOutCubic,
                  left: (index % columns) * (cardWidth + spacing),
                  top: (index ~/ columns) * (cardHeight + spacing),
                  width: cardWidth,
                  height: cardHeight,
                  child: DragTarget<String>(
                    onWillAcceptWithDetails: (details) {
                      widget.onHover(details.data, widget.entries[index].id);
                      return true;
                    },
                    onMove: (details) {
                      widget.onHover(details.data, widget.entries[index].id);
                    },
                    builder: (context, candidateData, rejectedData) {
                      return _HumanTestDraggableEntryCard(
                        entry: widget.entries[index],
                        dragging:
                            widget.draggingEntryId == widget.entries[index].id,
                        highlighted:
                            (widget.hoveredEntryId ==
                                    widget.entries[index].id ||
                                candidateData.isNotEmpty) &&
                            widget.draggingEntryId != widget.entries[index].id,
                        onDragStarted: () =>
                            widget.onDragStarted(widget.entries[index].id),
                        onDragPosition: (globalPosition) => _handleDragPosition(
                          draggedId: widget.entries[index].id,
                          globalPosition: globalPosition,
                          entries: widget.entries,
                          columns: columns,
                          cardWidth: cardWidth,
                          cardHeight: cardHeight,
                          spacing: spacing,
                        ),
                        onDragEnd: widget.onDragEnd,
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _HumanTestDraggableEntryCard extends StatefulWidget {
  const _HumanTestDraggableEntryCard({
    required this.entry,
    required this.dragging,
    required this.highlighted,
    required this.onDragStarted,
    required this.onDragPosition,
    required this.onDragEnd,
  });

  final _HumanTestEntry entry;
  final bool dragging;
  final bool highlighted;
  final VoidCallback onDragStarted;
  final ValueChanged<Offset> onDragPosition;
  final void Function({bool accepted}) onDragEnd;

  @override
  State<_HumanTestDraggableEntryCard> createState() =>
      _HumanTestDraggableEntryCardState();
}

class _HumanTestDraggableEntryCardState
    extends State<_HumanTestDraggableEntryCard> {
  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 160.0;
        return SizedBox(
          key: ValueKey<String>('human_tests_entry_${widget.entry.id}'),
          width: double.infinity,
          height: double.infinity,
          child: LongPressDraggable<String>(
            data: widget.entry.id,
            delay: const Duration(milliseconds: 360),
            dragAnchorStrategy: childDragAnchorStrategy,
            maxSimultaneousDrags: 1,
            onDragStarted: () {
              HapticFeedback.selectionClick();
              widget.onDragStarted();
            },
            onDragUpdate: (details) =>
                widget.onDragPosition(details.globalPosition),
            onDragEnd: (details) =>
                widget.onDragEnd(accepted: details.wasAccepted),
            feedback: SizedBox(
              width: width,
              height: constraints.maxHeight,
              child: IgnorePointer(
                child: _HumanTestEntryCard(
                  entry: widget.entry,
                  compact: true,
                  dragging: true,
                ),
              ),
            ),
            childWhenDragging: Opacity(
              opacity: 0.34,
              child: _HumanTestEntryCard(
                entry: widget.entry,
                compact: true,
                highlighted: false,
              ),
            ),
            child: _HumanTestEntryCard(
              entry: widget.entry,
              compact: true,
              highlighted: widget.highlighted,
              dragging: widget.dragging,
            ),
          ),
        );
      },
    );
  }
}
