import 'dart:convert';
import 'dart:isolate';
import 'dart:math';

import 'package:sqlite3/sqlite3.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:uuid/uuid.dart';

import '../models/word_entry.dart';
import '../models/lexicon_entry_v2.dart';
import '../models/lexicon_local_media_reference_v2.dart';
import '../models/lexicon_collection_import_v2.dart';
import '../models/lexicon_revision_v2.dart';
import '../models/lexicon_overlay_v2.dart';
import '../models/lexicon_edit_draft_v2.dart';
import '../models/lexicon_book_update_v2.dart';
import '../models/lexicon_book_update_preview_v2.dart';
import '../models/lexicon_application_backup_v2.dart';
import 'lexicon_application_backup_v2.dart';
import '../models/practice_session_limits.dart';
import '../models/practice_question_type.dart';
import 'learning/pinned_practice_question_builder.dart';
import 'learning/pinned_practice_question.dart';
import 'learning/learning_performance_trace.dart';
import '../repositories/lexicon_content_repository_v2.dart';
import '../repositories/lexicon_user_store_v2.dart';
import '../repositories/lexicon_practice_content_store_v2.dart';
import '../utils/search_text_normalizer.dart' as search_text;
import 'database_service_native.dart';
import 'wordbook_scope_query.dart'
    show lexiconWordbookScopeViewSql, usesReferencedWordbookScope;
import 'lexicon_content_worker_v2.dart';
import 'lexicon_package_installer_v2.dart';
import 'lexicon_package_media_v2.dart';
import 'lexicon_reference_layout_v2.dart';
import 'lexicon_word_projection_v2.dart';
import 'lexicon_frozen_media_v2.dart';
import 'lexicon_local_media_draft_v2.dart';
import 'lexicon_wordbook_export_v2.dart';
import '../models/lexicon_wordbook_export_v2.dart';

part 'lexicon_application_catalog_schema_v2.dart';
part 'lexicon_application_catalog_import_v2.dart';
part 'lexicon_application_legacy_adoption_v2.dart';
part 'lexicon_application_update_v2.dart';
part 'lexicon_application_update_preview_v2.dart';
part 'lexicon_application_update_commit_v2.dart';
part 'lexicon_application_edit_v2.dart';
part 'lexicon_application_practice_v2.dart';
part 'lexicon_application_practice_questions_v2.dart';

/// The supplied complete application database remains the sole user-state DB.
/// Native words are disposable search/summary projections, never full content.
class LexiconApplicationCatalogV2 {
  LexiconApplicationCatalogV2._(
    this.application,
    this.installer,
    this._userStore,
    this._practiceContent,
    this._frozenMedia,
  );
  final AppDatabaseService application;
  final LexiconPackageInstallerV2 installer;
  final LexiconUserStoreV2 _userStore;
  final LexiconPracticeContentStoreV2 _practiceContent;
  final LexiconFrozenMediaV2 _frozenMedia;
  final _practiceQuestions = PinnedPracticeQuestionBuilder();
  _PinnedPracticeDetails? _practiceDetails;
  final _writes = <Future<Object?>>{};
  static const _openReaderLimit = 2;
  final _readers = <(String, String, String), LexiconContentWorkerV2>{};
  Future<void> _tail = Future<void>.value();
  Future<void>? _closeFuture;
  var _pendingReads = 0;
  var _closed = false;
  Database get _db => application.isolatedConnection;

  String? detailsRevision(WordEntry entry) {
    if (_closed) throw StateError('Lexicon application catalog closed');
    final rows = _db.select(
      '''SELECT r.package_id,r.revision,b.gloss_language,
      COALESCE(o.version,0) AS overlay_version,s.study_id
      FROM v2_app_word_refs r JOIN words w ON w.id=r.word_id
      JOIN v2_study_items s ON s.study_id=r.study_id
      JOIN v2_app_books b ON b.wordbook_id=w.wordbook_id
      LEFT JOIN v2_overlays o ON o.study_id=r.study_id
      WHERE w.id=? AND w.wordbook_id=?''',
      [entry.id, entry.wordbookId],
    );
    if (rows.isEmpty) {
      if (_db.select('SELECT 1 FROM v2_app_books WHERE wordbook_id=?', [
        entry.wordbookId,
      ]).isNotEmpty) {
        throw StateError('Missing lexical study identity');
      }
      return null;
    }
    if (rows.single['study_id'] != entry.entryUid) {
      throw StateError('Mismatched lexical study identity');
    }
    return jsonEncode(rows.single.values.toList());
  }

  static Future<LexiconApplicationCatalogV2> open(
    AppDatabaseService application,
    String contentRoot, {
    bool compactReferences = false,
  }) async {
    final db = application.isolatedConnection;
    assertIsolatedApplicationConnection(db);
    assertCompletedLexiconAdoption(db);
    if (db
        .select(
          "SELECT 1 FROM sqlite_master WHERE type='table' AND name='lexicon_rollback_meta'",
        )
        .isNotEmpty) {
      throw StateError(
        'Legacy rollback content cannot initialize a canonical catalog',
      );
    }
    final userStore = LexiconUserStoreV2(db);
    final installer = await LexiconPackageInstallerV2.open(db, contentRoot);
    _ensureApplicationCatalog(
      db,
      compactNewCatalog: true,
      compactReferences: compactReferences,
    );
    application.initializeLexiconCollections();
    final practiceContent = LexiconPracticeContentStoreV2(db);
    createLexiconLocalMediaSchemaV2(db);
    final frozenMedia = await LexiconFrozenMediaV2.open(db, installer.root);
    return LexiconApplicationCatalogV2._(
      application,
      installer,
      userStore,
      practiceContent,
      frozenMedia!,
    );
  }

  Future<int> installNewBook(
    String source, {
    required String name,
    required String glossLanguage,
    String? expectedPackageId,
  }) {
    final operation = _install(
      source,
      name: name,
      glossLanguage: glossLanguage,
      expectedPackageId: expectedPackageId,
    );
    _writes.add(operation);
    return operation.whenComplete(() => _writes.remove(operation));
  }

  Set<String> installedBookIds() => installedBookVersions().keys.toSet();

  Map<String, ({int wordbookId, String packageId})> installedBookVersions() {
    if (_closed) throw StateError('Lexicon application catalog closed');
    return {
      for (final row in _db.select(
        'SELECT book_id,wordbook_id,package_id FROM v2_app_books',
      ))
        row['book_id'] as String: (
          wordbookId: row['wordbook_id'] as int,
          packageId: row['package_id'] as String,
        ),
    };
  }

  Future<LexiconApplicationBackupV2> backupApplication(String outputRoot) {
    if (_closed) return Future.error(StateError('Catalog closed'));
    final operation = createLexiconApplicationBackupV2(
      databasePath: application.dbPath,
      contentRoot: installer.root,
      outputRoot: outputRoot,
    );
    _writes.add(operation);
    return operation.whenComplete(() => _writes.remove(operation));
  }

  Future<LexiconBookUpdatePreviewV2> previewBookUpdate(
    String source, {
    required int wordbookId,
    String? expectedPackageId,
  }) {
    if (_closed) return Future.error(StateError('Catalog closed'));
    if (wordbookId < 1) return Future.error(ArgumentError('Invalid book'));
    final operation = _runBookUpdatePreview(
      application.dbPath,
      installer.root,
      source,
      wordbookId,
      expectedPackageId,
    );
    _writes.add(operation);
    return operation.whenComplete(() => _writes.remove(operation));
  }

  Future<LexiconBookUpdateV2> updateBook(
    String source, {
    required int wordbookId,
    required int expectedGeneration,
    required String requestId,
    String? expectedPackageId,
  }) {
    if (_closed) return Future.error(StateError('Catalog closed'));
    if (wordbookId < 1 ||
        expectedGeneration < 1 ||
        !Uuid.isValidUUID(fromString: requestId)) {
      return Future.error(ArgumentError('Invalid book update request'));
    }
    final operation = _runBookUpdate(
      application.dbPath,
      installer.root,
      source,
      wordbookId,
      expectedGeneration,
      requestId,
      expectedPackageId,
    );
    _writes.add(operation);
    return operation.whenComplete(() => _writes.remove(operation));
  }

  int? bookGeneration(int wordbookId) {
    if (_closed) return null;
    final rows = _db.select(
      'SELECT generation FROM v2_app_books WHERE wordbook_id=?',
      [wordbookId],
    );
    return rows.isEmpty ? null : rows.single['generation'] as int;
  }

  Future<LexiconWordbookExportV2> exportWordbookContent(
    int wordbookId,
    String outputRoot,
  ) {
    if (_closed) return Future.error(StateError('Catalog closed'));
    final path = application.dbPath;
    final root = installer.root;
    final operation = runLexiconWordbookExportV2(
      path,
      root,
      wordbookId,
      outputRoot,
    );
    _writes.add(operation);
    return operation.whenComplete(() => _writes.remove(operation));
  }

  bool canExportWordbookContent(int wordbookId) =>
      !_closed &&
      (_db.select('SELECT 1 FROM v2_app_books WHERE wordbook_id=?', [
            wordbookId,
          ]).isNotEmpty ||
          usesReferencedWordbookScope(_db, wordbookId));

  bool canImportCollection(int wordbookId) =>
      !_closed && usesReferencedWordbookScope(_db, wordbookId);

  Future<LexiconCollectionImportV2> importCollection(
    int wordbookId,
    String directory, {
    LexiconCollectionImportV2? confirmedPreview,
  }) {
    if (!canImportCollection(wordbookId)) {
      return Future.error(StateError('Collection import unavailable'));
    }
    final operation = runLexiconCollectionImportV2(
      application.dbPath,
      installer.root,
      wordbookId,
      directory,
      confirmedPreview: confirmedPreview,
    );
    _writes.add(operation);
    return operation.whenComplete(() => _writes.remove(operation));
  }

  Future<int> _install(
    String source, {
    required String name,
    required String glossLanguage,
    String? expectedPackageId,
  }) async {
    if (_closed) throw StateError('Lexicon application catalog closed');
    if (name.trim().isEmpty ||
        name.length > 1000 ||
        !RegExp(
          r'^[A-Za-z]{2,8}(-[A-Za-z0-9]{1,8})*$',
        ).hasMatch(glossLanguage)) {
      throw ArgumentError('Invalid installed book metadata');
    }
    final prepared = await installer.prepare(
      source,
      expectedPackageId: expectedPackageId,
    );
    if (_closed) throw StateError('Lexicon application catalog closed');
    final expected = installer.active(prepared.bookId)?.generation ?? 0;
    final path = application.dbPath;
    final root = installer.root;
    // Capture only transferable values, never this catalog or the native DB.
    return Isolate.run(
      () => _stageAndActivate(
        path,
        root,
        prepared,
        expected,
        name,
        glossLanguage,
      ),
    );
  }

  Future<WordEntry?> hydrate(
    WordEntry summary, {
    required LexiconFieldLabelV2 fieldLabel,
    LexiconMediaResolverV2? resolveMedia,
  }) => _enqueueRead(() => _hydrate(summary, fieldLabel, resolveMedia));

  Future<T> _enqueueRead<T>(Future<T> Function() read) {
    if (_closed || _pendingReads >= 8) {
      return Future.error(StateError('Catalog closed or read queue full'));
    }
    _pendingReads++;
    final result = _tail.then((_) => read());
    _tail = result
        .then<void>((_) {}, onError: (Object _) {})
        .whenComplete(() => _pendingReads--);
    return result;
  }

  Future<WordEntry?> _hydrate(
    WordEntry summary,
    LexiconFieldLabelV2 fieldLabel,
    LexiconMediaResolverV2? resolveMedia,
  ) async {
    if (_closed) throw StateError('Lexicon application catalog closed');
    final rows = _db.select(
      '''SELECT s.*,r.package_id,r.revision,w.sort_index,
      b.gloss_language FROM v2_app_word_refs r
      JOIN v2_study_items s ON s.study_id=r.study_id
      JOIN words w ON w.id=r.word_id JOIN v2_app_books b ON b.wordbook_id=w.wordbook_id
      WHERE w.id=? AND w.wordbook_id=?''',
      [summary.id, summary.wordbookId],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    if (row['study_id'] != summary.entryUid) {
      throw StateError('Mismatched lexical study identity');
    }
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
    final selected = _selectionForWord(summary.id!, row);
    final reader = await _reader(selected);
    final entry = await reader.detail(
      binding.entryId,
      revision: row['revision'] as String,
    );
    if (entry == null) return null;
    WordEntry project(
      LexiconUserViewV2 view,
      LexiconMediaVerificationV2 checked,
    ) => LexiconWordProjectionV2.fromView(
      view: view,
      binding: binding,
      wordbookId: summary.wordbookId,
      ordinal: row['sort_index'] as int,
      glossLanguage: row['gloss_language'] as String,
      packageId: selected.packageId,
      fieldLabel: fieldLabel,
      resolveMedia: _mediaResolver(
        reader,
        binding.bookId,
        resolveMedia,
        checked,
      ),
    ).word;

    final (view, word, pending) = _detailSnapshot(summary, row, () {
      final view = _userStore.resolve(binding.studyId, entry);
      final pending = reader.verifyMedia(view.resolution.entry);
      return (view, pending == null ? project(view, const {}) : null, pending);
    });
    if (pending == null) return word;

    final checked = await pending;
    return _detailSnapshot(summary, row, () {
      if (_userStore.overlayVersion(binding.studyId) != view.overlayVersion) {
        throw StateError('Overlay changed during detail read');
      }
      return project(view, checked);
    });
  }

  T _detailSnapshot<T>(
    WordEntry summary,
    Map<String, Object?> expectedBinding,
    T Function() action,
  ) {
    if (_closed) throw StateError('Lexicon application catalog closed');
    _db.execute('BEGIN');
    try {
      // Both worker awaits allow a background update to commit.
      if (!mapEquals(expectedBinding, _editBinding(summary))) {
        throw StateError('Content changed during detail read');
      }
      final result = action();
      _db.execute('COMMIT');
      return result;
    } catch (_) {
      if (!_db.autocommit) _db.execute('ROLLBACK');
      rethrow;
    }
  }

  LexiconContentSelectionV2 _selectionForWord(
    int wordId,
    Map<String, Object?> row,
  ) {
    final bookId = row['book_id'] as String;
    final packageId = row['package_id'] as String;
    if (_db.select('SELECT 1 FROM v2_app_retired_words WHERE word_id=?', [
      wordId,
    ]).isNotEmpty) {
      return installer.retained(bookId, packageId);
    }
    final active = installer.active(bookId);
    if (active == null || active.packageId != packageId) {
      throw StateError('Application/content projection version mismatch');
    }
    return active;
  }

  LexiconMediaResolverV2 _mediaResolver(
    LexiconContentWorkerV2 reader,
    String bookId,
    LexiconMediaResolverV2? fallback,
    LexiconMediaVerificationV2 checked,
  ) {
    final legacy = _frozenMedia.resolver(bookId, fallback);
    return (reference) {
      if (LexiconLocalMediaReferenceV2.matches(reference)) {
        final media = legacy(reference)!;
        return LexiconPackageMediaItemV2.verified(
          type: media.type,
          source: media.source,
          label: media.label,
          mimeType: media.mimeType,
        );
      }
      return reader.packageMedia.resolve(reference, legacy, checks: checked);
    };
  }

  Future<LexiconContentWorkerV2> _reader(
    LexiconContentSelectionV2 selected,
  ) async {
    final key = (selected.bookId, selected.packageId, selected.directory);
    // Reads are serialized by _enqueueRead. Refresh the usage order on reuse.
    final current = _readers.remove(key);
    if (current != null && current.isOpen) {
      _readers[key] = current;
      return current;
    }
    await current?.close();
    if (_readers.length == _openReaderLimit) {
      await _readers.remove(_readers.keys.first)!.close();
    }
    final reader = await LexiconContentWorkerV2.open(selected);
    _readers[key] = reader;
    return reader;
  }

  Future<void> close() {
    _closed = true;
    _practiceDetails = null;
    return _closeFuture ??= _close();
  }

  Future<void> _close() async {
    for (final pending in _writes.toList()) {
      try {
        await pending;
      } catch (_) {
        /* The write caller receives the failure. */
      }
    }
    await _tail;
    _practiceQuestions.close();
    await Future.wait(_readers.values.map((reader) => reader.close()));
    _readers.clear();
  }
}
