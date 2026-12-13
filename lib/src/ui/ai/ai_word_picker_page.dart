import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../i18n/app_i18n.dart';
import '../../state/app_state_provider.dart';
import '../word_details_navigation.dart';
import '../wordbook_localization.dart';
import 'ai_word_usage_page.dart';

class AiWordPickerPage extends ConsumerStatefulWidget {
  const AiWordPickerPage({super.key});

  @override
  ConsumerState<AiWordPickerPage> createState() => _AiWordPickerPageState();
}

class _AiWordPickerPageState extends ConsumerState<AiWordPickerPage> {
  static const _pageSize = 30;
  int _offset = 0;
  bool _opening = false;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(appStateProvider);
    final i18n = AppI18n(state.uiLanguage);
    final words = state.getVisibleWordsPage(limit: _pageSize, offset: _offset);
    return Scaffold(
      appBar: AppBar(title: Text(i18n.t('ai.usage.choose_word'))),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
            key: ValueKey(_offset),
            padding: const EdgeInsets.all(16),
            children: [
              Text(localizedWordbookName(i18n, state.selectedWordbook)),
              if (words.isEmpty) Text(i18n.t('ai.usage.no_words')),
              for (final word in words)
                ListTile(
                  title: Text(word.word),
                  enabled: !_opening,
                  onTap: () async {
                    setState(() => _opening = true);
                    final entry = await loadWordDetailsForNavigation(
                      context,
                      state,
                      word,
                    );
                    if (!context.mounted) return;
                    setState(() => _opening = false);
                    if (entry == null) return;
                    await Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => AiWordUsagePage(entry: entry),
                      ),
                    );
                  },
                ),
              OverflowBar(
                children: [
                  if (_offset > 0)
                    TextButton(
                      onPressed: () => setState(() => _offset -= _pageSize),
                      child: Text(i18n.t('ai.usage.previous_page')),
                    ),
                  if (_offset + words.length < state.visibleWordCount)
                    TextButton(
                      onPressed: () => setState(() => _offset += _pageSize),
                      child: Text(i18n.t('ai.usage.next_page')),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
