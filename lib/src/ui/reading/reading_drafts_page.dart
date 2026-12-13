import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/module_system/module_id.dart';
import '../../i18n/app_i18n.dart';
import '../../repositories/reading_library_store.dart';
import '../../state/app_state.dart';
import '../../state/app_state_provider.dart';
import '../module/module_access.dart';
import 'reading_create_page.dart';

class ReadingDraftsPage extends ConsumerStatefulWidget {
  const ReadingDraftsPage({super.key});

  @override
  ConsumerState<ReadingDraftsPage> createState() => _ReadingDraftsPageState();
}

class _ReadingDraftsPageState extends ConsumerState<ReadingDraftsPage> {
  static const _pageSize = 20;
  int _offset = 0;
  String? _error;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(appStateProvider);
    final i18n = AppI18n(state.uiLanguage);
    return Scaffold(
      appBar: AppBar(title: Text(i18n.t('reading.create.drafts'))),
      body: !state.isModuleEnabled(ModuleIds.studyReading)
          ? ModuleDisabledView(i18n: i18n, moduleId: ModuleIds.studyReading)
          : Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: _list(i18n),
              ),
            ),
    );
  }

  Widget _list(AppI18n i18n) {
    final List<ReadingDraftListItem> rows;
    try {
      rows = ref
          .read(appStateProvider)
          .readingLibrary
          .listDrafts(offset: _offset, limit: _pageSize + 1);
    } catch (_) {
      return Center(
        child: TextButton(
          onPressed: () => setState(() {}),
          child: Text(i18n.t('reading.library.load_failed')),
        ),
      );
    }
    return ListView(
      key: ValueKey(_offset),
      padding: const EdgeInsets.all(16),
      children: [
        if (_error case final error?)
          Semantics(liveRegion: true, child: Text(i18n.t(error))),
        if (rows.isEmpty) Text(i18n.t('reading.create.drafts_empty')),
        for (final row in rows.take(_pageSize)) _tile(i18n, row),
        OverflowBar(
          children: [
            if (_offset > 0)
              TextButton(
                onPressed: () => setState(() => _offset -= _pageSize),
                child: Text(i18n.t('ai.usage.previous_page')),
              ),
            if (rows.length > _pageSize)
              TextButton(
                onPressed: () => setState(() => _offset += _pageSize),
                child: Text(i18n.t('ai.usage.next_page')),
              ),
          ],
        ),
      ],
    );
  }

  Widget _tile(AppI18n i18n, ReadingDraftListItem row) {
    final words = row.words.join(' · ');
    final title =
        row.title ?? (words.isEmpty ? i18n.t('reading.create.drafts') : words);
    return ListTile(
      title: Text(title),
      subtitle: Text(
        [
          if (row.title != null && words.isNotEmpty) words,
          ?row.sourceName,
          i18n.t(
            'reading.create.draft_target_count',
            params: {'count': row.targetCount},
          ),
        ].join('\n'),
      ),
      onTap: () => _open(row.version.id),
      trailing: IconButton(
        tooltip: i18n.t('reading.create.discard_draft'),
        icon: const Icon(Icons.delete_outline),
        onPressed: () => _discard(i18n, row.version, title),
      ),
    );
  }

  Future<void> _open(String id) async {
    try {
      await openReadingDraft(
        context,
        state: ref.read(appStateProvider),
        id: id,
      );
      if (mounted) setState(() => _error = null);
    } catch (_) {
      if (mounted) setState(() => _error = 'reading.library.operation_failed');
    }
  }

  Future<void> _discard(
    AppI18n i18n,
    ReadingDraftRevision version,
    String title,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(i18n.t('reading.create.discard_draft')),
        content: Text(
          i18n.t(
            'reading.create.discard_draft_confirm',
            params: {'title': title},
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(i18n.t('ai.cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(i18n.t('delete')),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    try {
      final state = ref.read(appStateProvider);
      if (!state.isModuleEnabled(ModuleIds.studyReading)) return;
      final store = state.readingLibrary;
      store.deleteDraft(version);
      final stepBack = _offset > 0 && _offset >= store.draftCount;
      setState(() {
        if (stepBack) _offset -= _pageSize;
        _error = null;
      });
    } on ReadingDraftConflict {
      setState(() => _error = 'reading.create.draft_conflict');
    } catch (_) {
      setState(() => _error = 'reading.library.operation_failed');
    }
  }
}
