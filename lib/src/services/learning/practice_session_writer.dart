import 'dart:async';
import 'dart:isolate';

import 'package:sqlite3/sqlite3.dart';

import 'learning_performance_trace.dart';
import 'package:uuid/uuid.dart';

import '../../models/practice_session_submission.dart';
import '../../models/practice_recovery_context.dart';
import '../../models/practice_recovered_session.dart';
import '../../models/practice_pinned_recovery_checkpoint.dart';
import '../../models/pinned_practice_outcome.dart';
import '../../models/pinned_practice_launch_cursor.dart';
import '../../models/lexicon_practice_content_snapshot_v2.dart';
import '../../repositories/native_practice_session_ledger.dart';
import '../../repositories/practice_writer_ownership.dart';

final class PracticeWriterException implements Exception {
  const PracticeWriterException(this.message);
  final String message;
  @override
  String toString() => 'PracticeWriterException: $message';
}

/// One isolate owns SQLite. Callers retain submissions until acknowledged.
/// AppState acquires ownership only during a durable answer submission.
final class PracticeSessionWriter {
  PracticeSessionWriter._(this.path, this.maxPending) {
    // The startup/close callers still receive these errors; avoid an unobserved
    // termination error when a worker dies before close is requested.
    _ready.future.ignore();
    _terminated.future.ignore();
  }

  final String path;
  final int maxPending;
  final String _owner =
      '${PracticeWriterOwnership.ownerPrefix}${const Uuid().v4()}';
  PracticeWriterOwnership? _ownership;
  final ReceivePort _replies = ReceivePort();
  final ReceivePort _exits = ReceivePort();
  final ReceivePort _errors = ReceivePort();
  final Completer<void> _ready = Completer();
  final Completer<void> _terminated = Completer();
  final Map<int, Completer<Object?>> _pending = {};
  late Isolate _isolate;
  SendPort? _commands;
  int _sequence = 0;
  bool _closing = false;
  bool _dead = false;
  Future<void>? _closeFuture;
  bool get isClosed => _dead || _closing;

  static Future<PracticeSessionWriter> open({
    required String path,
    required String backupPath,
    int maxPending = 32,
  }) async {
    if (maxPending <= 0 || maxPending > 256) {
      throw ArgumentError.value(maxPending);
    }
    final writer = PracticeSessionWriter._(path, maxPending);
    writer._replies.listen(writer._onReply);
    writer._exits.listen((_) => writer._onExit());
    writer._errors.listen((error) => writer._fail('$error'));
    var spawned = false;
    try {
      writer._ownership = PracticeWriterOwnership.acquire(path);
      writer._isolate = await Isolate.spawn(
        _practiceWriterMain,
        [writer._replies.sendPort, path, backupPath, writer._owner],
        onExit: writer._exits.sendPort,
        onError: writer._errors.sendPort,
        errorsAreFatal: true,
      );
      spawned = true;
      await writer._ready.future;
      return writer;
    } catch (error, stack) {
      if (spawned) {
        // Do not close the exit port before the exact worker has exited.
        // Its termination path releases the mutex even if lease cleanup fails.
        try {
          await writer._terminated.future;
        } catch (_) {}
      } else {
        writer._ownership?.close();
        writer._replies.close();
        writer._exits.close();
        writer._errors.close();
      }
      Error.throwWithStackTrace(
        error is PracticeWriterException
            ? error
            : PracticeWriterException('$error'),
        stack,
      );
    }
  }

  Future<void> acquire() async {
    await _request('acquire', null);
  }

  Future<void> release() async {
    await _request('release', null);
  }

  Future<int> consumeTaskOutbox() async =>
      (await _request('consumeTasks', null)) as int;

  Future<void> registerRecovery(
    PracticeRecoveryContext context,
    Map<String, Object?> view,
  ) async {
    await LearningPerformanceTrace.async(
      'recovery.register_request',
      () => _request('registerRecovery', [context.definition, view]),
    );
  }

  Future<PracticePinnedRecoveryCheckpoint> launchPinnedPractice(
    PracticeRecoveryContext context,
    Map<String, Object?> view, {
    PinnedPracticeLaunchCursor? rotation,
    bool startPaused = false,
  }) async =>
      await _request('launchPinnedPractice', [
            context.definition,
            view,
            rotation,
            startPaused,
          ])
          as PracticePinnedRecoveryCheckpoint;

  Future<void> updateRecoveryView(
    String id,
    int cursor,
    Map<String, Object?> view,
  ) async {
    await _request('recoveryView', [id, cursor, view]);
  }

  Future<void> setRecoveryStatus(String id, String status) async {
    await _request('recoveryStatus', [id, status]);
  }

  Future<List<Map<String, Object?>>> listRecovery({
    int limit = 50,
    int offset = 0,
  }) async => (await _request('listRecovery', [limit, offset]) as List)
      .map((r) => (r as Map).cast<String, Object?>())
      .toList();
  Future<PracticeRecoveredSession> readRecovery(String id) async =>
      (await LearningPerformanceTrace.async(
            'recovery.read_request',
            () => _request('readRecovery', [id]),
          ))
          as PracticeRecoveredSession;

  Future<PracticePinnedRecoveryCheckpoint> readPinnedRecovery(
    String id,
  ) async =>
      await _request('readPinnedRecovery', [id])
          as PracticePinnedRecoveryCheckpoint;

  Future<List<PracticeRecoveredAnswer>> readPinnedRecoveryAnswers(
    PracticePinnedRecoveryCheckpoint checkpoint, {
    int offset = 0,
    int limit = 60,
  }) async =>
      (await _request('readPinnedRecoveryAnswers', [
                checkpoint.sessionId,
                checkpoint.contentSnapshot.id,
                checkpoint.cursor,
                offset,
                limit,
              ])
              as List)
          .cast<PracticeRecoveredAnswer>();

  Future<PinnedPracticeOutcome> readPinnedOutcome(
    PracticePinnedRecoveryCheckpoint checkpoint,
  ) async =>
      await _request('readPinnedOutcome', [checkpoint])
          as PinnedPracticeOutcome;

  Future<List<int>> readPinnedOutcomePositions(
    PracticePinnedRecoveryCheckpoint checkpoint,
    PinnedPracticeSubset subset, {
    int offset = 0,
    int limit = 60,
    bool confirmedUnique = false,
  }) async =>
      (await _request('readPinnedOutcomePositions', [
                checkpoint,
                subset.name,
                offset,
                limit,
                confirmedUnique,
              ])
              as List)
          .cast<int>();

  Future<LexiconPracticeContentSnapshotV2> forkPinnedOutcome(
    PracticePinnedRecoveryCheckpoint checkpoint,
    PinnedPracticeSubset subset, {
    required String requestId,
  }) async =>
      await _request('forkPinnedOutcome', [checkpoint, subset.name, requestId])
          as LexiconPracticeContentSnapshotV2;

  Future<LexiconPracticeContentSnapshotV2> forkPinnedReading(
    PracticePinnedRecoveryCheckpoint checkpoint,
    List<int> positions,
    String requestId,
  ) async =>
      await _request('forkPinnedReading', [checkpoint, positions, requestId])
          as LexiconPracticeContentSnapshotV2;

  Future<PracticePinnedRecoveryCheckpoint> launchPinnedReading(
    PracticePinnedRecoveryCheckpoint checkpoint,
    List<int> positions,
    String title,
    String requestId,
  ) async =>
      await _request('launchPinnedReading', [
            checkpoint,
            positions,
            title,
            requestId,
          ])
          as PracticePinnedRecoveryCheckpoint;

  Future<void> startSession({
    required String sessionId,
    required String title,
    required List<int?> wordIds,
  }) async {
    await _request('start', [sessionId, title, List<int?>.of(wordIds)]);
  }

  Future<Map<String, Object?>> submit(PracticeSessionSubmission answer) async =>
      (await _request('submit', [
                answer.sessionId,
                answer.questionIndex,
                answer.payload,
              ])
              as Map)
          .cast<String, Object?>();

  /// One request for a registered session. The answer and outbox still use
  /// distinct transactions, and a failed outbox write leaves its intent queued.
  Future<(Map<String, Object?>, (String, String)?)> submitWithLease(
    PracticeSessionSubmission answer,
  ) async =>
      await _request('submitWithLease', [
            answer.sessionId,
            answer.questionIndex,
            answer.payload,
          ])
          as (Map<String, Object?>, (String, String)?);

  Future<Object?> _request(
    String operation,
    Object? arguments, {
    bool closing = false,
  }) {
    if (_dead || (_closing && !closing)) {
      return Future.error(StateError('Practice writer is closed'));
    }
    if (!closing && _pending.length >= maxPending) {
      return Future.error(StateError('Practice write queue is full'));
    }
    final id = ++_sequence;
    final completion = Completer<Object?>();
    _pending[id] = completion;
    _commands!.send([id, operation, arguments]);
    return completion.future;
  }

  void _onReply(dynamic message) {
    final response = message as List;
    if (response[0] == 0) {
      if (response[1] == true) {
        _commands = response[2] as SendPort;
        if (!_ready.isCompleted) _ready.complete();
      } else {
        _fail('${response[2]}');
      }
      return;
    }
    final completion = _pending.remove(response[0]);
    if (completion == null) return;
    if (response[1] == true) {
      completion.complete(response[2]);
    } else {
      completion.completeError(PracticeWriterException('${response[2]}'));
    }
  }

  void _fail(String message) {
    final error = PracticeWriterException(message);
    if (!_ready.isCompleted) _ready.completeError(error);
    for (final completion in _pending.values) {
      completion.completeError(error);
    }
    _pending.clear();
  }

  void _onExit() {
    _dead = true;
    _fail(
      'Practice worker exited; a missing acknowledgement may have committed',
    );
    // Only after this exact worker has exited may its lease be recovered.
    // Never steal a different writer's lease or release on timeout/cancellation.
    try {
      final connection = sqlite3.open(path, mode: OpenMode.readWrite);
      try {
        if (connection
            .select(
              "SELECT 1 FROM sqlite_master WHERE type='table' AND name='practice_writer_lease'",
            )
            .isNotEmpty) {
          connection.execute(
            'DELETE FROM practice_writer_lease WHERE owner=?',
            [_owner],
          );
        }
      } finally {
        connection.dispose();
      }
      if (!_terminated.isCompleted) _terminated.complete();
    } catch (error, stack) {
      if (!_terminated.isCompleted) _terminated.completeError(error, stack);
    }
    _ownership?.close();
    _ownership = null;
    _replies.close();
    _exits.close();
    _errors.close();
  }

  Future<void> close() => _closeFuture ??= _close();

  Future<void> _close() async {
    if (_dead) return _terminated.future;
    _closing = true;
    try {
      // FIFO close is reserved even when the bounded work queue is full.
      await _request('close', null, closing: true);
    } finally {
      _isolate.kill(priority: Isolate.immediate);
      await _terminated.future;
    }
  }
}

Map<String, Object?> _commitAnswer(
  NativePracticeSessionLedger ledger,
  List arguments,
) => LearningPerformanceTrace.sync(
  'worker.commit_transaction',
  () => ledger.commit(
    arguments[0] as String,
    arguments[1] as int,
    arguments[2] as String,
  ),
);

(Map<String, Object?>, (String, String)?) _submitWithLease(
  NativePracticeSessionLedger ledger,
  List arguments,
) {
  ledger.acquire();
  try {
    final result = _commitAnswer(ledger, arguments);
    try {
      while (ledger.consumeTaskOutbox() == 64) {
        // Continue with a new bounded transaction, under the same lease.
      }
      return (result, null);
    } catch (error, stack) {
      return (result, (error.toString(), stack.toString()));
    }
  } finally {
    ledger.release();
  }
}

void _practiceWriterMain(List<Object?> args) {
  final replies = args[0] as SendPort;
  NativePracticeSessionLedger? ledger;
  try {
    ledger = NativePracticeSessionLedger.open(
      path: args[1] as String,
      backupPath: args[2] as String,
      owner: args[3] as String,
    );
    final commands = ReceivePort();
    replies.send([0, true, commands.sendPort]);
    commands.listen((dynamic message) {
      final command = message as List;
      final id = command[0] as int;
      try {
        final arguments = command[2] as List?;
        Object? result;
        switch (command[1]) {
          case 'acquire':
            ledger!.acquire();
          case 'release':
            ledger!.release();
          case 'consumeTasks':
            result = ledger!.consumeTaskOutbox();
          case 'start':
            ledger!.startSession(
              arguments![0] as String,
              arguments[1] as String,
              (arguments[2] as List).cast<int?>(),
            );
          case 'registerRecovery':
            LearningPerformanceTrace.sync(
              'worker.register_recovery',
              () => ledger!.registerRecovery(
                arguments![0] as String,
                (arguments[1] as Map).cast<String, Object?>(),
              ),
            );
          case 'launchPinnedPractice':
            result = ledger!.launchPinnedPractice(
              arguments![0] as String,
              (arguments[1] as Map).cast<String, Object?>(),
              arguments[2] as PinnedPracticeLaunchCursor?,
              startPaused: arguments[3] as bool,
            );
          case 'recoveryView':
            ledger!.updateRecoveryView(
              arguments![0] as String,
              arguments[1] as int,
              (arguments[2] as Map).cast<String, Object?>(),
            );
          case 'recoveryStatus':
            ledger!.setRecoveryStatus(
              arguments![0] as String,
              arguments[1] as String,
            );
          case 'listRecovery':
            result = ledger!.listRecovery(
              arguments![0] as int,
              arguments[1] as int,
            );
          case 'readRecovery':
            result = LearningPerformanceTrace.sync(
              'worker.read_recovery',
              () => ledger!.readRecovery(arguments![0] as String),
            );
          case 'readPinnedRecovery':
            result = ledger!.readPinnedRecovery(arguments![0] as String);
          case 'readPinnedRecoveryAnswers':
            result = ledger!.readPinnedRecoveryAnswers(
              arguments![0] as String,
              arguments[1] as String,
              arguments[2] as int,
              arguments[3] as int,
              arguments[4] as int,
            );
          case 'readPinnedOutcome':
            result = ledger!.readPinnedOutcome(
              arguments![0] as PracticePinnedRecoveryCheckpoint,
            );
          case 'readPinnedOutcomePositions':
            result = ledger!.readPinnedOutcomePositions(
              arguments![0] as PracticePinnedRecoveryCheckpoint,
              PinnedPracticeSubset.values.byName(arguments[1] as String),
              arguments[2] as int,
              arguments[3] as int,
              confirmedUnique: arguments[4] as bool,
            );
          case 'forkPinnedOutcome':
            result = ledger!.forkPinnedOutcome(
              arguments![0] as PracticePinnedRecoveryCheckpoint,
              PinnedPracticeSubset.values.byName(arguments[1] as String),
              arguments[2] as String,
            );
          case 'forkPinnedReading':
            result = ledger!.forkPinnedReading(
              arguments![0] as PracticePinnedRecoveryCheckpoint,
              (arguments[1] as List).cast<int>(),
              arguments[2] as String,
            );
          case 'launchPinnedReading':
            result = ledger!.launchPinnedReading(
              arguments![0] as PracticePinnedRecoveryCheckpoint,
              (arguments[1] as List).cast<int>(),
              arguments[2] as String,
              arguments[3] as String,
            );
          case 'submit':
            result = _commitAnswer(ledger!, arguments!);
          case 'submitWithLease':
            result = _submitWithLease(ledger!, arguments!);
          case 'close':
            ledger!.close();
            ledger = null;
          default:
            throw StateError('Unknown practice writer operation');
        }
        replies.send([id, true, result]);
      } catch (error) {
        replies.send([id, false, error.toString()]);
      }
    });
  } catch (error) {
    ledger?.close();
    Isolate.exit(replies, [0, false, error.toString()]);
  }
}
