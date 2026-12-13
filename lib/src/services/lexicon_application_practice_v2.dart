part of 'lexicon_application_catalog_v2.dart';

typedef _PinnedPracticeDetails = ({
  String snapshotId,
  LexiconContentWorkerV2 reader,
  Map<(String, String), LexiconEntryV2> entries,
});

extension LexiconApplicationPracticeV2 on LexiconApplicationCatalogV2 {
  Future<LexiconPracticeContentSnapshotV2> capturePracticeContent({
    required int wordbookId,
    required List<int> orderedIds,
    String? requestId,
    PracticeContentScopeV2 scope = PracticeContentScopeV2.wordbook,
  }) {
    if (_closed || _writes.length >= 8) {
      return Future.error(StateError('Catalog closed or write queue full'));
    }
    if (wordbookId < 1 ||
        orderedIds.isEmpty ||
        orderedIds.length > maxPracticeSessionWords) {
      return Future.error(ArgumentError('Invalid practice content queue'));
    }
    final path = application.dbPath;
    final ids = List<int>.unmodifiable(orderedIds);
    final operation = _capturePracticeContent(
      path,
      wordbookId,
      ids,
      requestId,
      scope,
    );
    _writes.add(operation);
    return operation.whenComplete(() => _writes.remove(operation));
  }

  LexiconPracticeContentSnapshotV2 practiceContentSnapshot(String id) {
    if (_closed) throw StateError('Catalog closed');
    return _practiceContent.snapshot(id);
  }

  /// Reopen by durable snapshot ID, preserving question order and duplicates.
  /// The caller may lower limit on a byte-limit failure; no partial page leaks.
  Future<List<LexiconWordProjectionV2>> readPracticeContent(
    String snapshotId, {
    required LexiconFieldLabelV2 fieldLabel,
    int offset = 0,
    int limit = 20,
    LexiconMediaResolverV2? resolveMedia,
    bool rememberForQuestions = false,
  }) => _enqueueRead(
    () => _readPracticeContent(
      snapshotId,
      offset,
      limit,
      fieldLabel,
      resolveMedia,
      rememberForQuestions: rememberForQuestions,
    ),
  );

  Future<List<LexiconWordProjectionV2>> _readPracticeContent(
    String id,
    int offset,
    int limit,
    LexiconFieldLabelV2 fieldLabel,
    LexiconMediaResolverV2? resolveMedia, {
    bool rememberForQuestions = false,
  }) async {
    if (_closed) throw StateError('Catalog closed');
    if (rememberForQuestions) _practiceDetails = null;
    final rows = _practiceContent.page(id, offset: offset, limit: limit);
    return _projectPracticeRows(
      rows,
      fieldLabel,
      resolveMedia,
      snapshotId: id,
      rememberForQuestions: rememberForQuestions,
    );
  }

  Future<List<LexiconWordProjectionV2>> readPracticeContentPositions(
    String snapshotId,
    List<int> positions, {
    required LexiconFieldLabelV2 fieldLabel,
    LexiconMediaResolverV2? resolveMedia,
  }) {
    if (positions.length > 60) {
      return Future.error(ArgumentError('Pinned position page limit'));
    }
    final captured = List<int>.unmodifiable(positions);
    return _enqueueRead(() async {
      if (_closed) throw StateError('Catalog closed');
      return _projectPracticeRows(
        _practiceContent.positions(snapshotId, captured),
        fieldLabel,
        resolveMedia,
      );
    });
  }

  Future<List<LexiconWordProjectionV2>> _projectPracticeRows(
    List<Map<String, Object?>> rows,
    LexiconFieldLabelV2 fieldLabel,
    LexiconMediaResolverV2? resolveMedia, {
    String? snapshotId,
    bool rememberForQuestions = false,
  }) async {
    final result = <LexiconWordProjectionV2>[];
    var bytes = 0;
    var batchLimit = rows.length;
    for (var start = 0; start < rows.length;) {
      final bookId = rows[start]['book_id'] as String;
      final packageId = rows[start]['package_id'] as String;
      var end = start + 1;
      while (end < rows.length &&
          end - start < batchLimit &&
          rows[end]['book_id'] == bookId &&
          rows[end]['package_id'] == packageId) {
        end++;
      }
      final selected = installer.retained(bookId, packageId);
      final reader = await _reader(selected);
      final references = [
        for (var index = start; index < end; index++)
          LexiconEntryRefV2(
            rows[index]['entry_id'] as String,
            rows[index]['revision'] as String,
          ),
      ];
      final List<LexiconEntryV2?> entries;
      try {
        if (references.length == 1) {
          final ref = references.single;
          final cached = _practiceDetails;
          final entry =
              cached != null &&
                  cached.snapshotId == snapshotId &&
                  identical(cached.reader, reader)
              ? cached.entries[(ref.entryId, ref.revision)]
              : null;
          if (entry != null) {
            LearningPerformanceTrace.instant('pinned.window_detail_hit');
          }
          entries = [
            entry ?? await reader.detail(ref.entryId, revision: ref.revision),
          ];
        } else {
          entries = await reader.details(references);
        }
      } on LexiconReadExceptionV2 catch (error) {
        if (error.kind != LexiconReadExceptionV2.responseSizeLimit ||
            references.length == 1) {
          rethrow;
        }
        // The worker refused to decode an oversized batch. The page still
        // has its own limit after overlays and presentation are applied.
        batchLimit = references.length ~/ 2;
        continue;
      }
      if (entries.length != references.length) {
        throw StateError('Incomplete pinned lexical response');
      }
      for (final (index, entry) in entries.indexed) {
        final projection = await _projectPracticeRow(
          rows[start + index],
          entry,
          reader,
          fieldLabel,
          resolveMedia,
        );
        bytes +=
            utf8.encode(projection.content.toJson()).length +
            utf8.encode(jsonEncode(projection.word.toJsonMap())).length +
            1024;
        if (bytes > 8 * 1024 * 1024) {
          throw const PracticeContentPageLimitException();
        }
        result.add(projection);
      }
      // Keep only one raw worker response, bounded by its decoded byte limit.
      // Projection always rechecks the row, overlay and media for the caller.
      if (rememberForQuestions &&
          snapshotId != null &&
          start == 0 &&
          end == rows.length) {
        _practiceDetails = (
          snapshotId: snapshotId,
          reader: reader,
          entries: {
            for (final (index, ref) in references.indexed)
              (ref.entryId, ref.revision): entries[index]!,
          },
        );
      }
      start = end;
    }
    return List.unmodifiable(result);
  }

  Future<LexiconWordProjectionV2> _projectPracticeRow(
    Map<String, Object?> row,
    LexiconEntryV2? entry,
    LexiconContentWorkerV2 reader,
    LexiconFieldLabelV2 fieldLabel,
    LexiconMediaResolverV2? resolveMedia,
  ) async {
    if (entry == null) throw StateError('Missing pinned lexical content');
    if (_closed) throw StateError('Catalog closed');
    final binding = LexiconStudyBindingV2.fromJson({
      for (final key in [
        'local_id',
        'study_id',
        'book_id',
        'book_item_id',
        'entry_id',
        'legacy_word_id',
      ])
        key: row[key],
    });
    final view = _userStore.resolvePinned(
      binding.studyId,
      entry,
      LexiconOverlayPinV2(
        version: row['overlay_version'] as int,
        revision: row['overlay_revision'] as String?,
        eventId: row['overlay_event_id'] as String?,
      ),
    );
    final pending = reader.verifyMedia(view.resolution.entry);
    final checked = pending == null
        ? const <String, (DateTime, DateTime)>{}
        : await pending;
    if (_closed) throw StateError('Catalog closed');
    return LexiconWordProjectionV2.fromView(
      view: view,
      binding: binding,
      wordbookId: row['source_wordbook_id'] as int,
      ordinal: row['ordinal'] as int,
      glossLanguage: row['gloss_language'] as String,
      packageId: reader.selection.packageId,
      fieldLabel: fieldLabel,
      resolveMedia: _mediaResolver(
        reader,
        binding.bookId,
        resolveMedia,
        checked,
      ),
    );
  }
}

// A separate closure scope avoids sharing the catalog's whenComplete context
// (which contains native connections and unsendable pending Futures).
Future<LexiconPracticeContentSnapshotV2> _capturePracticeContent(
  String path,
  int wordbookId,
  List<int> ids,
  String? requestId,
  PracticeContentScopeV2 scope,
) => Isolate.run(
  () => LexiconPracticeContentStoreV2.capture(
    path,
    wordbookId,
    ids,
    requestId: requestId,
    scope: scope,
  ),
);
