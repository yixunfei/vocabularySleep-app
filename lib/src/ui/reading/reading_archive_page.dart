import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../i18n/app_i18n.dart';
import '../../models/reading_progress.dart';
import '../../services/learning/reading_archive.dart';
import '../../state/app_state.dart';
import '../../state/app_state_provider.dart';

class ReadingArchivePage extends ConsumerStatefulWidget {
  const ReadingArchivePage({super.key});

  @override
  ConsumerState<ReadingArchivePage> createState() => _ReadingArchivePageState();
}

class _ReadingArchivePageState extends ConsumerState<ReadingArchivePage> {
  bool _busy = false;
  List<SavedReading>? _preview;
  String? _message;

  Future<void> _perform(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } catch (_) {
      if (mounted)
        setState(() => _message = 'reading.library.operation_failed');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _export(AppI18n i18n) => _perform(() async {
    final bytes = ReadingArchive.encode(
      ref.read(appStateProvider).readingLibrary,
    );
    final path = await FilePicker.platform.saveFile(
      dialogTitle: i18n.t('reading.archive.export'),
      fileName: 'reading-materials.json',
      type: FileType.custom,
      allowedExtensions: const ['json'],
      bytes: bytes,
      lockParentWindow: true,
    );
    if (mounted && path != null)
      setState(() => _message = 'reading.archive.exported');
  });

  Future<void> _choose(AppI18n i18n) => _perform(() async {
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: i18n.t('reading.archive.import'),
      type: FileType.custom,
      allowedExtensions: const ['json'],
      withReadStream: true,
      lockParentWindow: true,
    );
    if (!mounted || result == null) return;
    setState(() => _preview = null);
    final stream = result.files.single.readStream;
    if (stream == null)
      throw const FormatException('Missing reading file stream');
    final preview = await ReadingArchive.previewStream(stream);
    if (mounted) {
      setState(() {
        _preview = preview;
        if (preview == null) _message = 'reading.archive.unsupported';
      });
    }
  });

  Future<void> _import() => _perform(() async {
    final preview = _preview;
    if (preview == null || preview.isEmpty) return;
    ref.read(appStateProvider).readingLibrary.merge(preview);
    setState(() {
      _preview = null;
      _message = 'reading.archive.imported';
    });
  });

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(
      ref.watch(appStateProvider.select((s) => s.uiLanguage)),
    );
    return Scaffold(
      appBar: AppBar(title: Text(i18n.t('reading.archive.title'))),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              FilledButton(
                onPressed: _busy ? null : () => _export(i18n),
                child: Text(i18n.t('reading.archive.export')),
              ),
              OutlinedButton(
                onPressed: _busy ? null : () => _choose(i18n),
                child: Text(i18n.t('reading.archive.import')),
              ),
              if (_busy) const LinearProgressIndicator(),
              if (_preview case final preview?) ...[
                Text(
                  i18n.t(
                    'reading.archive.preview',
                    params: {'count': preview.length},
                  ),
                ),
                FilledButton(
                  onPressed: _busy || preview.isEmpty ? null : _import,
                  child: Text(i18n.t('reading.archive.confirm')),
                ),
              ],
              if (_message case final message?)
                Semantics(liveRegion: true, child: Text(i18n.t(message))),
            ],
          ),
        ),
      ),
    );
  }
}

class ReadingArchiveEntry extends StatelessWidget {
  const ReadingArchiveEntry({super.key, required this.i18n});

  final AppI18n i18n;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.import_export_outlined),
    title: Text(i18n.t('reading.archive.title')),
    onTap: () => Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const ReadingArchivePage())),
  );
}
