import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/module_system/module_id.dart';
import '../../i18n/app_i18n.dart';
import '../../models/study_sense_snapshot.dart';
import '../../models/word_entry.dart';
import '../../state/app_state.dart';
import '../../state/app_state_provider.dart';
import '../modal_helpers.dart';
import '../module/module_access.dart';

const recommendedReadingTargets = 4;

typedef ReadingCandidate = ({
  WordEntry entry,
  ({String session, String snapshot, int position})? pinned,
});

typedef _ReadingIdentity = (int, String);

_ReadingIdentity _identityFor(WordEntry entry) =>
    (entry.wordbookId, entry.stableIdentityKey);

class _SelectedReadingWord {
  _SelectedReadingWord.pending(WordEntry entry)
    : identity = _identityFor(entry),
      entry = entry,
      target = null;

  _SelectedReadingWord.resolved(StudySenseSnapshot sense)
    : identity = (sense.wordbookId, sense.identity),
      entry = null,
      target = sense;

  final _ReadingIdentity identity;
  final WordEntry? entry;
  final StudySenseSnapshot? target;
}

class ReadingWordSource {
  const ReadingWordSource({
    required this.label,
    required this.count,
    required this.load,
    this.scopeIsCurrent,
    this.refresh,
  });

  final String label;
  final int count;
  final Future<List<ReadingCandidate>> Function(int offset, int limit) load;
  final bool Function()? scopeIsCurrent;
  final ReadingWordSource Function()? refresh;

  bool get isCurrent => scopeIsCurrent?.call() ?? true;

  ReadingWordSource refreshed() => refresh?.call() ?? this;

  factory ReadingWordSource.entries(String label, List<WordEntry> entries) =>
      ReadingWordSource(
        label: label,
        count: entries.length,
        load: (offset, limit) async => [
          for (final entry in entries.skip(offset).take(limit))
            (entry: entry, pinned: null),
        ],
      );

  factory ReadingWordSource.current(AppState state, AppI18n i18n) {
    scope() => (
      state.selectedWordbook?.id,
      state.selectedWordbook?.wordCount,
      state.selectedWordbookLoaded,
      state.wordsVersion,
      state.searchMode,
      state.searchQuery,
      state.searchQuery.isEmpty ? null : state.wordbookSearchRevision,
    );
    final captured = scope();
    bool isCurrent() => !state.isDisposed && scope() == captured;
    return ReadingWordSource(
      label: i18n.t('reading.source.current'),
      count: state.visibleWordCount,
      scopeIsCurrent: isCurrent,
      refresh: () => ReadingWordSource.current(state, i18n),
      load: (offset, limit) async {
        if (!isCurrent()) throw StateError('Reading scope changed');
        return [
          for (final word in state.getVisibleWordsPage(
            limit: limit,
            offset: offset,
          ))
            (entry: word, pinned: null),
        ];
      },
    );
  }
}

class ReadingSelectionPage extends ConsumerStatefulWidget {
  const ReadingSelectionPage({
    super.key,
    required this.sources,
    this.initialTargets,
    this.initialEntries = const [],
  });

  final List<ReadingWordSource> sources;
  final List<StudySenseSnapshot>? initialTargets;
  final List<WordEntry> initialEntries;

  @override
  ConsumerState<ReadingSelectionPage> createState() =>
      _ReadingSelectionPageState();
}

class _ReadingSelectionPageState extends ConsumerState<ReadingSelectionPage> {
  static const _pageSize = 20;
  int _scope = 0, _offset = 0;
  Object? _choice;
  bool _confirming = false;
  late final _sources = [
    for (final source in widget.sources)
      widget.initialTargets != null && !source.isCurrent
          ? source.refreshed()
          : source,
  ];
  late Future<List<ReadingCandidate>> _page = _load();
  late final _selected = _initialSelection();

  List<_SelectedReadingWord> _initialSelection() {
    final distinct = <_ReadingIdentity>{};
    return [
      for (final entry in widget.initialEntries)
        if (distinct.add(_identityFor(entry)))
          _SelectedReadingWord.pending(entry),
      for (final target
          in widget.initialTargets ?? const <StudySenseSnapshot>[])
        _SelectedReadingWord.resolved(target),
    ];
  }

  ReadingWordSource get _source => _sources[_scope];
  Future<List<ReadingCandidate>> _load() => _source.isCurrent
      ? _source.load(_offset, _pageSize)
      : Future.value(const []);

  bool _available(AppState state) =>
      !state.isDisposed &&
      !state.busy &&
      !state.wordbookImportActive &&
      !state.lexiconMaintenanceActive &&
      state.isModuleEnabled(ModuleIds.studyReading);

  Future<void> _choose(ReadingCandidate candidate, AppI18n i18n) async {
    final state = ref.read(appStateProvider);
    if (_confirming ||
        _choice != null ||
        !_available(state) ||
        !_source.isCurrent) {
      return;
    }
    final route = ModalRoute.of(context);
    final choice = _choice = Object();
    final identity = _identityFor(candidate.entry);
    bool current() =>
        identical(_choice, choice) &&
        _source.isCurrent &&
        _available(state) &&
        (route?.isCurrent ?? true);
    try {
      final existing = _selected
          .where((word) => word.identity == identity)
          .map((word) => word.target)
          .firstOrNull;
      if (existing?.pinned != null && candidate.pinned == null) {
        final senses = await state.readingSenseChoices(existing!);
        if (!mounted || !current()) return;
        if (senses == null) {
          _showSourceUnavailable(i18n);
          return;
        }
        final target = await chooseReadingSense(
          context,
          i18n,
          senses,
          existing,
          manualSense: existing.withManualMeaning,
        );
        if (mounted && current() && target != null) {
          _select(candidate.entry, target);
        }
        return;
      }
      final selected = await _chooseEntrySense(
        state,
        i18n,
        candidate,
        current,
        existing: existing,
      );
      if (!mounted || !current() || selected == null) return;
      _select(candidate.entry, selected);
    } catch (_) {
      if (mounted && current()) _showSourceUnavailable(i18n);
    } finally {
      if (identical(_choice, choice)) _choice = null;
    }
  }

  Future<StudySenseSnapshot?> _chooseEntrySense(
    AppState state,
    AppI18n i18n,
    ReadingCandidate candidate,
    bool Function() current, {
    StudySenseSnapshot? existing,
  }) async {
    final pinned = candidate.pinned;
    final entry = pinned == null
        ? await state.wordDetailsForEntry(candidate.entry)
        : candidate.entry;
    if (!mounted || !current()) return null;
    if (_identityFor(entry) != _identityFor(candidate.entry) ||
        !entry.sameEntryAs(candidate.entry)) {
      throw StateError('Reading entry changed');
    }
    final senses = state.studySensesForEntry(entry);
    final target =
        senses.singleOrNull ??
        await chooseReadingSense(
          context,
          i18n,
          senses,
          existing,
          subject: [entry.word, ?state.readingSourceName(entry)].join(' · '),
          manualSense: (value) => state
              .studySensesForEntry(entry, fallbackMeaning: value)
              .singleOrNull,
        );
    return pinned == null
        ? target
        : target?.withPinned(pinned.session, pinned.snapshot, pinned.position);
  }

  Future<void> _confirmSelection(AppI18n i18n) async {
    final state = ref.read(appStateProvider);
    if (_confirming || _choice != null || !_available(state)) return;
    if (_selected.every((word) => word.entry == null)) {
      _finishSelection();
      return;
    }
    final route = ModalRoute.of(context);
    final confirmation = _choice = Object();
    bool current() =>
        identical(_choice, confirmation) &&
        _available(state) &&
        (route?.isCurrent ?? true);
    setState(() => _confirming = true);
    try {
      for (var index = 0; index < _selected.length; index++) {
        final entry = _selected[index].entry;
        if (entry == null) continue;
        final chosen = await _chooseEntrySense(state, i18n, (
          entry: entry,
          pinned: null,
        ), current);
        if (!mounted || !current() || chosen == null) return;
        _selected[index] = _SelectedReadingWord.resolved(chosen);
      }
      _finishSelection();
    } catch (_) {
      if (mounted && current()) _showSourceUnavailable(i18n);
    } finally {
      if (identical(_choice, confirmation)) _choice = null;
      if (mounted) setState(() => _confirming = false);
    }
  }

  void _finishSelection() =>
      Navigator.of(context).pop([for (final word in _selected) word.target!]);

  void _select(WordEntry entry, StudySenseSnapshot target) {
    final identity = _identityFor(entry);
    final sameWord = [
      for (final (index, value) in _selected.indexed)
        if (value.identity == identity) index,
    ];
    final sameSense = sameWord
        .where((index) => _selected[index].target?.key == target.key)
        .firstOrNull;
    final index = sameSense ?? sameWord.singleOrNull;
    final word = _SelectedReadingWord.resolved(target);
    setState(() {
      if (index == null) {
        _selected.add(word);
      } else {
        _selected[index] = word;
      }
    });
  }

  void _showSourceUnavailable(AppI18n i18n) =>
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(i18n.t('reading.create.source_unavailable'))),
      );

  void _replacePage({int? scope, int? offset, bool refresh = false}) =>
      setState(() {
        _choice = null;
        _scope = scope ?? _scope;
        if (refresh) _sources[_scope] = _source.refreshed();
        _offset = offset ?? 0;
        _page = _load();
      });

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(appStateProvider);
    ref.listen(appStateProvider.select(_available), (_, available) {
      if (!available) _choice = null;
    });
    final i18n = AppI18n(state.uiLanguage);
    final editing = widget.initialTargets != null;
    final available = _available(state) && !_confirming;
    final checkingMeanings =
        _confirming && (ModalRoute.isCurrentOf(context) ?? true);
    return Scaffold(
      appBar: AppBar(title: Text(i18n.t('reading.create.select'))),
      body: !state.isModuleEnabled(ModuleIds.studyReading)
          ? ModuleDisabledView(i18n: i18n, moduleId: ModuleIds.studyReading)
          : Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Text(i18n.t('reading.create.suggested_count')),
                    if (_selected.any((word) => word.entry != null))
                      Text(i18n.t('reading.create.confirm_inherited_meanings')),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final (index, source) in _sources.indexed)
                          ChoiceChip(
                            label: Text(
                              i18n.t(
                                'reading.create.scope_count',
                                params: {
                                  'scope': source.label,
                                  'count': source.count,
                                },
                              ),
                            ),
                            selected: index == _scope,
                            onSelected: available
                                ? (_) => _replacePage(scope: index)
                                : null,
                          ),
                      ],
                    ),
                    FilledButton(
                      onPressed: !available || (_selected.isEmpty && !editing)
                          ? null
                          : () => _confirmSelection(i18n),
                      child: Text(
                        i18n.t(
                          editing
                              ? 'reading.create.apply_selection'
                              : 'reading.create.edit_selected',
                          params: {'count': _selected.length},
                        ),
                      ),
                    ),
                    if (checkingMeanings) const LinearProgressIndicator(),
                    _candidatePage(i18n, state, available),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _candidatePage(AppI18n i18n, AppState state, bool available) {
    if (!_source.isCurrent) {
      return TextButton(
        onPressed: available ? () => _replacePage(refresh: true) : null,
        child: Text(i18n.t('reading.create.refresh_scope')),
      );
    }
    return FutureBuilder<List<ReadingCandidate>>(
      future: _page,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const LinearProgressIndicator();
        }
        if (!snapshot.hasData) {
          return TextButton(
            onPressed: () => _replacePage(offset: _offset),
            child: Text(i18n.t('reading.library.load_failed')),
          );
        }
        final candidates = snapshot.data!;
        final selections = <_ReadingIdentity, List<_SelectedReadingWord>>{};
        for (final selected in _selected) {
          (selections[selected.identity] ??= []).add(selected);
        }
        return Column(
          children: [
            if (candidates.isEmpty) Text(i18n.t('ai.usage.no_words')),
            for (final candidate in candidates)
              _candidateTile(
                candidate,
                i18n,
                state,
                available,
                selections[_identityFor(candidate.entry)] ?? const [],
              ),
            OverflowBar(
              children: [
                if (_offset > 0)
                  TextButton(
                    onPressed: available
                        ? () => _replacePage(offset: _offset - _pageSize)
                        : null,
                    child: Text(i18n.t('ai.usage.previous_page')),
                  ),
                if (_offset + candidates.length < _source.count)
                  TextButton(
                    onPressed: available
                        ? () => _replacePage(offset: _offset + _pageSize)
                        : null,
                    child: Text(i18n.t('ai.usage.next_page')),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _candidateTile(
    ReadingCandidate candidate,
    AppI18n i18n,
    AppState state,
    bool available,
    List<_SelectedReadingWord> selection,
  ) {
    final targets = [for (final word in selection) ?word.target];
    final meaning = targets.isEmpty
        ? candidate.entry.summaryMeaningText
        : targets.map((target) => target.meaning).join(' · ');
    final sourceName =
        targets.firstOrNull?.sourceName ??
        state.readingSourceName(candidate.entry);
    final detail = [
      ?sourceName,
      if (meaning.trim().isNotEmpty) meaning,
    ].join('\n');
    return ListTile(
      leading: Checkbox(
        value: selection.isNotEmpty,
        semanticLabel: [candidate.entry.word, ?sourceName].join(' · '),
        onChanged: !available
            ? null
            : (checked) {
                if (checked == true) {
                  _choose(candidate, i18n);
                } else if (!_confirming) {
                  setState(() {
                    _choice = null;
                    _selected.removeWhere(
                      (word) => word.identity == _identityFor(candidate.entry),
                    );
                  });
                }
              },
      ),
      title: Text(candidate.entry.word),
      subtitle: detail.isEmpty
          ? null
          : Text(detail, maxLines: 4, overflow: TextOverflow.ellipsis),
      onTap: available ? () => _choose(candidate, i18n) : null,
    );
  }
}

Future<StudySenseSnapshot?> chooseReadingSense(
  BuildContext context,
  AppI18n i18n,
  List<StudySenseSnapshot> choices,
  StudySenseSnapshot? selected, {
  required StudySenseSnapshot? Function(String) manualSense,
  String? subject,
}) async {
  if (choices.isEmpty) {
    final input = await showTextPromptDialog(
      context: context,
      title: i18n.t('reading.create.enter_meaning'),
      subtitle: subject,
      initialValue: selected?.meaning ?? '',
    );
    return input == null || input.isEmpty ? null : manualSense(input);
  }
  return showModalBottomSheet<StudySenseSnapshot>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (context) => ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.all(16),
      children: [
        Text(i18n.t('ai.usage.choose_sense')),
        if (subject != null) Text(subject),
        for (final sense in choices)
          ListTile(
            title: Text(sense.meaning),
            selected:
                sense.key == selected?.key &&
                sense.meaning == selected?.meaning,
            onTap: () => Navigator.of(context).pop(sense),
          ),
      ],
    ),
  );
}
