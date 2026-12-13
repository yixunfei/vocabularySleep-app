import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/module_system/module_id.dart';
import '../../i18n/app_i18n.dart';
import '../../models/word_entry.dart';
import '../../state/app_state_provider.dart';
import '../module/module_access.dart';
import '../wordbook_localization.dart';
import 'practice_support.dart';
import 'word_detail_page.dart';

class PracticeResultWordsPage extends ConsumerStatefulWidget {
  const PracticeResultWordsPage({
    super.key,
    required this.title,
    required this.count,
    required this.useFrozenEntries,
    required this.load,
  });

  final String title;
  final int count;
  final bool useFrozenEntries;
  final Future<List<WordEntry>> Function(int offset, int limit) load;

  @override
  ConsumerState<PracticeResultWordsPage> createState() =>
      _PracticeResultWordsPageState();
}

class _PracticeResultWordsPageState
    extends ConsumerState<PracticeResultWordsPage> {
  static const _pageSize = 16;
  int _offset = 0;
  late Future<List<WordEntry>> _entries;

  @override
  void initState() {
    super.initState();
    _entries = _load(0);
  }

  Future<List<WordEntry>> _load(int offset) async {
    final limit = (widget.count - offset).clamp(1, _pageSize);
    final entries = await widget.load(offset, limit);
    if (entries.length != limit) {
      throw StateError('Incomplete practice outcome page');
    }
    return entries;
  }

  void _turn(int offset) => setState(() {
    _offset = offset;
    _entries = _load(offset);
  });

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(appStateProvider);
    final i18n = AppI18n(state.uiLanguage);
    final books = {for (final book in state.wordbooks) book.id: book};
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: FutureBuilder<List<WordEntry>>(
            future: _entries,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              return ListView(
                key: PageStorageKey(_offset),
                padding: const EdgeInsets.all(16),
                children: [
                  if (snapshot.hasError) ...[
                    Semantics(
                      liveRegion: true,
                      child: Text(i18n.t('wordbook.details.load_failed')),
                    ),
                    TextButton(
                      onPressed: () => _turn(_offset),
                      child: Text(i18n.t('practice.recovery.retry')),
                    ),
                  ],
                  for (final word in snapshot.data ?? const <WordEntry>[])
                    ListTile(
                      title: Text(word.word),
                      subtitle: Text(
                        [
                          if (practiceMeaningText(word) case final meaning
                              when meaning.isNotEmpty)
                            meaning,
                          if (books[word.wordbookId] case final book?)
                            localizedWordbookName(i18n, book),
                        ].join('\n'),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => pushModuleRoute<void>(
                        context,
                        state: state,
                        moduleId: ModuleIds.practice,
                        builder: (_) => WordDetailPage(
                          initialWord: word,
                          lockToInitialEntry: true,
                          useFrozenEntry: widget.useFrozenEntries,
                        ),
                      ),
                    ),
                  OverflowBar(
                    children: [
                      if (_offset > 0)
                        TextButton(
                          onPressed: () => _turn(_offset - _pageSize),
                          child: Text(i18n.t('ai.usage.previous_page')),
                        ),
                      if (!snapshot.hasError &&
                          _offset + _pageSize < widget.count)
                        TextButton(
                          onPressed: () => _turn(_offset + _pageSize),
                          child: Text(i18n.t('ai.usage.next_page')),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
