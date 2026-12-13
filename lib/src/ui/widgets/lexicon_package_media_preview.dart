import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

import '../../i18n/app_i18n.dart';
import '../../models/word_field.dart';
import '../../services/app_log_service.dart';
import '../../services/lexicon_package_media_v2.dart';

class LexiconPackageMediaPreview extends StatelessWidget {
  const LexiconPackageMediaPreview({
    super.key,
    required this.i18n,
    required this.attachments,
  });

  final AppI18n i18n;
  final List<LexiconPackageMediaItemV2> attachments;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    key: const ValueKey('lexicon-package-media-open'),
    icon: const Icon(Icons.attach_file),
    label: Text(i18n.t('lexicon.package_media.title')),
    onPressed: () => showDialog<void>(
      context: context,
      builder: (_) => _AttachmentDialog(i18n: i18n, attachments: attachments),
    ),
  );
}

class _AttachmentDialog extends StatefulWidget {
  const _AttachmentDialog({required this.i18n, required this.attachments});
  final AppI18n i18n;
  final List<LexiconPackageMediaItemV2> attachments;

  @override
  State<_AttachmentDialog> createState() => _AttachmentDialogState();
}

class _AttachmentDialogState extends State<_AttachmentDialog> {
  AudioPlayer? _player;
  StreamSubscription<void>? _completion;
  Future<void>? _pending;
  String? _playing;
  String? _failed;

  Future<void> _toggle(LexiconPackageMediaItemV2 item) async {
    if (!mounted) return;
    try {
      final player = _player ??= AudioPlayer();
      _completion ??= player.onPlayerComplete.listen((_) {
        if (mounted) setState(() => _playing = null);
      });
      if (_playing == item.source) {
        await player.stop();
        if (mounted) setState(() => _playing = null);
      } else {
        await player.stop();
        if (!mounted) return;
        setState(() => _playing = item.source);
        await player.play(
          DeviceFileSource(item.source, mimeType: item.mimeType),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _playing = null;
          _failed = item.source;
        });
      }
    }
  }

  void _handleAudio(LexiconPackageMediaItemV2 item) {
    if (_pending != null) return;
    setState(() {
      _failed = null;
      _pending = Future<void>.microtask(() => _toggle(item)).whenComplete(() {
        if (mounted) setState(() => _pending = null);
      });
    });
  }

  @override
  void dispose() {
    final completion = _completion;
    final pending = _pending;
    final player = _player;
    unawaited(() async {
      try {
        await completion?.cancel();
        await pending;
        await player?.dispose();
      } catch (error, stackTrace) {
        AppLogService.instance.e(
          'lexicon',
          'Could not release attachment playback',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.i18n.t('lexicon.package_media.title')),
    content: SizedBox(
      width: 480,
      height: MediaQuery.sizeOf(context).height * 0.48,
      child: ListView.builder(
        primary: false,
        itemCount: widget.attachments.length,
        itemBuilder: (context, index) => _attachment(widget.attachments[index]),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(widget.i18n.t('close')),
      ),
    ],
  );

  Widget _attachment(LexiconPackageMediaItemV2 item) {
    final i18n = widget.i18n;
    final label = item.label.isEmpty ? item.mimeType! : item.label;
    final playing = _playing == item.source;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: switch (item.type) {
        WordFieldMediaType.image => Image.file(
          File(item.source),
          key: const ValueKey('lexicon-package-media-image'),
          height: 160,
          fit: BoxFit.contain,
          cacheWidth: 512,
          cacheHeight: 512,
          semanticLabel: label,
          errorBuilder: (_, _, _) =>
              Text(i18n.t('lexicon.package_media.unavailable')),
        ),
        WordFieldMediaType.audio => ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(label),
          subtitle: _failed == item.source
              ? Text(i18n.t('lexicon.package_media.unavailable'))
              : null,
          trailing: IconButton(
            key: ValueKey(
              playing
                  ? 'lexicon-package-media-stop'
                  : 'lexicon-package-media-play',
            ),
            tooltip: i18n.t(playing ? 'stop' : 'play'),
            onPressed: _pending != null ? null : () => _handleAudio(item),
            icon: Icon(playing ? Icons.stop_rounded : Icons.play_arrow_rounded),
          ),
        ),
        _ => ListTile(contentPadding: EdgeInsets.zero, title: Text(label)),
      },
    );
  }
}
