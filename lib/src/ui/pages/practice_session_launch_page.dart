import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/module_system/module_id.dart';
import '../../i18n/app_i18n.dart';
import '../../models/indexed_word_entries.dart';
import '../../models/lexicon_practice_content_snapshot_v2.dart';
import '../../models/pinned_practice_launch_cursor.dart';
import '../../models/practice_pinned_recovery_checkpoint.dart';
import '../../models/practice_recovery_context.dart';
import '../../models/practice_question_type.dart';
import '../../models/practice_session_limits.dart';
import '../../models/settings_dto.dart';
import '../../models/study_sense_snapshot.dart';
import '../../models/word_entry.dart';
import '../../services/app_log_service.dart';
import '../../state/app_state.dart';
import '../../state/app_state_provider.dart';
import '../module/module_access.dart';
import '../widgets/practice_session_preparation_view.dart';
import 'practice_session_page.dart';

part 'practice_session_launch_request.dart';

/// Shared ordinary entry point. The canonical path captures IDs once; retries
/// retain the same order, preferences and request identity through both commits.
class PracticeSessionLaunchPage extends ConsumerStatefulWidget {
  const PracticeSessionLaunchPage({
    super.key,
    required this.title,
    required this.words,
    this.subtitle,
    this.shuffle = false,
    this.wordbookId,
    this.sourceIsCurrent,
    this.rotationKey,
    this.rotationSource,
    this.rotationBatchSize,
    this.rotationCursorAdvance,
    this.rotationAnchorWord,
    this.questionType,
    this.currentReadingTargets,
  });
  final String title;
  final List<WordEntry> words;
  final String? subtitle;
  final bool shuffle;
  final int? wordbookId;
  final bool Function()? sourceIsCurrent;
  final String? rotationKey;
  final PracticeRoundSource? rotationSource;
  final int? rotationBatchSize, rotationCursorAdvance;
  final WordEntry? rotationAnchorWord;
  final PracticeQuestionType? questionType;
  final List<StudySenseSnapshot>? currentReadingTargets;

  @override
  ConsumerState<PracticeSessionLaunchPage> createState() => _LaunchPageState();
}

class _LaunchPageState extends ConsumerState<PracticeSessionLaunchPage> {
  late final AppState _state;
  late final bool _canonical;
  late final int? _selectedBook;
  late final (String, String) _scopeSearch;
  _PinnedLaunchRequest? _request;
  LexiconPracticeContentSnapshotV2? _snapshot;
  PracticeRecoveryContext? _context;
  PracticePinnedRecoveryCheckpoint? _checkpoint;
  bool _working = false, _next = false;
  PracticePreparationStatus _status = PracticePreparationStatus.loading;

  @override
  void initState() {
    super.initState();
    _state = ref.read(appStateProvider);
    _canonical = _state.supportsPinnedPracticeContent;
    _selectedBook = _state.selectedWordbook?.id;
    _scopeSearch = (
      _state.searchMode.name,
      _state.searchQuery.trim().toLowerCase(),
    );
    if (_canonical) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _prepare());
    }
  }

  bool get _live =>
      mounted &&
      !_state.isDisposed &&
      _state.isModuleEnabled(ModuleIds.practice);

  Future<void> _prepare() async {
    if (!_live || _working) return;
    _working = true;
    setState(() => _status = PracticePreparationStatus.loading);
    var launchAccepted = false;
    final readingTargets = widget.currentReadingTargets;
    final readingLaunchRoute = readingTargets == null
        ? null
        : ModalRoute.of(context);
    try {
      _request ??= await _buildRequest();
      final request = _request!;
      if (!_live) return;
      if (!request.isCurrent()) {
        throw StateError('Practice launch source changed');
      }
      bool canRegister() =>
          _live &&
          request.isCurrent() &&
          readingLaunchRoute?.isCurrent != false;
      final PracticePinnedRecoveryCheckpoint saved;
      if (readingTargets != null) {
        launchAccepted = true;
        saved = await _state.launchCurrentReadingPractice(
          targets: readingTargets,
          wordbookId: request.book,
          title: widget.title,
          requestId: request.id,
          view: request.view,
          isCurrent: canRegister,
        );
      } else {
        _snapshot ??= await _state.capturePinnedPracticeContent(
          wordbookId: request.book,
          orderedIds: request.ids,
          requestId: request.id,
          scope: request.scope,
        );
        if (!_live) return;
        _context ??= _recoveryContext(request);
        launchAccepted = true;
        saved = await _state.launchPinnedPracticeSession(
          context: _context!,
          view: request.view,
          rotation: request.rotation,
          isCurrent: canRegister,
        );
      }
      if (!_live) {
        if (readingTargets == null) await _pauseUnshown();
        return;
      }
      if (readingTargets != null) {
        if (readingLaunchRoute?.isCurrent == false) return;
        if (!request.isCurrent()) {
          setState(() => _status = PracticePreparationStatus.sourceUnavailable);
          return;
        }
      }
      setState(() => _checkpoint = saved);
    } on ReadingPracticeSourceUnavailable {
      if (mounted) {
        setState(() => _status = PracticePreparationStatus.sourceUnavailable);
      }
    } catch (error, stack) {
      AppLogService.instance.e(
        'practice',
        'Practice launch failed',
        error: error,
        stackTrace: stack,
      );
      if (mounted) setState(() => _status = PracticePreparationStatus.failed);
      if (!mounted && launchAccepted && readingTargets == null) {
        await _pauseUnshown();
      }
    } finally {
      _working = false;
    }
  }

  PracticeRecoveryContext _recoveryContext(_PinnedLaunchRequest request) =>
      PracticeRecoveryContext.pinned(
        sessionId: request.id,
        title: widget.title,
        subtitle: widget.subtitle,
        shuffled: widget.shuffle,
        contentSnapshot: _snapshot!,
        rotationKey: widget.rotationKey,
        rotationSource: widget.rotationSource?.name,
        rotationSourceCount: request.rotation == null
            ? null
            : request.sourceCount,
        rotationBatchSize: widget.rotationBatchSize,
        rotationCursorAdvance: widget.rotationCursorAdvance,
      );

  Future<void> _pauseUnshown() async {
    final id = _request?.id;
    if (_state.isDisposed || id == null) return;
    try {
      // The writer may have committed even if its acknowledgement was lost.
      await _state.readPinnedPracticeRecovery(id);
      await _state.setPracticeRecoveryStatus(id, 'paused');
    } catch (error, stack) {
      AppLogService.instance.e(
        'practice',
        'Unshown launch pause unavailable',
        error: error,
        stackTrace: stack,
      );
    }
  }

  void _nextBatch() {
    if (!_live || _working) return;
    setState(() {
      _next = true;
      _checkpoint = null;
      _request = null;
      _snapshot = null;
      _context = null;
      _status = PracticePreparationStatus.loading;
    });
    // Let the old session close/pause before requesting the next source.
    WidgetsBinding.instance.addPostFrameCallback((_) => _prepare());
  }

  @override
  Widget build(BuildContext context) {
    final language = ref.watch(appStateProvider.select((s) => s.uiLanguage));
    final enabled = ref.watch(
      appStateProvider.select((s) => s.isModuleEnabled(ModuleIds.practice)),
    );
    if (!_canonical) {
      return PracticeSessionPage(
        title: widget.title,
        words: widget.words,
        subtitle: widget.subtitle,
        shuffle: widget.shuffle,
        initialQuestionType: widget.questionType,
      );
    }
    if (_checkpoint case final checkpoint?) {
      return PracticeSessionPage.pinned(
        checkpoint,
        onNextBatch: widget.rotationSource == null ? null : _nextBatch,
      );
    }
    final i18n = AppI18n(language);
    if (enabled && _status == PracticePreparationStatus.loading && !_working) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _prepare());
    }
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: !enabled
          ? ModuleDisabledView(i18n: i18n, moduleId: ModuleIds.practice)
          : PracticeSessionPreparationView(
              status: _status,
              i18n: i18n,
              onRetry: () => unawaited(_prepare()),
              onBack: () => Navigator.of(context).maybePop(),
            ),
    );
  }
}
