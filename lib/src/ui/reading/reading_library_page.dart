import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/module_system/module_id.dart';
import '../../i18n/app_i18n.dart';
import '../../models/reading_progress.dart';
import '../../repositories/reading_library_store.dart';
import '../../state/app_state.dart';
import '../../state/app_state_provider.dart';
import '../modal_helpers.dart';
import '../module/module_access.dart';
import 'reading_labels.dart';
import 'reading_reader_page.dart';
import 'reading_create_page.dart';
import 'reading_drafts_page.dart';
import 'reading_selection_page.dart';

class ReadingLibraryPage extends ConsumerStatefulWidget {
  const ReadingLibraryPage({super.key});

  @override
  ConsumerState<ReadingLibraryPage> createState() => _ReadingLibraryPageState();
}

class _ReadingLibraryPageState extends ConsumerState<ReadingLibraryPage> {
  final _scroll = ScrollController();
  final _search = TextEditingController();
  ReadingStatus? _status;
  ReadingLibraryOrder _order = ReadingLibraryOrder.newest;
  int _offset = 0;
  bool _failed = false;

  @override
  void dispose() {
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(appStateProvider);
    final i18n = AppI18n(state.uiLanguage);
    final enabled = state.isModuleEnabled(ModuleIds.studyReading);
    return Scaffold(
      appBar: AppBar(
        title: Text(i18n.t('reading.library.title')),
        actions: [
          if (enabled)
            PopupMenuButton<ReadingLibraryOrder>(
              icon: const Icon(Icons.sort),
              tooltip: i18n.t('reading.library.sort'),
              onSelected: (order) {
                setState(() {
                  _order = order;
                  _offset = 0;
                });
                _scrollToTop();
              },
              itemBuilder: (_) => [
                CheckedPopupMenuItem(
                  value: ReadingLibraryOrder.newest,
                  checked: _order == ReadingLibraryOrder.newest,
                  child: Text(i18n.t('reading.library.sort_newest')),
                ),
                CheckedPopupMenuItem(
                  value: ReadingLibraryOrder.recentlyOpened,
                  checked: _order == ReadingLibraryOrder.recentlyOpened,
                  child: Text(i18n.t('reading.library.sort_recent')),
                ),
              ],
            ),
        ],
      ),
      body: !enabled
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
    final List<ReadingLibraryItem> rows;
    final ReadingLibraryItem? recent;
    final int draftCount;
    try {
      final store = ref.read(appStateProvider).readingLibrary;
      rows = _rows(store, limit: ReadingLibraryStore.pageSize + 1);
      recent = store.list(recent: true).firstOrNull;
      draftCount = store.draftCount;
    } catch (_) {
      return Center(
        child: TextButton(
          onPressed: () => setState(() {}),
          child: Text(i18n.t('reading.library.load_failed')),
        ),
      );
    }
    return ListView(
      controller: _scroll,
      padding: const EdgeInsets.all(16),
      children: [
        if (recent case final item?)
          FilledButton.icon(
            onPressed: () => _open(item),
            icon: const Icon(Icons.book_outlined),
            label: Text(
              i18n.t('reading.library.continue', params: {'title': item.title}),
            ),
          ),
        OutlinedButton.icon(
          onPressed: () async {
            final state = ref.read(appStateProvider);
            await openReadingCreation(
              context,
              state: state,
              sources: [ReadingWordSource.current(state, i18n)],
            );
            if (mounted) setState(() {});
          },
          icon: const Icon(Icons.add),
          label: Text(i18n.t('ai.usage.choose_word')),
        ),
        if (draftCount == 1)
          Row(
            children: [
              Expanded(
                child: TextButton(
                  onPressed: _openDrafts,
                  child: Text(i18n.t('reading.create.resume')),
                ),
              ),
              IconButton(
                tooltip: i18n.t('reading.create.drafts'),
                onPressed: () => _openDrafts(showAll: true),
                icon: const Icon(Icons.folder_open_outlined),
              ),
            ],
          )
        else if (draftCount > 1)
          TextButton(
            onPressed: _openDrafts,
            child: Text(i18n.t('reading.create.drafts')),
          ),
        TextField(
          controller: _search,
          maxLength: 120,
          onChanged: (_) => setState(() => _offset = 0),
          decoration: InputDecoration(
            labelText: i18n.t('reading.library.search'),
            counterText: '',
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            for (final status in [null, ...ReadingStatus.values])
              ChoiceChip(
                label: Text(_statusLabel(i18n, status)),
                selected: _status == status,
                onSelected: (_) {
                  setState(() {
                    _status = status;
                    _offset = 0;
                  });
                  _scrollToTop();
                },
              ),
          ],
        ),
        if (_failed)
          Semantics(
            liveRegion: true,
            child: Text(i18n.t('reading.library.operation_failed')),
          ),
        if (rows.isEmpty) Text(i18n.t('reading.library.empty')),
        for (final row in rows.take(ReadingLibraryStore.pageSize))
          _tile(i18n, row),
        OverflowBar(
          children: [
            if (_offset > 0)
              TextButton(
                onPressed: () => _goTo(_offset - ReadingLibraryStore.pageSize),
                child: Text(i18n.t('ai.usage.previous_page')),
              ),
            if (rows.length > ReadingLibraryStore.pageSize)
              TextButton(
                onPressed: () => _goTo(_offset + ReadingLibraryStore.pageSize),
                child: Text(i18n.t('ai.usage.next_page')),
              ),
          ],
        ),
      ],
    );
  }

  List<ReadingLibraryItem> _rows(
    ReadingLibraryStore store, {
    required int limit,
  }) => store.list(
    query: _search.text,
    status: _status,
    offset: _offset,
    order: _order,
    limit: limit,
  );

  Future<void> _openDrafts({bool showAll = false}) async {
    try {
      final state = ref.read(appStateProvider);
      final count = state.readingLibrary.draftCount;
      if (count == 1 && !showAll) {
        await openReadingDraft(context, state: state);
      } else if (count > 0) {
        await pushModuleRoute<void>(
          context,
          state: state,
          moduleId: ModuleIds.studyReading,
          builder: (_) => const ReadingDraftsPage(),
        );
      }
      if (mounted) setState(() => _failed = false);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  void _scrollToTop() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _goTo(int offset) {
    setState(() => _offset = offset);
    _scrollToTop();
  }

  void _refresh(ReadingLibraryStore store) {
    final pageIsEmpty = _offset > 0 && _rows(store, limit: 1).isEmpty;
    setState(() {
      if (pageIsEmpty) _offset -= ReadingLibraryStore.pageSize;
      _failed = false;
    });
    if (pageIsEmpty) _scrollToTop();
  }

  Widget _tile(AppI18n i18n, ReadingLibraryItem row) => ListTile(
    key: ValueKey((row.id, row.digest)),
    title: Text(row.title),
    subtitle: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          [
            _statusLabel(i18n, row.status),
            readingMaterialLabel(
              i18n,
              language: row.language,
              genre: row.genre,
              source: row.source,
            ),
          ].join(' · '),
        ),
        if (row.targetWords.isNotEmpty)
          Text(
            '${i18n.t('reading.reader.targets')} · ${row.targetWords.join(' · ')}',
          ),
      ],
    ),
    onTap: () => _open(row),
    trailing: PopupMenuButton<bool>(
      onSelected: (rename) => _edit(i18n, row, rename),
      itemBuilder: (context) => [
        PopupMenuItem(
          value: true,
          child: Text(i18n.t('reading.library.rename')),
        ),
        PopupMenuItem(value: false, child: Text(i18n.t('delete'))),
      ],
    ),
  );

  Future<void> _open(ReadingLibraryItem row) async {
    try {
      final state = ref.read(appStateProvider);
      final reading = state.readingLibrary.load(row.id);
      if (reading == null || reading.material.digest != row.digest) {
        throw StateError('Reading material changed');
      }
      await pushModuleRoute<void>(
        context,
        state: state,
        moduleId: ModuleIds.studyReading,
        builder: (_) => ReadingReaderPage(reading: reading),
      );
      if (mounted) _refresh(state.readingLibrary);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _edit(AppI18n i18n, ReadingLibraryItem row, bool rename) async {
    try {
      final String? title;
      if (rename) {
        title = await showTextPromptDialog(
          context: context,
          title: i18n.t('reading.library.rename'),
          initialValue: row.title,
        );
        if (title == null) return;
      } else {
        title = null;
        final confirm = await showConfirmDialog(
          context: context,
          title: i18n.t('delete'),
          message: i18n.t(
            'reading.library.delete_confirm',
            params: {'title': row.title},
          ),
          confirmText: i18n.t('delete'),
          danger: true,
        );
        if (!confirm) return;
      }
      if (!mounted) return;
      final state = ref.read(appStateProvider);
      if (!state.isModuleEnabled(ModuleIds.studyReading)) return;
      final store = state.readingLibrary;
      if (title == null) {
        store.delete(row.id, expectedDigest: row.digest);
      } else {
        store.rename(row.id, title, expectedDigest: row.digest);
      }
      _refresh(store);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }
}

String _statusLabel(AppI18n i18n, ReadingStatus? status) =>
    i18n.t(switch (status) {
      null => 'reading.status.all',
      ReadingStatus.unread => 'reading.status.unread',
      ReadingStatus.reading => 'reading.status.reading',
      ReadingStatus.finished => 'reading.status.finished',
    });
