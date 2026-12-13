import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../models/lexicon_practice_content_snapshot_v2.dart';
import '../../models/practice_pinned_recovery_checkpoint.dart';
import '../../models/practice_recovery_context.dart';
import '../../models/practice_session_snapshot.dart';
import '../../models/practice_session_submission.dart';
import '../../models/word_entry.dart';
import 'learning_performance_trace.dart';

enum PinnedPracticePhase {
  loading,
  ready,
  saving,
  failed,
  paused,
  completed,
  closed,
}

typedef PinnedPracticePageReader =
    Future<List<WordEntry>> Function(
      String snapshotId, {
      required int offset,
      required int limit,
    });

/// A durable cursor and one bounded content window, never a full queue or an
/// answer history. An uncertain submission is retained verbatim until retried.
/// The caller owns the repository/writer and must await close before releasing it.
class PinnedPracticeSessionController extends ChangeNotifier {
  PinnedPracticeSessionController({
    required PracticePinnedRecoveryCheckpoint checkpoint,
    required this._readPage,
    required this._commit,
    required this._refresh,
    required this._setStatus,
    required this._saveView,
    this.pageSize = 8,
  }) : _checkpoint = checkpoint {
    RangeError.checkValueInInterval(pageSize, 1, 60, 'pageSize');
    if (checkpoint.status == 'abandoned') {
      throw StateError('Abandoned practice cannot resume');
    }
  }

  final int pageSize;
  final PinnedPracticePageReader _readPage;
  final Future<PracticePinnedRecoveryCheckpoint> Function(
    PracticeSessionSubmission,
  )
  _commit;
  final Future<PracticePinnedRecoveryCheckpoint> Function() _refresh;
  final Future<PracticePinnedRecoveryCheckpoint> Function(String) _setStatus;
  final Future<PracticePinnedRecoveryCheckpoint> Function(
    int,
    Map<String, Object?>,
  )
  _saveView;
  PracticePinnedRecoveryCheckpoint _checkpoint;
  PinnedPracticePhase _phase = PinnedPracticePhase.loading;
  List<WordEntry> _page = const [];
  int _pageStart = 0;
  Object? _error;
  PracticeSessionSubmission? _pending;
  Future<void>? _operation;
  Future<void>? _closing;
  bool _closed = false;

  PracticePinnedRecoveryCheckpoint get checkpoint => _checkpoint;
  PinnedPracticePhase get phase => _phase;
  Object? get error => _error;
  PracticeSessionSubmission? get pendingSubmission => _pending;
  int get cachedEntryCount => _page.length;
  bool get canSubmit =>
      !_closed && _operation == null && _phase == PinnedPracticePhase.ready;
  PracticeQuestionIdentity? get question =>
      _checkpoint.cursor == _checkpoint.contentSnapshot.length
      ? null
      : PracticeQuestionIdentity(
          sessionId: _checkpoint.sessionId,
          index: _checkpoint.cursor,
        );
  WordEntry? get currentWord {
    final position = _checkpoint.cursor - _pageStart;
    return position >= 0 && position < _page.length ? _page[position] : null;
  }

  /// Also retries a content failure after a successfully committed answer. It
  /// cannot discard an uncertain write; retrySubmission must resolve that first.
  Future<void> prepare() => _run(() async {
    _requireNoPending();
    await _loadCurrent();
  });

  Future<void> refresh() => _run(() async {
    _requireNoPending();
    _setPhase(PinnedPracticePhase.loading);
    final next = await _refresh();
    if (_closed) return;
    _accept(next);
    await _loadCurrent();
  });

  Future<void> submit(PracticeSessionSubmission submission) {
    if (!canSubmit ||
        currentWord == null ||
        submission.sessionId != question?.sessionId ||
        submission.questionIndex != question?.index ||
        submission.wordId != currentWord!.id) {
      return Future.error(
        StateError('Answer requires the current ready question'),
      );
    }
    final input = jsonDecode(submission.payload) as Map;
    final expectedReference = jsonDecode(
      currentWord!.sourcePayloadJson ?? 'null',
    );
    if (input['contentSnapshotId'] != _checkpoint.contentSnapshot.id ||
        !mapEquals(
          input['contentReference'] as Map?,
          expectedReference as Map?,
        )) {
      return Future.error(
        StateError('Answer requires the loaded pinned content'),
      );
    }
    return _run(() async {
      _pending = submission;
      await _commitPending();
    });
  }

  Future<void> retrySubmission() => _run(() async {
    if (_pending == null) throw StateError('No uncertain submission to retry');
    await _commitPending();
  });

  Future<void> _commitPending() async {
    final input = _pending!;
    _setPhase(PinnedPracticePhase.saving);
    final next = await _commit(input);
    if (_closed) return;
    if (next.cursor <= input.questionIndex) {
      throw StateError('Committed checkpoint did not advance the question');
    }
    _accept(next);
    // A subsequent read failure must not turn a committed answer into another
    // submission attempt. Its recovery action is prepare(), not submit().
    _pending = null;
    await _loadCurrent();
  }

  Future<void> pause() => _changeStatus('paused');
  Future<void> resume() => _changeStatus('active');
  Future<void> _changeStatus(String status) => _run(() async {
    _requireNoPending();
    _setPhase(PinnedPracticePhase.loading);
    final next = await _setStatus(status);
    if (_closed) return;
    _accept(next);
    await _loadCurrent();
  });

  Future<void> saveView(Map<String, Object?> view) {
    // Copy before the async boundary, using the same validation as persistence.
    final captured = PracticeRecoveryContext.validateView(view);
    return _run(() async {
      _requireNoPending();
      _setPhase(PinnedPracticePhase.loading);
      final next = await _saveView(_checkpoint.cursor, captured);
      if (_closed) return;
      _accept(next);
      await _loadCurrent();
    });
  }

  void _requireNoPending() {
    if (_pending != null) {
      throw StateError(
        'Resolve the pending answer before changing the session',
      );
    }
  }

  void _accept(PracticePinnedRecoveryCheckpoint next) {
    if (next.context.definition != _checkpoint.context.definition ||
        next.cursor < _checkpoint.cursor ||
        next.remembered < _checkpoint.remembered ||
        next.status == 'abandoned') {
      throw StateError('Pinned checkpoint changed identity or regressed');
    }
    _checkpoint = next;
    if (currentWord == null) _page = const [];
  }

  Future<void> _loadCurrent() async {
    if (_closed) return;
    if (_checkpoint.status == 'completed') {
      _page = const [];
      _setPhase(PinnedPracticePhase.completed);
      return;
    }
    if (_checkpoint.status == 'paused') {
      _setPhase(PinnedPracticePhase.paused);
      return;
    }
    if (currentWord == null) {
      _page = const [];
      _setPhase(PinnedPracticePhase.loading);
      final offset = _checkpoint.cursor;
      var limit = pageSize;
      while (true) {
        try {
          final entries = await LearningPerformanceTrace.async(
            'pinned.window_read',
            () => _readPage(
              _checkpoint.contentSnapshot.id,
              offset: offset,
              limit: limit,
            ),
          );
          if (_closed) return;
          final expected = (_checkpoint.contentSnapshot.length - offset).clamp(
            0,
            limit,
          );
          if (entries.length != expected ||
              entries.any((word) => word.id == null || word.entryUid == null)) {
            throw StateError('Incomplete pinned content window');
          }
          _pageStart = offset;
          _page = List.unmodifiable(entries);
          break;
        } on PracticeContentPageLimitException {
          if (_closed) return;
          if (limit == 1) rethrow;
          limit = (limit ~/ 2).clamp(1, pageSize);
        }
      }
    }
    _setPhase(PinnedPracticePhase.ready);
  }

  void _setPhase(PinnedPracticePhase value) {
    if (_closed) return;
    _phase = value;
    _error = null;
    notifyListeners();
  }

  Future<void> _run(Future<void> Function() action) {
    if (_closed || _operation != null) {
      return Future.error(StateError('Pinned session is closed or busy'));
    }
    final completion = Completer<void>();
    _operation = completion.future;
    unawaited(() async {
      try {
        await action();
        completion.complete();
      } catch (error, stack) {
        if (!_closed) {
          _error = error;
          _phase = PinnedPracticePhase.failed;
        }
        completion.completeError(error, stack);
      } finally {
        _operation = null;
        if (!_closed) notifyListeners();
      }
    }());
    return completion.future;
  }

  /// Closing doesn't cancel a write already accepted by the durable port.
  /// Pause is explicit; the owner chooses when to persist its lifecycle state.
  Future<void> close() {
    if (_closing != null) return _closing!;
    dispose();
    final pending = _operation;
    return _closing = () async {
      try {
        await pending;
      } catch (_) {
        /* The operation's caller gets the error. */
      }
      _pending = null;
    }();
  }

  @override
  void dispose() {
    if (_closed) return;
    _closed = true;
    _phase = PinnedPracticePhase.closed;
    _page = const [];
    _pending = null;
    super.dispose();
  }
}
