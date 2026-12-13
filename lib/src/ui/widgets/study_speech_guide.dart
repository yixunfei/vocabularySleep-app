import 'package:flutter/material.dart';

import '../../i18n/app_i18n.dart';
import '../../models/word_entry.dart';

Future<void> showStudySpeechGuide(
  BuildContext context,
  AppI18n i18n,
  WordEntry snapshot, {
  required Future<bool> Function(String) replay,
}) => showModalBottomSheet<void>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  builder: (_) =>
      _StudySpeechGuide(i18n: i18n, snapshot: snapshot, replay: replay),
);

class _StudySpeechGuide extends StatefulWidget {
  const _StudySpeechGuide({
    required this.i18n,
    required this.snapshot,
    required this.replay,
  });

  final AppI18n i18n;
  final WordEntry snapshot;
  final Future<bool> Function(String) replay;

  @override
  State<_StudySpeechGuide> createState() => _StudySpeechGuideState();
}

class _StudySpeechGuideState extends State<_StudySpeechGuide> {
  bool _playing = false;
  bool _unavailable = false;

  Future<void> _replay() async {
    if (_playing) return;
    setState(() {
      _playing = true;
      _unavailable = false;
    });
    var played = false;
    try {
      played = await widget.replay(widget.snapshot.word);
    } finally {
      if (mounted) {
        setState(() {
          _playing = false;
          _unavailable = !played;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final i18n = widget.i18n;
    final groups = widget.snapshot.word
        .split(RegExp(r'(?<=[,;:.!?，；：。！？、])\s*'))
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .toList();
    final stress = [
      for (final field in widget.snapshot.fields)
        if (field.key == 'pronunciations')
          ...field
              .asList()
              .where((text) => text.contains('ˈ') || text.contains('ˌ'))
              .take(4),
    ];
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            i18n.t('ai.speech.groups'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          SelectableText(groups.join(' / ')),
          const SizedBox(height: 8),
          Text(
            i18n.t(
              stress.isEmpty
                  ? 'ai.speech.stress_unavailable'
                  : 'ai.speech.stress',
            ),
          ),
          for (final entry in stress) SelectableText(entry),
          TextButton.icon(
            onPressed: _playing ? null : _replay,
            icon: const Icon(Icons.volume_up_outlined),
            label: Text(i18n.t('playPronunciation')),
          ),
          if (_unavailable)
            Semantics(
              liveRegion: true,
              child: Text(i18n.t('ai.speech.audio_unavailable')),
            ),
        ],
      ),
    );
  }
}
