import 'dart:async';
import 'dart:isolate';

import '../models/lexicon_entry_v2.dart';
import '../repositories/lexicon_content_repository_v2.dart';
import 'lexicon_package_installer_v2.dart';
import 'lexicon_package_media_v2.dart';

class LexiconReadExceptionV2 implements Exception {
  const LexiconReadExceptionV2(this.kind, this.message);
  static const responseSizeLimit = 'responseSizeLimit';
  final String kind;
  final String message;
  @override
  String toString() => 'LexiconReadExceptionV2($kind): $message';
}

/// One selected immutable package per worker; no connection or native handle
/// crosses isolates. All decoding and integrity checks happen in the worker.
class LexiconContentWorkerV2 {
  LexiconContentWorkerV2._(this.selection, this.requestTimeout);
  static const maxPendingRequests = 8;
  final LexiconContentSelectionV2 selection;
  final Duration requestTimeout;
  final _receive = ReceivePort();
  final _exit = ReceivePort();
  final _ready = Completer<void>();
  final _closed = Completer<void>();
  final _pending = <int, Completer<Object?>>{};
  final _timers = <int, Timer>{};
  Isolate? _isolate;
  SendPort? _send;
  Timer? _closeTimer;
  var _sequence = 0;
  var _closing = false;
  var _stopped = false;
  late final int itemCount;
  late final LexiconPackageMediaV2 packageMedia;
  String get bookId => selection.bookId;
  bool get isOpen => !_closing && !_stopped;

  static Future<LexiconContentWorkerV2> open(
    LexiconContentSelectionV2 selection, {
    Duration requestTimeout = const Duration(seconds: 30),
  }) async {
    if (requestTimeout <= Duration.zero) {
      throw ArgumentError('Invalid content worker timeout');
    }
    final worker = LexiconContentWorkerV2._(selection, requestTimeout);
    worker._receive.listen(worker._handle);
    worker._exit.listen((_) {
      worker._stop(StateError('Content worker exited'));
      worker._finishClose();
    });
    final spawned =
        Isolate.spawn(
          _readLoop,
          (worker._receive.sendPort, selection),
          onError: worker._receive.sendPort,
          onExit: worker._exit.sendPort,
          errorsAreFatal: true,
          debugName: 'lexicon-content',
        ).then((isolate) {
          worker._isolate = isolate;
        });
    try {
      await Future.wait<void>([
        spawned,
        worker._ready.future.timeout(requestTimeout),
      ], eagerError: true);
      return worker;
    } catch (error) {
      worker._stop(error);
      try {
        await spawned;
      } catch (_) {
        worker._finishClose();
      }
      await worker._closed.future;
      rethrow;
    }
  }

  Future<List<LexiconItemSummaryV2>> page({
    int afterOrdinal = 0,
    int limit = 60,
  }) async => (await _request('page', [afterOrdinal, limit]) as List)
      .cast<LexiconItemSummaryV2>();

  Future<LexiconEntryV2?> detail(
    String entryId, {
    required String revision,
  }) async {
    _checkReference(LexiconEntryRefV2(entryId, revision));
    return await _request('detail', [entryId, revision]) as LexiconEntryV2?;
  }

  Future<List<LexiconEntryV2?>> details(
    List<LexiconEntryRefV2> references,
  ) async {
    if (references.length > 60) {
      throw ArgumentError('Lexical batch count limit');
    }
    for (final reference in references) {
      _checkReference(reference);
    }
    return (await _request('details', List<LexiconEntryRefV2>.of(references))
            as List)
        .cast<LexiconEntryV2?>();
  }

  Future<LexiconMediaVerificationV2>? verifyMedia(LexiconEntryV2 entry) {
    final names = packageMedia.usedFiles(entry);
    if (names.isEmpty) return null;
    return _request(
      'media',
      names.toList(growable: false),
    ).then((value) => value as LexiconMediaVerificationV2);
  }

  static void _checkReference(LexiconEntryRefV2 reference) {
    if (reference.entryId.length > 128 || reference.revision.length > 128) {
      throw ArgumentError('Lexical reference size limit');
    }
  }

  Future<Object?> _request(String operation, Object? args) {
    if (_closing || _stopped) {
      return Future.error(StateError('Content worker closed'));
    }
    if (_pending.length >= maxPendingRequests) {
      return Future.error(StateError('Content worker queue limit'));
    }
    final id = _sequence++;
    final result = Completer<Object?>();
    _pending[id] = result;
    _timers[id] = Timer(
      requestTimeout,
      () => _stop(TimeoutException('Content worker request timed out')),
    );
    _send!.send([operation, id, args]);
    return result.future;
  }

  Future<void> close() {
    if (!_closing && !_stopped) {
      _closing = true;
      _send!.send(['close']);
      _closeTimer = Timer(
        const Duration(seconds: 5),
        () => _stop(
          TimeoutException('Content worker close timed out'),
          kill: true,
        ),
      );
    }
    return _closed.future;
  }

  void _handle(Object? message) {
    // A timeout may precede the startup port. Still ask the worker to unwind
    // normally so pending file reads and SQLite handles are explicitly closed.
    if (message is List && message.isNotEmpty && message[0] == 'starting') {
      _send = message[1] as SendPort;
      if (_stopped) _send!.send(['close']);
      return;
    }
    if (_stopped) return;
    if (message == null) {
      _stop(StateError('Content worker exited'));
      return;
    }
    if (message is! List || message.isEmpty) {
      _stop(StateError('Invalid content worker response'));
      return;
    }
    switch (message[0]) {
      case 'ready':
        _send = message[1] as SendPort;
        itemCount = message[2] as int;
        packageMedia = message[3] as LexiconPackageMediaV2;
        _ready.complete();
      case 'reply':
      case 'error':
        final id = message[1] as int;
        _timers.remove(id)?.cancel();
        final result = _pending.remove(id);
        if (message[0] == 'reply') {
          result?.complete(message[2]);
        } else {
          result?.completeError(
            LexiconReadExceptionV2(message[2] as String, message[3] as String),
          );
        }
      case 'closed':
        _stop(StateError('Content worker closed'), kill: false);
      case 'startupError':
        _stop(
          LexiconReadExceptionV2(message[1] as String, message[2] as String),
        );
      default:
        // VM uncaught errors are [errorString, stackString].
        _stop(LexiconReadExceptionV2('worker', message.first.toString()));
    }
  }

  void _stop(Object reason, {bool kill = false}) {
    if (_stopped) return;
    _stopped = true;
    _closing = true;
    _closeTimer?.cancel();
    if (kill) {
      _isolate?.kill(priority: Isolate.immediate);
    } else {
      _send?.send(['close']);
      _closeTimer = Timer(const Duration(seconds: 5), () {
        _isolate?.kill(priority: Isolate.immediate);
      });
    }
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    for (final pending in _pending.values) {
      pending.completeError(reason);
    }
    _pending.clear();
    if (!_ready.isCompleted) _ready.completeError(reason);
  }

  void _finishClose() {
    if (_closed.isCompleted) return;
    _closeTimer?.cancel();
    _receive.close();
    _exit.close();
    _closed.complete();
  }
}

Future<void> _readLoop((SendPort, LexiconContentSelectionV2) input) async {
  final (reply, selection) = input;
  LexiconContentRepositoryV2? repository;
  final requests = ReceivePort();
  reply.send(['starting', requests.sendPort]);
  try {
    repository = await selection.open();
    final media = repository.hasPackageMedia
        ? await LexiconPackageMediaV2.readIndex(
            selection.directory,
            selection.packageId,
          )
        : LexiconPackageMediaV2(selection.directory);
    reply.send(['ready', requests.sendPort, repository.itemCount, media]);
    await for (final raw in requests) {
      final message = raw as List;
      if (message.first == 'close') break;
      final id = message[1] as int;
      try {
        final args = message[2] as List;
        final result = switch (message.first) {
          'page' => repository.page(
            afterOrdinal: args[0] as int,
            limit: args[1] as int,
          ),
          'detail' => repository.detail(
            args[0] as String,
            revision: args[1] as String,
          ),
          'details' => repository.details(args.cast<LexiconEntryRefV2>()),
          'media' => await media.verifyFiles(args.cast<String>()),
          _ => throw ArgumentError('Unknown content worker operation'),
        };
        reply.send(['reply', id, result]);
      } catch (error) {
        reply.send([
          'error',
          id,
          error is LexiconContentResponseLimitException
              ? LexiconReadExceptionV2.responseSizeLimit
              : error.runtimeType.toString(),
          error.toString(),
        ]);
      }
    }
  } catch (error) {
    reply.send([
      'startupError',
      error.runtimeType.toString(),
      error.toString(),
    ]);
  } finally {
    repository?.dispose();
    requests.close();
  }
  Isolate.exit(reply, ['closed']);
}
