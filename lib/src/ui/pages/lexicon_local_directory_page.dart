import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../i18n/app_i18n.dart';
import '../../services/lexicon_local_directory_v2.dart';
import '../../state/app_state.dart';
import '../../state/app_state_provider.dart';
import 'lexicon_book_update_page.dart';

class LexiconLocalDirectoryPage extends ConsumerStatefulWidget {
  const LexiconLocalDirectoryPage(this.directory, {super.key});

  final LexiconLocalDirectoryV2 directory;

  @override
  ConsumerState<LexiconLocalDirectoryPage> createState() =>
      _LexiconLocalDirectoryPageState();
}

class _LexiconLocalDirectoryPageState
    extends ConsumerState<LexiconLocalDirectoryPage> {
  final _results = ScrollController(keepScrollOffset: false);
  String _query = '';
  String? _category;
  bool _availableOnly = false;
  String? _workingBookId;

  @override
  void dispose() {
    _results.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(appStateProvider);
    final i18n = AppI18n(state.uiLanguage);
    final installed = state.installedDirectoryBooks;
    final books = widget.directory.filter(
      query: _query,
      category: _category,
      availableOnly: _availableOnly,
    );
    return Scaffold(
      appBar: AppBar(title: Text(i18n.t('lexicon.directory.title'))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: Column(
            children: [
              _filters(i18n, books.length),
              Expanded(
                child: books.isEmpty
                    ? Center(child: Text(i18n.t('lexicon.directory.empty')))
                    : ListView.builder(
                        key: const ValueKey('lexicon-directory-results'),
                        controller: _results,
                        itemCount: books.length,
                        itemBuilder: (context, index) {
                          final book = books[index];
                          final current = installed[book.id];
                          final canUpdate =
                              current != null &&
                              book.packageId != null &&
                              current.packageId != book.packageId;
                          return _DirectoryBookTile(
                            book: book,
                            i18n: i18n,
                            installed: current != null,
                            canUpdate: canUpdate,
                            working: _workingBookId == book.id,
                            onAction: state.busy || _workingBookId != null
                                ? null
                                : () => _runBookAction(
                                    state,
                                    book,
                                    i18n,
                                    wordbookId: canUpdate
                                        ? current.wordbookId
                                        : null,
                                  ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _filters(AppI18n i18n, int count) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const ValueKey('lexicon-directory-search'),
            textInputAction: TextInputAction.search,
            onChanged: (value) => _changeFilter(() => _query = value),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search_rounded),
              labelText: i18n.t('lexicon.directory.search'),
            ),
          ),
          DropdownButton<String>(
            key: const ValueKey('lexicon-directory-category'),
            isExpanded: true,
            value: _category ?? '',
            onChanged: (value) =>
                _changeFilter(() => _category = value == '' ? null : value),
            items: [
              DropdownMenuItem(
                key: const ValueKey('lexicon-directory-category:'),
                value: '',
                child: Text(i18n.t('lexicon.directory.all_categories')),
              ),
              for (final category in widget.directory.categories)
                DropdownMenuItem(
                  key: ValueKey('lexicon-directory-category:$category'),
                  value: category,
                  child: Text(category, overflow: TextOverflow.ellipsis),
                ),
            ],
          ),
          FilterChip(
            key: const ValueKey('lexicon-directory-available'),
            label: Text(i18n.t('lexicon.directory.available_only')),
            selected: _availableOnly,
            onSelected: (value) => _changeFilter(() => _availableOnly = value),
          ),
          Text(
            i18n.t('lexicon.directory.result_count', params: {'count': count}),
            key: const ValueKey('lexicon-directory-count'),
          ),
        ],
      ),
    );
  }

  void _changeFilter(VoidCallback change) {
    if (_results.hasClients) _results.jumpTo(0);
    setState(change);
  }

  Future<void> _runBookAction(
    AppState state,
    LexiconDirectoryBookV2 book,
    AppI18n i18n, {
    int? wordbookId,
  }) async {
    if (_workingBookId != null) return;
    setState(() => _workingBookId = book.id);
    try {
      if (wordbookId == null) {
        await state.installDirectoryBook(book.id);
        return;
      }
      final preview = await state.previewDirectoryBookUpdate(
        book.id,
        wordbookId: wordbookId,
      );
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => LexiconBookUpdatePage.directory(
            preview: preview,
            bookName: book.name,
          ),
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              i18n.t(
                wordbookId == null
                    ? 'lexicon.directory.install_failed'
                    : 'lexicon.update.preview_failed',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _workingBookId = null);
    }
  }
}

class _DirectoryBookTile extends StatelessWidget {
  const _DirectoryBookTile({
    required this.book,
    required this.i18n,
    required this.installed,
    required this.canUpdate,
    required this.working,
    required this.onAction,
  });

  final LexiconDirectoryBookV2 book;
  final AppI18n i18n;
  final bool installed;
  final bool canUpdate;
  final bool working;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final status = installed
        ? i18n.t('lexicon.directory.installed')
        : !book.structureComplete
        ? i18n.t('lexicon.directory.held')
        : !book.hasLocalPackage
        ? i18n.t('lexicon.directory.unavailable')
        : null;
    return ListTile(
      key: ValueKey('lexicon-directory-book:${book.id}'),
      title: Text(book.name),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(book.category.join(' / ')),
          if (status != null)
            Text(status, key: ValueKey('lexicon-directory-status:${book.id}'))
          else
            Text(
              i18n.t(
                'lexicon.directory.entry_count',
                params: {'count': book.itemCount},
              ),
            ),
        ],
      ),
      trailing: working
          ? SizedBox.square(
              dimension: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                semanticsLabel: i18n.t('processing'),
              ),
            )
          : status != null && !canUpdate
          ? null
          : TextButton(
              key: ValueKey(
                canUpdate
                    ? 'lexicon-directory-update:${book.id}'
                    : 'lexicon-directory-install:${book.id}',
              ),
              style: TextButton.styleFrom(
                minimumSize: const Size.square(48),
                visualDensity: VisualDensity.standard,
              ),
              onPressed: onAction,
              child: Text(
                i18n.t(
                  canUpdate
                      ? 'lexicon.update.title'
                      : 'lexicon.directory.install',
                ),
              ),
            ),
    );
  }
}
