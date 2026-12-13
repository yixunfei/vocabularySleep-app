import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/module_system/module_id.dart';
import '../../i18n/app_i18n.dart';
import '../../models/study_sense_snapshot.dart';
import '../../models/word_entry.dart';
import '../../state/app_state.dart';
import '../../state/app_state_provider.dart';
import '../pages/practice_session_launch_page.dart';
import '../pages/practice_session_page.dart';
import 'reading_practice_preview.dart';

typedef _ReadingPracticeOptions = ({
  List<ReadingPracticeRange> ranges,
  List<StudySenseSnapshot> unavailable,
});

class ReadingPracticeAction extends ConsumerStatefulWidget {
  const ReadingPracticeAction({
    super.key,
    required this.i18n,
    required this.isReaderOpen,
    required this.targets,
  });

  final AppI18n i18n;
  final bool Function() isReaderOpen;
  final List<StudySenseSnapshot> targets;

  @override
  ConsumerState<ReadingPracticeAction> createState() =>
      _ReadingPracticeActionState();
}

class _ReadingPracticeActionState extends ConsumerState<ReadingPracticeAction> {
  bool _busy = false;
  String? _error;

  bool get _readerIsOpen => mounted && widget.isReaderOpen();

  bool _allowed(AppState state) =>
      _readerIsOpen &&
      !state.busy &&
      !state.wordbookImportActive &&
      !state.lexiconMaintenanceActive &&
      state.isModuleEnabled(ModuleIds.practice);

  Future<_ReadingPracticeOptions?> _resolveTargets(
    AppState state,
    List<StudySenseSnapshot> targets,
    bool Function() checkPreview,
  ) async {
    final bySource =
        <
          (String, String)?,
          ({String? title, Map<Object, ReadingPracticeEntry> entries})
        >{};
    final unavailable = <StudySenseSnapshot>[];
    for (final target in targets) {
      ReadingPracticeSource? resolved;
      try {
        resolved = await state.resolveReadingPracticeSource(target);
      } catch (_) {
        // Each source is validated independently; the reader stays usable.
      }
      if (!checkPreview()) return null;
      if (resolved == null) {
        unavailable.add(target);
        continue;
      }
      final pinned = target.pinned;
      final source = pinned == null ? null : (pinned.session, pinned.snapshot);
      final range = bySource[source] ??= (
        title: resolved.originalSessionTitle,
        entries: {},
      );
      final entry = resolved.entry;
      final key = pinned?.position ?? entry.id ?? entry.stableIdentityKey;
      final group = range.entries[key] ??= (entry: entry, senses: []);
      if (!group.senses.any(
        (sense) =>
            sense.key == target.key &&
            sense.language == target.language &&
            sense.meaning == target.meaning,
      )) {
        group.senses.add(target);
      }
    }
    return (
      ranges: [
        for (final range in bySource.values)
          (
            originalSessionTitle: range.title,
            entries: range.entries.values.toList(growable: false),
          ),
      ],
      unavailable: unavailable,
    );
  }

  Future<void> _preview() async {
    final state = ref.read(appStateProvider);
    if (_busy || !_allowed(state)) return;
    final i18n = widget.i18n;
    final targets = List<StudySenseSnapshot>.of(widget.targets);
    bool sameMarks() => listEquals(targets, widget.targets);
    bool isCurrent() => _allowed(state) && sameMarks();
    bool checkPreview() {
      if (!_allowed(state)) return false;
      if (sameMarks()) return true;
      setState(() => _error = 'reading.practice.marked_changed');
      return false;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final options = await _resolveTargets(state, targets, checkPreview);
      if (!mounted || options == null || !checkPreview()) return;
      setState(() => _busy = false);
      final selected = await showDialog<ReadingPracticeRange>(
        context: context,
        builder: (_) => ReadingPracticePreview(
          i18n: i18n,
          ranges: options.ranges,
          unavailable: options.unavailable,
        ),
      );
      if (selected == null || !checkPreview()) return;
      setState(() => _busy = true);
      final title = i18n.t('reading.practice.title');
      final included = [for (final group in selected.entries) ...group.senses];
      if (included.first.pinned == null) {
        final canonical = state.supportsPinnedPracticeContent;
        final words = <WordEntry>[];
        for (final group in selected.entries) {
          var word = group.entry;
          if (!canonical) {
            for (final sense in group.senses) {
              final current = await state.resolveReadingPracticeWord(sense);
              if (!checkPreview()) return;
              if (current == null) {
                setState(() => _error = 'reading.practice.unavailable');
                return;
              }
              word = current;
            }
          }
          words.add(word);
        }
        if (!mounted || !checkPreview()) return;
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => PracticeSessionLaunchPage(
              words: words,
              title: title,
              sourceIsCurrent: isCurrent,
              currentReadingTargets: canonical ? included : null,
            ),
          ),
        );
      } else {
        final checkpoint = await state.launchFrozenReadingPractice(
          targets: included,
          title: title,
          requestId: const Uuid().v4(),
          isCurrent: isCurrent,
        );
        if (!mounted || !checkPreview()) return;
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => PracticeSessionPage.pinned(checkpoint),
          ),
        );
      }
    } on ReadingPracticeSourceUnavailable {
      if (_readerIsOpen) {
        setState(() => _error = 'reading.practice.unavailable');
      }
    } catch (_) {
      if (_readerIsOpen) {
        setState(() => _error = 'reading.library.operation_failed');
      }
    } finally {
      if (_readerIsOpen) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(appStateProvider);
    if (widget.targets.isEmpty || !state.isModuleEnabled(ModuleIds.practice)) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton.icon(
          icon: const Icon(Icons.fitness_center_outlined),
          onPressed: _busy || !_allowed(state) ? null : _preview,
          label: Text(widget.i18n.t('reading.practice.title')),
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_error case final error?)
          Semantics(liveRegion: true, child: Text(widget.i18n.t(error))),
      ],
    );
  }
}
