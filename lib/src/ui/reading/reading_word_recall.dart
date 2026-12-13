import 'package:flutter/material.dart';

import '../../i18n/app_i18n.dart';
import '../../models/reading_material.dart';
import '../../models/study_sense_snapshot.dart';
import '../../services/learning/reading_recall_context.dart';
import 'reading_recall_sheet.dart';

class ReadingWordRecall extends StatelessWidget {
  const ReadingWordRecall({
    super.key,
    required this.i18n,
    required this.material,
    required this.targetIndex,
    required this.locale,
  });

  final AppI18n i18n;
  final ReadingMaterial material;
  final int targetIndex;
  final Locale? locale;

  @override
  Widget build(BuildContext context) {
    final target = material.targets[targetIndex];
    return ListTile(
      minTileHeight: 48,
      title: Text(target.meaning),
      trailing: const Icon(Icons.chevron_right),
      onTap: () {
        final paragraph = findReadingRecallParagraph(material, targetIndex);
        showReadingRecallSheet(
          context,
          builder: (_) => _RecallSheet(
            i18n: i18n,
            target: target,
            targetIndex: targetIndex,
            paragraph: paragraph,
            locale: locale,
          ),
        );
      },
    );
  }
}

class _RecallSheet extends StatefulWidget {
  const _RecallSheet({
    required this.i18n,
    required this.target,
    required this.targetIndex,
    required this.paragraph,
    required this.locale,
  });

  final AppI18n i18n;
  final StudySenseSnapshot target;
  final int targetIndex;
  final ReadingParagraph? paragraph;
  final Locale? locale;

  @override
  State<_RecallSheet> createState() => _RecallSheetState();
}

class _RecallSheetState extends State<_RecallSheet> {
  bool _revealed = false;

  @override
  Widget build(BuildContext context) {
    final i18n = widget.i18n;
    final paragraph = widget.paragraph;
    final interfaceLocale = Locale(
      AppI18n.normalizeLanguageCode(i18n.languageCode),
    );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      i18n.t(
                        paragraph == null
                            ? 'ai.usage.recall_prompt'
                            : 'ai.usage.context_prompt',
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (paragraph == null)
                      SelectableText(widget.target.meaning)
                    else
                      SelectableText.rich(
                        TextSpan(
                          locale: widget.locale,
                          children: [
                            for (final span in paragraph.spans)
                              if (!_revealed &&
                                  span.target == widget.targetIndex)
                                TextSpan(
                                  text: '…',
                                  semanticsLabel: i18n.t(
                                    'reading.reader.recall_blank',
                                  ),
                                  locale: interfaceLocale,
                                )
                              else
                                TextSpan(text: span.text),
                          ],
                        ),
                      ),
                    if (_revealed) ...[
                      const SizedBox(height: 8),
                      SelectableText(
                        widget.target.word,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            TextButton(
              style: const ButtonStyle(
                tapTargetSize: MaterialTapTargetSize.padded,
                visualDensity: VisualDensity.standard,
              ),
              onPressed: () => setState(() => _revealed = !_revealed),
              child: Text(
                i18n.t(
                  _revealed ? 'reading.reader.hide_answer' : 'ai.usage.reveal',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
