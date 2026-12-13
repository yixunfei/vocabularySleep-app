import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/module_system/module_id.dart';
import '../../i18n/app_i18n.dart';
import '../../models/reading_draft.dart';
import '../../models/reading_progress.dart';
import '../../models/word_entry.dart';
import '../../services/learning/dictionary_reading.dart';
import '../../state/app_state.dart';
import '../../state/app_state_provider.dart';
import '../module/module_access.dart';
import '../reading/reading_reader_page.dart';
import 'ai_settings_page.dart';
import 'ai_sense_coach_page.dart';
import 'ai_study_provider.dart';
import 'ai_word_usage_card.dart';

class AiWordUsagePage extends ConsumerStatefulWidget {
  const AiWordUsagePage({super.key, required this.entry});

  final WordEntry entry;

  @override
  ConsumerState<AiWordUsagePage> createState() => _AiWordUsagePageState();
}

class _AiWordUsagePageState extends ConsumerState<AiWordUsagePage> {
  late final _senses = ref
      .read(appStateProvider)
      .studySensesForEntry(widget.entry);
  late int? _selected = _senses.length == 1 ? 0 : null;

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(
      ref.watch(appStateProvider.select((s) => s.uiLanguage)),
    );
    final hasAssistant = ref.watch(aiStudyProvider) != null;
    final readingEnabled = ref.watch(
      appStateProvider.select((s) => s.isModuleEnabled(ModuleIds.studyReading)),
    );
    final selected = _selected;
    return Scaffold(
      appBar: AppBar(
        title: Text(i18n.t('ai.usage.title')),
        actions: [
          if (hasAssistant)
            IconButton(
              tooltip: i18n.t('ai.settings.title'),
              icon: const Icon(Icons.settings_outlined),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const AiSettingsPage()),
              ),
            ),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (_senses.isEmpty) Text(i18n.t('ai.usage.no_meaning')),
              if (_senses.length > 1) _senseSelector(i18n, selected),
              if (selected != null) ...[
                AiWordUsageCard(
                  key: ValueKey(selected),
                  i18n: i18n,
                  sense: _senses[selected],
                ),
                if (readingEnabled && _senses[selected].example != null)
                  OutlinedButton.icon(
                    onPressed: () {
                      final material = dictionaryReading(_senses[selected]);
                      if (material == null) return;
                      pushModuleRoute<void>(
                        context,
                        state: ref.read(appStateProvider),
                        moduleId: ModuleIds.studyReading,
                        builder: (_) => ReadingReaderPage(
                          reading: (
                            material: material,
                            title: material.title,
                            progress: ReadingProgress(),
                          ),
                          saved: false,
                        ),
                      );
                    },
                    icon: const Icon(Icons.menu_book_outlined),
                    label: Text(i18n.t('reading.reader.open_example')),
                  ),
                if (readingEnabled)
                  TextButton.icon(
                    onPressed: () => _collect(i18n, selected),
                    icon: const Icon(Icons.bookmark_add_outlined),
                    label: Text(i18n.t('reading.source.collect')),
                  ),
                if (hasAssistant) ...[
                  OutlinedButton(
                    onPressed: () => _openCoach(selected, reviewing: false),
                    child: Text(i18n.t('ai.capability.explain')),
                  ),
                  TextButton(
                    onPressed: () => _openCoach(selected, reviewing: true),
                    child: Text(i18n.t('ai.sense.sentence')),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _openCoach(int index, {required bool reviewing}) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              AiSenseCoachPage(sense: _senses[index], reviewing: reviewing),
        ),
      );

  void _collect(AppI18n i18n, int index) {
    final state = ref.read(appStateProvider);
    if (!ensureModuleRouteAccess(
      context,
      state: state,
      moduleId: ModuleIds.studyReading,
    )) {
      return;
    }
    final String message;
    try {
      final store = state.readingLibrary;
      final existing = store.loadDraft();
      final draft = existing == null
          ? ReadingDraft(targets: const [])
          : ReadingDraft.decode(existing.payload);
      final sense = _senses[index];
      if (!draft.targets.any((target) => target.key == sense.key)) {
        store.saveDraft(
          draft
              .copyWith(
                targets: [...draft.targets, sense],
                preview: draft.preview,
              )
              .encode(),
          previous: existing?.version,
        );
      }
      message = 'reading.source.collected';
    } catch (_) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(i18n.t('reading.library.operation_failed'))),
      );
      return;
    }
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(i18n.t(message))));
  }

  Widget _senseSelector(AppI18n i18n, int? selected) => ExpansionTile(
    title: Text(i18n.t('ai.usage.choose_sense')),
    initiallyExpanded: selected == null,
    children: [
      for (var index = 0; index < _senses.length; index++)
        ListTile(
          title: Text(_senses[index].meaning),
          selected: selected == index,
          onTap: () => setState(() => _selected = index),
        ),
    ],
  );
}
