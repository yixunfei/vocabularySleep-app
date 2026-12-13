import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/module_system/module_id.dart';
import '../../i18n/app_i18n.dart';
import '../../models/reading_draft.dart';
import '../../models/reading_material.dart';
import '../../models/reading_progress.dart';
import '../../models/study_sense_snapshot.dart';
import '../../models/word_entry.dart';
import '../../repositories/reading_library_store.dart';
import '../../services/ai/ai_assistant_gateway.dart';
import '../../services/ai/ai_assistant_models.dart';
import '../../services/learning/local_reading_template.dart';
import '../../services/learning/reading_generation.dart';
import '../../state/app_state.dart';
import '../../state/app_state_provider.dart';
import '../ai/ai_study_provider.dart';
import '../module/module_access.dart';
import 'reading_create_options.dart';
import 'reading_labels.dart';
import 'reading_reader_page.dart';
import 'reading_selection_page.dart';

Future<void> openReadingCreation(
  BuildContext context, {
  required AppState state,
  required List<ReadingWordSource> sources,
  List<WordEntry> initialEntries = const [],
}) async {
  final targets = await pushModuleRoute<List<StudySenseSnapshot>>(
    context,
    state: state,
    moduleId: ModuleIds.studyReading,
    builder: (_) =>
        ReadingSelectionPage(sources: sources, initialEntries: initialEntries),
  );
  if (!context.mounted ||
      targets == null ||
      state.wordbookImportActive ||
      state.lexiconMaintenanceActive ||
      state.busy) {
    return;
  }
  await pushModuleRoute<void>(
    context,
    state: state,
    moduleId: ModuleIds.studyReading,
    builder: (_) => ReadingCreatePage(
      draft: ReadingDraft(targets: targets),
      sources: sources,
    ),
  );
}

Future<void> openReadingDraft(
  BuildContext context, {
  required AppState state,
  String? id,
}) async {
  final record = state.readingLibrary.loadDraft(id: id);
  if (record == null) throw StateError('Reading draft was removed');
  final draft = ReadingDraft.decode(record.payload);
  await pushModuleRoute<void>(
    context,
    state: state,
    moduleId: ModuleIds.studyReading,
    builder: (_) => ReadingCreatePage(draft: draft, revision: record.version),
  );
}

enum _TargetAction { up, down, remove, meaning, addMeaning }

class ReadingCreatePage extends ConsumerStatefulWidget {
  const ReadingCreatePage({
    super.key,
    required this.draft,
    this.sources,
    this.revision,
  });

  final ReadingDraft draft;
  final List<ReadingWordSource>? sources;
  final ReadingDraftRevision? revision;

  @override
  ConsumerState<ReadingCreatePage> createState() => _ReadingCreatePageState();
}

class _ReadingCreatePageState extends ConsumerState<ReadingCreatePage> {
  late ReadingDraft _draft = widget.draft;
  late ReadingDraftRevision? _revision = widget.revision;
  int _batch = 0;
  bool _leaving = false;
  bool _editing = false;
  bool _showCurrent = false;
  AiCancellationToken? _confirmation;
  AiCancellationToken? _request;
  String? _error;

  String _languageFor(StudySenseSnapshot target) =>
      target.language == 'und' ? _draft.language : target.language;

  List<(String, List<StudySenseSnapshot>)> get _batches {
    final groups = <String, List<StudySenseSnapshot>>{};
    for (final target in _draft.targets) {
      (groups[_languageFor(target)] ??= []).add(target);
    }
    return [
      for (final MapEntry(key: language, value: targets) in groups.entries)
        for (var offset = 0; offset < targets.length; offset += 6)
          (language, targets.skip(offset).take(6).toList()),
    ];
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _revision == null) _store(_draft);
    });
  }

  bool get _enabled =>
      ref.read(appStateProvider).isModuleEnabled(ModuleIds.studyReading);

  bool _creationAvailable(AppState state) =>
      state.isModuleEnabled(ModuleIds.studyReading) &&
      !state.busy &&
      !state.wordbookImportActive;

  bool _canEdit(AppState state) =>
      !_leaving && _request == null && _creationAvailable(state);

  void _store(ReadingDraft draft) {
    if (_leaving || !_enabled) return;
    try {
      _revision = ref
          .read(appStateProvider)
          .readingLibrary
          .saveDraft(draft.encode(), previous: _revision);
    } on ReadingDraftConflict {
      setState(() => _error = 'reading.create.draft_conflict');
    } catch (_) {
      setState(() => _error = 'reading.library.write_failed');
    }
  }

  void _cancelGeneration() {
    _confirmation?.cancel();
    _confirmation = null;
    _request?.cancel();
    _request = null;
  }

  void _change(ReadingDraft draft) {
    setState(() {
      _cancelGeneration();
      _draft = draft;
      if (_batch >= _batches.length) _batch = 0;
      _error = null;
    });
    _store(draft);
  }

  ReadingGeneration _generation(
    (String, List<StudySenseSnapshot>) batch,
    AppI18n i18n,
  ) => ReadingGeneration(
    targets: batch.$2,
    language: batch.$1,
    translationLanguage: _draft.translationLanguage.isEmpty
        ? i18n.languageCode
        : _draft.translationLanguage,
    genre: _draft.genre,
    level: _draft.level,
    length: _draft.length,
    topic: _draft.topic,
    topicPreset: _draft.topicPreset,
  );

  Future<void> _generate(
    AppI18n i18n, {
    bool fresh = false,
    bool useLocal = false,
  }) async {
    final state = ref.read(appStateProvider);
    if (_confirmation != null || !_canEdit(state) || _batches.isEmpty) {
      return;
    }
    final connection = useLocal
        ? null
        : ref.read(aiStudyProvider)?.onlineConnection;
    final generation = _generation(_batches[_batch], i18n);
    final draft = _draft;
    final request = AiCancellationToken();
    _confirmation = request;
    final confirmed = await confirmReadingGeneration(
      context,
      i18n,
      generation,
      service: connection?.model,
      endpoint: connection?.endpoint,
    );
    if (!identical(_confirmation, request)) return;
    _confirmation = null;
    if (!mounted ||
        _leaving ||
        confirmed != true ||
        !identical(draft, _draft) ||
        !_creationAvailable(state)) {
      return;
    }
    setState(() {
      _request = request;
      _error = null;
    });
    try {
      AiAssistantResponse? response;
      if (connection != null) {
        final controller = ref.read(aiStudyProvider);
        if (controller == null) {
          throw const AiAssistantException(
            AiAssistantErrorKind.connectionChanged,
          );
        }
        response = await controller.complete(
          generation.request(),
          cancellation: request,
          bypassCache: fresh,
          confirmedConnection: connection,
        );
      }
      if (!mounted ||
          !identical(request, _request) ||
          request.isCancelled ||
          !_creationAvailable(state)) {
        return;
      }
      // The connection can change after the transport releases the request.
      if (connection != null &&
          ref.read(aiStudyProvider)?.isCurrentOnlineConnection(connection) !=
              true) {
        throw const AiAssistantException(
          AiAssistantErrorKind.connectionChanged,
        );
      }
      if (response?.localTextKey != null) {
        throw const AiAssistantException(AiAssistantErrorKind.unavailable);
      }
      final material = response == null
          ? generateLocalReading(generation)
          : generation.decode(response.text);
      if (material == null) {
        setState(() => _error = 'reading.create.local_unavailable');
      } else {
        _showCurrent = false;
        _change(_draft.stagePreview(material, generation.previewRequestKey));
      }
    } catch (error) {
      if (mounted && identical(request, _request) && !request.isCancelled) {
        setState(
          () => _error = switch (error) {
            AiAssistantException(
              kind: AiAssistantErrorKind.connectionChanged,
            ) =>
              'ai.connection_changed',
            AiAssistantException(kind: AiAssistantErrorKind.rateLimited) =>
              'ai.rate_limited',
            _ => 'ai.failed',
          },
        );
      }
    } finally {
      if (mounted && identical(request, _request)) {
        setState(() => _request = null);
      }
    }
  }

  @override
  void dispose() {
    _cancelGeneration();
    super.dispose();
  }

  void _cancelOnExit(bool didPop, void result) {
    if (!didPop) return;
    _leaving = true;
    _cancelGeneration();
  }

  bool _matchesPreview(
    (String, List<StudySenseSnapshot>) batch,
    ReadingMaterial material,
    String? requestKey,
    AppI18n i18n,
  ) {
    final (language, targets) = batch;
    // Dictionary examples retain their source language; the request key still
    // tracks changes to the selected generation language.
    if (requestKey == null ||
        (material.source != ReadingMaterialSource.dictionary &&
            language != material.language) ||
        targets.length != material.targets.length) {
      return false;
    }
    for (final (index, target) in targets.indexed) {
      final previous = material.targets[index];
      if (target.key != previous.key ||
          target.pinned != previous.pinned ||
          target.word != previous.word ||
          target.meaning != previous.meaning) {
        return false;
      }
    }
    return requestKey == _generation(batch, i18n).previewRequestKey;
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(appStateProvider);
    ref.listen(appStateProvider.select(_creationAvailable), (_, available) {
      // A completed import or maintenance task still requires new consent.
      if (!available) _cancelGeneration();
    });
    final online = ref.watch(aiStudyProvider)?.isEnabled == true;
    final i18n = AppI18n(state.uiLanguage);
    final busy = _request != null;
    final canEdit = _canEdit(state);
    final batches = _batches;
    final pending = _draft.candidate;
    final viewingCandidate = pending != null && !_showCurrent;
    final preview = viewingCandidate ? pending.material : _draft.preview;
    final requestKey = viewingCandidate
        ? pending.requestKey
        : _draft.previewRequestKey;
    final previewsCurrentBatch =
        preview != null &&
        batches.isNotEmpty &&
        _matchesPreview(batches[_batch], preview, requestKey, i18n);
    final page = Scaffold(
      appBar: AppBar(title: Text(i18n.t('reading.create.title'))),
      body: !_enabled
          ? ModuleDisabledView(i18n: i18n, moduleId: ModuleIds.studyReading)
          : Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (batches.length == 1)
                      Text(
                        i18n.t(
                          'reading.create.scope_count',
                          params: {
                            'scope': readingLanguageLabel(
                              i18n,
                              batches.single.$1,
                            ),
                            'count': batches.single.$2.length,
                          },
                        ),
                      ),
                    if (batches.length > 1)
                      for (final (index, (language, targets))
                          in batches.indexed)
                        ChoiceChip(
                          selected: index == _batch,
                          onSelected: busy
                              ? null
                              : (_) => setState(() => _batch = index),
                          label: Text(
                            i18n.t(
                              'reading.create.batch',
                              params: {
                                'index': index + 1,
                                'count': targets.length,
                                'language': readingLanguageLabel(
                                  i18n,
                                  language,
                                ),
                              },
                            ),
                          ),
                        ),
                    OutlinedButton.icon(
                      onPressed: canEdit
                          ? () => _chooseTargets(state, i18n)
                          : null,
                      icon: const Icon(Icons.checklist_outlined),
                      label: Text(i18n.t('reading.create.edit_targets')),
                    ),
                    ReadingCreateOptions(
                      i18n: i18n,
                      draft: _draft,
                      enabled: canEdit,
                      onChange: _change,
                    ),
                    if (batches.isNotEmpty)
                      for (final target in batches[_batch].$2)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(target.word),
                          subtitle: Text(
                            [target.meaning, ?target.sourceName].join('\n'),
                          ),
                          trailing: PopupMenuButton<_TargetAction>(
                            enabled: canEdit,
                            onSelected: (action) {
                              if (action == _TargetAction.meaning ||
                                  action == _TargetAction.addMeaning) {
                                _editMeaning(
                                  state,
                                  i18n,
                                  target,
                                  adding: action == _TargetAction.addMeaning,
                                );
                              } else {
                                _editTarget(target, action);
                              }
                            },
                            itemBuilder: (_) => [
                              PopupMenuItem(
                                value: _TargetAction.meaning,
                                child: Text(i18n.t('ai.usage.choose_sense')),
                              ),
                              PopupMenuItem(
                                value: _TargetAction.addMeaning,
                                child: Text(
                                  i18n.t('reading.create.add_meaning'),
                                ),
                              ),
                              PopupMenuItem(
                                value: _TargetAction.up,
                                child: Text(i18n.t('reading.create.move_up')),
                              ),
                              PopupMenuItem(
                                value: _TargetAction.down,
                                child: Text(i18n.t('reading.create.move_down')),
                              ),
                              PopupMenuItem(
                                value: _TargetAction.remove,
                                child: Text(i18n.t('delete')),
                              ),
                            ],
                          ),
                        ),
                    if (busy) ...[
                      const LinearProgressIndicator(),
                      TextButton(
                        onPressed: () => _change(_draft),
                        child: Text(i18n.t('ai.cancel')),
                      ),
                    ] else
                      FilledButton(
                        onPressed: batches.isEmpty || !canEdit
                            ? null
                            : () => _generate(
                                i18n,
                                fresh: _draft.preview != null,
                              ),
                        child: Text(
                          i18n.t(
                            previewsCurrentBatch
                                ? 'reading.create.regenerate'
                                : 'reading.create.generate',
                          ),
                        ),
                      ),
                    if (_error case final error?)
                      Semantics(liveRegion: true, child: Text(i18n.t(error))),
                    if (online && !busy && batches.isNotEmpty)
                      TextButton(
                        onPressed: canEdit
                            ? () => _generate(i18n, useLocal: true)
                            : null,
                        child: Text(i18n.t('reading.create.use_local')),
                      ),
                    if (pending != null) _previewChoices(i18n),
                    if (preview != null)
                      _preview(
                        i18n,
                        preview,
                        previousBatch: !previewsCurrentBatch,
                        candidate: viewingCandidate,
                      ),
                  ],
                ),
              ),
            ),
    );
    return PopScope<void>(onPopInvokedWithResult: _cancelOnExit, child: page);
  }

  Future<void> _chooseTargets(AppState state, AppI18n i18n) async {
    if (_editing || !_canEdit(state)) return;
    _editing = true;
    try {
      final draft = _draft;
      final targets = await pushModuleRoute<List<StudySenseSnapshot>>(
        context,
        state: state,
        moduleId: ModuleIds.studyReading,
        builder: (_) => ReadingSelectionPage(
          sources: widget.sources ?? [ReadingWordSource.current(state, i18n)],
          initialTargets: draft.targets,
        ),
      );
      if (!mounted ||
          targets == null ||
          !identical(_draft, draft) ||
          !_canEdit(state)) {
        return;
      }
      _change(draft.copyWith(targets: targets, preview: draft.preview));
    } finally {
      _editing = false;
    }
  }

  Future<void> _editMeaning(
    AppState state,
    AppI18n i18n,
    StudySenseSnapshot target, {
    required bool adding,
  }) async {
    if (_editing || !_canEdit(state)) return;
    _editing = true;
    try {
      final draft = _draft;
      final choices = await state.readingSenseChoices(target);
      if (!mounted || !_canEdit(state) || !identical(draft, _draft)) return;
      if (choices == null) {
        _showSenseMessage(i18n, 'reading.create.source_unavailable');
        return;
      }
      final otherKeys = {
        for (final value in draft.targets)
          if (adding || !identical(value, target)) value.key,
      };
      final availableChoices = choices
          .where((sense) => !otherKeys.contains(sense.key))
          .toList();
      if (adding && availableChoices.isEmpty) {
        _showSenseMessage(i18n, 'reading.create.no_other_meanings');
        return;
      }
      if (choices.isNotEmpty && availableChoices.isEmpty) return;
      final sense = await chooseReadingSense(
        context,
        i18n,
        availableChoices,
        adding ? null : target,
        manualSense: target.withManualMeaning,
      );
      if (!mounted ||
          sense == null ||
          !_canEdit(state) ||
          !identical(draft, _draft)) {
        return;
      }
      final targets = draft.targets.toList();
      final index = targets.indexOf(target);
      if (adding) {
        targets.insert(index + 1, sense);
      } else {
        targets[index] = sense;
      }
      _change(draft.copyWith(targets: targets, preview: draft.preview));
    } catch (_) {
      if (mounted && _canEdit(state)) {
        _showSenseMessage(i18n, 'reading.create.source_unavailable');
      }
    } finally {
      _editing = false;
    }
  }

  void _showSenseMessage(AppI18n i18n, String key) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(i18n.t(key))));

  void _editTarget(StudySenseSnapshot target, _TargetAction action) {
    if (!_canEdit(ref.read(appStateProvider))) return;
    final values = _draft.targets.toList();
    final index = values.indexOf(target);
    if (index < 0) return;
    if (action == _TargetAction.remove) {
      values.removeAt(index);
    } else {
      final language = _languageFor(target);
      bool sameLanguage(StudySenseSnapshot other) =>
          _languageFor(other) == language;
      final next = action == _TargetAction.up
          ? values.lastIndexWhere(sameLanguage, index - 1)
          : values.indexWhere(sameLanguage, index + 1);
      if (next < 0) return;
      values[index] = values[next];
      values[next] = target;
    }
    _change(_draft.copyWith(targets: values, preview: _draft.preview));
  }

  String? _savedPreviewId(AppState state, ReadingMaterial material) {
    try {
      return state.readingLibrary.savedIdFor(material);
    } catch (_) {
      // Saved state may be temporarily unreadable during maintenance.
      return null;
    }
  }

  Widget _previewChoices(AppI18n i18n) => Wrap(
    spacing: 8,
    children: [
      for (final (current, label) in [
        (true, i18n.t('reading.create.current_preview')),
        (false, i18n.t('reading.create.candidate_preview')),
      ])
        ChoiceChip(
          label: Text(label),
          selected: _showCurrent == current,
          onSelected: (_) => setState(() => _showCurrent = current),
        ),
    ],
  );

  Future<void> _openPreview(
    ReadingMaterial material, {
    required bool candidate,
  }) async {
    final state = ref.read(appStateProvider);
    SavedReading? saved;
    try {
      final store = state.readingLibrary;
      final id = store.savedIdFor(material);
      if (id != null) saved = store.load(id);
    } catch (_) {
      // The draft can still be read without opening the library.
    }
    await pushModuleRoute<void>(
      context,
      state: state,
      moduleId: ModuleIds.studyReading,
      builder: (_) => ReadingReaderPage(
        saved: !candidate && saved != null,
        savePreview: candidate
            ? (progress) => _saveCandidate(material, opened: progress)
            : null,
        reading: !candidate && saved != null
            ? saved
            : (
                material: material,
                title: material.title,
                progress: saved?.progress ?? ReadingProgress(),
              ),
      ),
    );
    if (mounted) setState(() {});
  }

  Widget _preview(
    AppI18n i18n,
    ReadingMaterial material, {
    required bool previousBatch,
    required bool candidate,
  }) {
    final covered = material.coveredTargets;
    final missing = [
      for (final (index, target) in material.targets.indexed)
        if (!covered.contains(index)) target,
    ];
    final state = ref.read(appStateProvider);
    final saved = !candidate && _savedPreviewId(state, material) != null;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (previousBatch) Text(i18n.t('reading.create.previous_preview')),
            Text(material.title, style: Theme.of(context).textTheme.titleLarge),
            Text(
              readingMaterialLabel(
                i18n,
                language: material.language,
                genre: material.genre,
                source: material.source,
              ),
            ),
            if (material.translationLanguage case final language?)
              Text(readingTranslationLabel(i18n, language)),
            Text(
              i18n.t(
                'reading.create.coverage',
                params: {
                  'covered': covered.length,
                  'count': material.targets.length,
                },
              ),
            ),
            if (missing.isNotEmpty) ...[
              Text(
                i18n.t(
                  'reading.create.partial',
                  params: {
                    'words': missing.map((target) => target.word).join('、'),
                  },
                ),
              ),
              for (final target in missing) Text(readingTargetLabel(target)),
            ],
            if (material.paragraphs.any(
              (p) => p.spans.any((s) => s.unverifiedTarget != null),
            ))
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text(i18n.t('reading.create.check_forms')),
                children: [
                  for (final (position, paragraph)
                      in material.paragraphs.indexed)
                    for (final (index, span) in paragraph.spans.indexed)
                      if (span.unverifiedTarget case final target?)
                        ListTile(
                          title: Text(span.text),
                          subtitle: Text(
                            '${material.targets[target].word} · ${material.targets[target].meaning}',
                          ),
                          trailing: IconButton(
                            tooltip: i18n.t('reading.create.confirm_form'),
                            icon: const Icon(Icons.check),
                            onPressed: _request != null
                                ? null
                                : () => _confirmForm(
                                    material,
                                    position,
                                    index,
                                    target,
                                    candidate: candidate,
                                  ),
                          ),
                        ),
                ],
              ),
            for (final paragraph in material.paragraphs)
              SelectableText(paragraph.text),
            if (material.questions.isEmpty)
              Text(i18n.t('reading.reader.no_questions')),
            for (final question in material.questions) Text(question.prompt),
            OutlinedButton(
              onPressed: () => _openPreview(material, candidate: candidate),
              child: Text(i18n.t('reading.create.open_preview')),
            ),
            FilledButton(
              onPressed: saved || (candidate && !_canEdit(state))
                  ? null
                  : () => _savePreview(material, candidate: candidate),
              child: Text(
                i18n.t(saved ? 'reading.create.saved' : 'reading.reader.save'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _savePreview(ReadingMaterial material, {required bool candidate}) {
    try {
      if (candidate) {
        _saveCandidate(material);
      } else {
        ref.read(appStateProvider).readingLibrary.save(material);
        setState(() => _error = null);
      }
    } on ReadingDraftConflict {
      setState(() => _error = 'reading.create.draft_conflict');
    } catch (_) {
      setState(() => _error = 'reading.library.write_failed');
    }
  }

  SavedReading _saveCandidate(
    ReadingMaterial material, {
    ReadingProgress? opened,
  }) {
    if (!mounted) throw const ReadingDraftConflict();
    final state = ref.read(appStateProvider);
    if (!_canEdit(state)) throw StateError('Reading draft cannot be saved now');
    final store = state.readingLibrary;
    if (_draft.candidate?.material.id != material.id) {
      final savedId = _draft.preview?.digest == material.digest
          ? store.savedIdFor(material)
          : null;
      if (savedId != null) return store.load(savedId)!;
      throw const ReadingDraftConflict();
    }
    final committed = store.saveDraftCandidate(
      _draft,
      previous: _revision,
      opened: opened,
    );
    setState(() {
      _draft = committed.draft;
      _revision = committed.version;
      _showCurrent = false;
      _error = null;
    });
    return committed.reading;
  }

  void _confirmForm(
    ReadingMaterial material,
    int position,
    int span,
    int target, {
    required bool candidate,
  }) {
    final paragraphs = material.paragraphs.toList();
    final old = paragraphs[position];
    final spans = old.spans.toList();
    spans[span] = ReadingSpan(spans[span].text, target: target);
    paragraphs[position] = ReadingParagraph(
      spans,
      translation: old.translation,
    );
    final updated = ReadingMaterial(
      id: const Uuid().v4(),
      createdAt: DateTime.now(),
      source: material.source,
      title: material.title,
      language: material.language,
      genre: material.genre,
      translationLanguage: material.translationLanguage,
      targets: material.targets,
      paragraphs: paragraphs,
      questions: material.questions,
    );
    _change(
      candidate
          ? _draft.copyWith(
              candidate: (
                material: updated,
                requestKey: _draft.candidate!.requestKey,
              ),
            )
          : _draft.copyWith(
              previewRequestKey: _draft.previewRequestKey,
              preview: updated,
            ),
    );
  }
}
