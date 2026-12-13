import 'package:flutter/material.dart';

import '../../i18n/app_i18n.dart';
import '../../models/study_sense_snapshot.dart';

class AiWordUsageCard extends StatefulWidget {
  const AiWordUsageCard({super.key, required this.i18n, required this.sense});

  final AppI18n i18n;
  final StudySenseSnapshot sense;

  @override
  State<AiWordUsageCard> createState() => _AiWordUsageCardState();
}

class _AiWordUsageCardState extends State<AiWordUsageCard> {
  bool _checking = false;
  bool _revealed = false;

  @override
  Widget build(BuildContext context) {
    final i18n = widget.i18n;
    final sense = widget.sense;
    final example = sense.example;
    final showWord = !_checking || _revealed;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              i18n.t('ai.usage.title'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            if (showWord) SelectableText(sense.word),
            SelectableText(sense.meaning),
            if (example != null) ...[
              const SizedBox(height: 12),
              Text(i18n.t('ai.usage.dictionary_example')),
              SelectableText(showWord ? example : sense.maskedExample!),
            ],
            if (_checking && !_revealed)
              Text(
                i18n.t(
                  example == null
                      ? 'ai.usage.recall_prompt'
                      : 'ai.usage.context_prompt',
                ),
              ),
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => setState(() {
                if (_checking && !_revealed) {
                  _revealed = true;
                } else {
                  _checking = true;
                  _revealed = false;
                }
              }),
              child: Text(
                i18n.t(
                  _checking && !_revealed
                      ? 'ai.usage.reveal'
                      : 'ai.usage.recall',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
