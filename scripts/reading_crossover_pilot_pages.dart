import 'package:flutter/material.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/ui/widgets/word_card.dart';

class ReadingCrossoverSelectionPage extends StatefulWidget {
  const ReadingCrossoverSelectionPage({
    super.key,
    required this.words,
    required this.i18n,
    required this.openContent,
  });

  final List<WordEntry> words;
  final AppI18n i18n;
  final Widget Function() openContent;

  @override
  State<ReadingCrossoverSelectionPage> createState() =>
      _ReadingCrossoverSelectionPageState();
}

class _ReadingCrossoverSelectionPageState
    extends State<ReadingCrossoverSelectionPage> {
  final _selected = <int>{};
  bool _opening = false;

  void _open() {
    if (_opening || _selected.length != widget.words.length) return;
    setState(() => _opening = true);
    try {
      final page = widget.openContent();
      Navigator.of(
        context,
      ).pushReplacement<void, void>(MaterialPageRoute(builder: (_) => page));
    } on Object catch (error, stackTrace) {
      AppLogService.instance.e(
        'reading_pilot',
        'Could not open the selected study condition',
        error: error,
        stackTrace: stackTrace,
      );
      setState(() => _opening = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(widget.i18n.t('reading.library.write_failed'))),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.i18n.t('reading.source.current'))),
    body: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            for (final (index, word) in widget.words.indexed)
              CheckboxListTile(
                title: Text(word.word),
                value: _selected.contains(index),
                onChanged: _opening
                    ? null
                    : (value) => setState(() {
                        if (value == true) {
                          _selected.add(index);
                        } else {
                          _selected.remove(index);
                        }
                      }),
              ),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: _selected.length == widget.words.length && !_opening
                  ? _open
                  : null,
              child: Text(widget.i18n.t('continue')),
            ),
          ],
        ),
      ),
    ),
  );
}

class ReadingCrossoverReviewPage extends StatefulWidget {
  const ReadingCrossoverReviewPage({
    super.key,
    required this.words,
    required this.i18n,
  });

  final List<WordEntry> words;
  final AppI18n i18n;

  @override
  State<ReadingCrossoverReviewPage> createState() =>
      _ReadingCrossoverReviewPageState();
}

class _ReadingCrossoverReviewPageState
    extends State<ReadingCrossoverReviewPage> {
  int _index = 0;

  void _move(int from, int to) {
    if (_index == from) setState(() => _index = to);
  }

  @override
  Widget build(BuildContext context) {
    final index = _index;
    final last = index == widget.words.length - 1;
    final i18n = widget.i18n;
    return Scaffold(
      appBar: AppBar(
        title: Text(i18n.t('inline.ui.module.module_access.study_594a75')),
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              WordCard(
                word: widget.words[index],
                i18n: i18n,
                density: WordCardDensity.compact,
                showFields: false,
                onPreviousWord: index == 0
                    ? null
                    : () => _move(index, index - 1),
                onNextWord: last ? null : () => _move(index, index + 1),
              ),
              if (last)
                FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: () => Navigator.maybePop(context),
                  child: Text(
                    i18n.t(
                      'inline.ui.pages.practice_session_page.finish_10bd36',
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
