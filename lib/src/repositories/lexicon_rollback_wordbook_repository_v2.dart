import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/lexicon_presentation_v2.dart';
import '../models/lexicon_practice_content_snapshot_v2.dart';
import '../models/practice_question_type.dart';
import '../models/practice_session_limits.dart';
import '../models/word_entry.dart';
import '../services/database_service_native.dart';
import '../services/learning/pinned_practice_question.dart';
import '../services/learning/pinned_practice_question_builder.dart';
import '../services/lexicon_rollback_practice_v2.dart';
import '../services/lexicon_rollback_capture_v2.dart';
import 'pinned_practice_content_repository.dart';
import 'wordbook_repository.dart';

/// Current words use legacy CRUD; historical practice uses immutable content.
/// The caller owns the application connection and closes this adapter first.
class LexiconRollbackWordbookRepositoryV2 extends DatabaseWordbookRepository
    implements PinnedPracticeContentRepository {
  LexiconRollbackWordbookRepositoryV2._(
    super.database,
    this._history,
    this.presentation,
  );

  static Future<LexiconRollbackWordbookRepositoryV2> open(
    AppDatabaseService application,
    String directory, {
    required LexiconPresentationV2 Function() presentation,
  }) async {
    final root = await Directory(directory).resolveSymbolicLinks();
    final path = await File(application.dbPath).resolveSymbolicLinks();
    final expected = await File(
      p.join(root, 'application.sqlite'),
    ).resolveSymbolicLinks();
    if (!p.equals(path, expected)) {
      throw StateError('Rollback repository application path mismatch');
    }
    assertIsolatedApplicationConnection(application.isolatedConnection);
    assertCompletedLexiconAdoption(application.isolatedConnection);
    final history = await LexiconRollbackPracticeV2.open(root);
    return LexiconRollbackWordbookRepositoryV2._(
      application,
      history,
      presentation,
    );
  }

  final LexiconRollbackPracticeV2 _history;
  final LexiconPresentationV2 Function() presentation;
  final _questions = PinnedPracticeQuestionBuilder();
  Future<void> _tail = Future<void>.value();
  Future<void>? _closing;
  int _pending = 0;
  bool _closed = false;

  Future<T> _read<T>(Future<T> Function() action) {
    if (_closed || _pending >= 8) {
      return Future.error(StateError('Rollback reader closed or queue full'));
    }
    _pending++;
    final result = _tail.then((_) async {
      if (_closed) throw StateError('Rollback reader closed');
      final value = await action();
      if (_closed) throw StateError('Rollback reader closed');
      return value;
    });
    _tail = result
        .then<void>((_) {}, onError: (Object _) {})
        .whenComplete(() => _pending--);
    return result;
  }

  Future<List<WordEntry>> _page(
    String id,
    int offset,
    int limit,
    LexiconPresentationV2 context,
  ) async {
    // Yield between bounded pages so cancellation/close can interrupt a pool.
    await Future<void>.delayed(Duration.zero);
    if (_closed) throw StateError('Rollback reader closed');
    return _history.wordPage(
      id,
      offset: offset,
      limit: limit,
      fieldLabel: context.fieldLabel,
    );
  }

  @override
  Future<LexiconPracticeContentSnapshotV2> capturePracticeContent({
    required int wordbookId,
    required List<int> orderedIds,
    String? requestId,
    PracticeContentScopeV2 scope = PracticeContentScopeV2.wordbook,
  }) {
    if (orderedIds.isEmpty || orderedIds.length > maxPracticeSessionWords) {
      return Future.error(ArgumentError('Invalid rollback capture queue'));
    }
    final ids = List<int>.unmodifiable(orderedIds);
    return _read(
      () => captureRollbackPracticeContentV2(
        applicationPath: databasePath,
        wordbookId: wordbookId,
        orderedIds: ids,
        requestId: requestId,
        scope: scope,
      ),
    );
  }

  @override
  Future<List<WordEntry>> readPracticeContent(
    String snapshotId, {
    required int offset,
    required int limit,
  }) {
    final context = presentation();
    return _read(() => _page(snapshotId, offset, limit, context));
  }

  @override
  Future<List<WordEntry>> readPracticeContentPositions(
    String snapshotId,
    List<int> positions,
  ) {
    if (positions.length > 60) {
      return Future.error(ArgumentError('Pinned position page limit'));
    }
    final captured = List<int>.unmodifiable(positions);
    final context = presentation();
    return _read(
      () async => _history.wordPositions(
        snapshotId,
        captured,
        fieldLabel: context.fieldLabel,
      ),
    );
  }

  @override
  Future<PinnedPracticeQuestion> preparePracticeQuestion(
    String snapshotId,
    int position,
    PracticeQuestionType requested,
  ) {
    final context = presentation();
    return _read(
      () => _questions.prepare(
        snapshot: _history.snapshot(snapshotId),
        position: position,
        requested: requested,
        presentationRevision: context.revision,
        readPage: (offset, limit) => _page(snapshotId, offset, limit, context),
      ),
    );
  }

  Future<void> close() {
    _closed = true;
    return _closing ??= _close();
  }

  Future<void> _close() async {
    await _tail;
    _questions.close();
    _history.close();
  }
}
