import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/module_system/module_id.dart';
import '../../i18n/app_i18n.dart';
import '../../models/reading_progress.dart';
import '../../repositories/reading_library_store.dart';
import '../../services/app_log_service.dart';
import '../../state/app_state.dart';
import '../../state/app_state_provider.dart';
import '../module/module_access.dart';
import 'reading_labels.dart';
import 'reading_reader_content.dart';
import 'reading_practice_action.dart';

class ReadingReaderPage extends ConsumerStatefulWidget {
  const ReadingReaderPage({
    super.key,
    required this.reading,
    this.saved = true,
    this.savePreview,
  });

  final SavedReading reading;
  final bool saved;
  final SavedReading Function(ReadingProgress progress)? savePreview;

  @override
  ConsumerState<ReadingReaderPage> createState() => _ReadingReaderPageState();
}

class _ReadingReaderPageState extends ConsumerState<ReadingReaderPage>
    with WidgetsBindingObserver {
  late var _material = widget.reading.material;
  late var _progress = widget.reading.progress;
  late String _title = widget.reading.title;
  late bool _saved = widget.saved;
  final _scroll = ScrollController();
  late final _anchors = List.generate(
    _material.paragraphs.length,
    (_) => GlobalKey(),
  );
  bool _highlight = true;
  String? _writeError;
  bool _speaking = false;
  bool _trackParagraph = false;
  bool _restoringParagraph = false;
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _restoreAfterLayout(markOpened: true);
  }

  bool _readingEnabled(AppState state) =>
      state.isModuleEnabled(ModuleIds.studyReading);

  bool get _enabled => _readingEnabled(ref.read(appStateProvider));

  bool _isOpen() => mounted && !_leaving && _enabled;

  void _restoreAfterLayout({bool markOpened = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_isOpen()) return;
      if (_progress.paragraph > 0) {
        _revealParagraph(_progress.paragraph, animate: false);
      }
      if (markOpened) _write(_asOpened(_progress));
    });
  }

  ReadingProgress _asOpened(ReadingProgress progress) => progress.copyWith(
    status: progress.status == ReadingStatus.unread
        ? ReadingStatus.reading
        : progress.status,
    openedAt: DateTime.now().millisecondsSinceEpoch,
  );

  void _write(ReadingProgress progress) {
    if (_leaving || !_enabled) return;
    try {
      if (_saved) _persist(progress);
      setState(() {
        _progress = progress;
        _writeError = null;
      });
    } catch (_) {
      setState(() {
        _progress = progress;
        _writeError = 'reading.library.write_failed';
      });
    }
  }

  void _persist(ReadingProgress progress) => ref
      .read(appStateProvider)
      .readingLibrary
      .updateProgress(_material, progress);

  void _toggleUnfamiliar(int index) {
    final marked = {..._progress.unfamiliar};
    if (!marked.remove(index)) marked.add(index);
    _write(_progress.copyWith(unfamiliar: marked));
  }

  void _save() {
    if (!_enabled) return;
    try {
      final saved =
          widget.savePreview?.call(_asOpened(_atVisibleParagraph())) ??
          _saveToLibrary();
      setState(() {
        _saved = true;
        _material = saved.material;
        _progress = saved.progress;
        _title = saved.title;
        _writeError = null;
      });
      if (_progress.paragraph > 0) {
        _revealParagraph(_progress.paragraph, animate: false);
      }
    } on ReadingDraftConflict {
      setState(() => _writeError = 'reading.create.draft_conflict');
    } catch (_) {
      setState(() => _writeError = 'reading.library.write_failed');
    }
  }

  SavedReading _saveToLibrary() {
    final store = ref.read(appStateProvider).readingLibrary;
    final id = store.save(_material, progress: _progress);
    final saved = store.load(id)!;
    final opened = _asOpened(saved.progress);
    store.updateProgress(saved.material, opened);
    return (material: saved.material, title: saved.title, progress: opened);
  }

  void _revealParagraph(int index, {bool animate = true}) {
    final context = _anchors[index].currentContext;
    if (context == null) return;
    if (!animate) _trackParagraph = false;
    _restoringParagraph = !animate;
    try {
      // A zero-duration restore dispatches scroll notifications synchronously.
      Scrollable.ensureVisible(
        context,
        duration: animate ? const Duration(milliseconds: 220) : Duration.zero,
        alignment: 0.04,
      );
    } finally {
      _restoringParagraph = false;
    }
  }

  ReadingProgress _atVisibleParagraph() {
    if (!_trackParagraph || !_scroll.hasClients) return _progress;
    var current = 0;
    final threshold = _scroll.offset + 64;
    for (final (index, key) in _anchors.indexed) {
      final render = key.currentContext?.findRenderObject();
      if (render == null || !render.attached) break;
      final viewport = RenderAbstractViewport.maybeOf(render);
      if (viewport == null ||
          viewport.getOffsetToReveal(render, 0).offset > threshold) {
        break;
      }
      current = index;
    }
    return current == _progress.paragraph
        ? _progress
        : _progress.copyWith(paragraph: current);
  }

  bool _rememberParagraph(ScrollNotification notification) {
    if (notification.depth != 0 || _restoringParagraph) return false;
    if (notification is ScrollUpdateNotification &&
        (notification.scrollDelta ?? 0) != 0) {
      _trackParagraph = true;
    }
    if (notification is ScrollEndNotification && _trackParagraph) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_leaving) {
          final progress = _atVisibleParagraph();
          if (!identical(progress, _progress)) _write(progress);
        }
      });
    }
    return false;
  }

  void _persistOnExit(bool didPop, void result) {
    if (!didPop || _leaving) return;
    _leaving = true;
    if (!_saved || !_enabled) return;
    final progress = _atVisibleParagraph();
    if (identical(progress, _progress) && _writeError == null) return;
    try {
      _persist(progress);
    } catch (error, stackTrace) {
      AppLogService.instance.e(
        'ReadingReader',
        'Could not save reading position on exit',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_saved ||
        _leaving ||
        (state != AppLifecycleState.hidden &&
            state != AppLifecycleState.paused)) {
      return;
    }
    // The app may stop drawing before a pending scroll-end callback can run.
    final progress = _atVisibleParagraph();
    if (!identical(progress, _progress) || _writeError != null) {
      _write(progress);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(appStateProvider);
    ref.listen(appStateProvider.select(_readingEnabled), (_, enabled) {
      if (enabled) _restoreAfterLayout();
    });
    final i18n = AppI18n(state.uiLanguage);
    final page = Scaffold(
      appBar: AppBar(title: Text(_title)),
      body: !_readingEnabled(state)
          ? ModuleDisabledView(i18n: i18n, moduleId: ModuleIds.studyReading)
          : NotificationListener<ScrollNotification>(
              onNotification: _rememberParagraph,
              child: SingleChildScrollView(
                controller: _scroll,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 600),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            readingMaterialLabel(
                              i18n,
                              language: _material.language,
                              genre: _material.genre,
                              source: _material.source,
                            ),
                          ),
                          if (_material.translationLanguage
                              case final language?)
                            Text(readingTranslationLabel(i18n, language)),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(i18n.t('reading.reader.highlight')),
                            value: _highlight,
                            onChanged: (value) =>
                                setState(() => _highlight = value),
                          ),
                          if (!_saved)
                            FilledButton(
                              onPressed: _save,
                              child: Text(i18n.t('reading.reader.save')),
                            ),
                          if (_writeError case final error?)
                            _failure(i18n, error),
                          ReadingReaderContent(
                            i18n: i18n,
                            material: _material,
                            progress: _progress,
                            highlight: _highlight,
                            anchors: _anchors,
                            onChange: _write,
                            onToggleUnfamiliar: _toggleUnfamiliar,
                            onEvidence: _revealParagraph,
                            onSpeak: (text) => _speak(i18n, text),
                          ),
                          ReadingPracticeAction(
                            i18n: i18n,
                            isReaderOpen: _isOpen,
                            targets: [
                              for (final (index, target)
                                  in _material.targets.indexed)
                                if (_progress.unfamiliar.contains(index))
                                  target,
                            ],
                          ),
                          if (_saved)
                            FilledButton(
                              onPressed:
                                  _progress.status == ReadingStatus.finished
                                  ? null
                                  : () {
                                      _write(
                                        _progress.copyWith(
                                          status: ReadingStatus.finished,
                                        ),
                                      );
                                    },
                              child: Text(
                                i18n.t(
                                  _progress.status == ReadingStatus.finished
                                      ? 'reading.status.finished'
                                      : 'reading.reader.finish',
                                ),
                              ),
                            ),
                          if (_writeError case final error?)
                            _failure(i18n, error),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
    );
    return PopScope<void>(onPopInvokedWithResult: _persistOnExit, child: page);
  }

  Future<void> _speak(AppI18n i18n, String text) async {
    if (_speaking || !_isOpen()) return;
    _speaking = true;
    final played = await ref
        .read(appStateProvider)
        .speakReadingParagraph(text, _material.language, isCurrent: _isOpen);
    _speaking = false;
    if (!played && mounted && _isOpen()) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(i18n.t('reading.reader.speech_unavailable'))),
      );
    }
  }

  Widget _failure(AppI18n i18n, String error) =>
      error == 'reading.create.draft_conflict'
      ? Semantics(liveRegion: true, child: Text(i18n.t(error)))
      : TextButton(
          onPressed: _saved ? () => _write(_progress) : _save,
          child: Text(i18n.t(error)),
        );
}
