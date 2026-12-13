import 'dart:async';

import '../models/word_entry.dart';
import '../models/lexicon_presentation_v2.dart';
import '../models/practice_question_type.dart';
import '../services/learning/pinned_practice_question.dart';
import '../services/lexicon_application_catalog_v2.dart';
import '../services/lexicon_local_media_draft_v2.dart';
import '../services/lexicon_local_directory_v2.dart';
import 'wordbook_repository.dart';
import 'lexicon_directory_repository.dart';
import 'pinned_practice_content_repository.dart';
import 'lexicon_edit_repository.dart';
import 'lexicon_export_repository.dart';
import 'lexicon_collection_import_repository.dart';
import '../models/lexicon_collection_import_v2.dart';
import 'lexicon_update_repository.dart';
import 'lexicon_backup_repository.dart';
import '../models/lexicon_application_backup_v2.dart';
import '../models/lexicon_restore_preview_v2.dart';
import '../services/lexicon_runtime_selection_v2.dart';
import 'package:path/path.dart' as p;
import '../models/lexicon_book_update_v2.dart';
import '../models/lexicon_book_update_preview_v2.dart';
import '../models/lexicon_wordbook_export_v2.dart';
import '../models/lexicon_edit_draft_v2.dart';
import '../models/lexicon_overlay_v2.dart';
import '../models/lexicon_practice_content_snapshot_v2.dart';

export '../models/lexicon_presentation_v2.dart';

/// Opt-in adapter for the explicitly isolated complete application database.
class LexiconWordbookRepositoryV2 extends DatabaseWordbookRepository
    implements
        RevisionedWordDetails,
        PinnedPracticeContentRepository,
        LexiconLocalMediaEditRepository,
        LexiconExportRepository,
        LexiconCollectionImportRepository,
        LexiconUpdateRepository,
        LexiconDirectoryRepository,
        LexiconBackupRepository {
  LexiconWordbookRepositoryV2(
    this.catalog, {
    required this.presentation,
    this.runtimeSelection,
    this.offlineDirectory,
  }) : super(catalog.application);

  final LexiconApplicationCatalogV2 catalog;
  final LexiconRuntimeSelectionV2? runtimeSelection;
  @override
  final LexiconLocalDirectoryV2? offlineDirectory;

  @override
  Set<String> get installedDirectoryBookIds => catalog.installedBookIds();

  @override
  Map<String, LexiconDirectoryInstallationV2> get installedDirectoryBooks =>
      catalog.installedBookVersions();

  @override
  Future<void> installDirectoryBook(String bookId) async {
    final directory = offlineDirectory;
    if (directory == null) throw StateError('Offline directory unavailable');
    if (installedDirectoryBookIds.contains(bookId)) return;
    final selected = await directory.resolvePackage(bookId);
    await catalog.installNewBook(
      selected.path,
      name: selected.book.name,
      glossLanguage: selected.book.glossLanguage,
      expectedPackageId: selected.packageId,
    );
  }

  @override
  Future<LexiconBookUpdatePreviewV2> previewDirectoryBookUpdate(
    String bookId, {
    required int wordbookId,
  }) async {
    final directory = offlineDirectory;
    final installed = installedDirectoryBooks[bookId];
    if (directory == null ||
        installed == null ||
        installed.wordbookId != wordbookId) {
      throw StateError('Directory update requires matching installed book');
    }
    final selected = await directory.resolvePackage(bookId);
    if (selected.packageId == installed.packageId) {
      throw StateError('Directory package already installed');
    }
    return catalog.previewBookUpdate(
      selected.path,
      wordbookId: wordbookId,
      expectedPackageId: selected.packageId,
    );
  }

  @override
  bool get canRestoreOnRestart => runtimeSelection != null;
  @override
  bool get hasPendingRestart =>
      runtimeSelection != null &&
      !p.equals(
        runtimeSelection!.current.databasePath,
        catalog.application.dbPath,
      );
  @override
  Future<LexiconApplicationBackupV2> createPortableBackup(String outputRoot) =>
      catalog.backupApplication(outputRoot);
  @override
  Future<LexiconRestorePreviewV2> preparePortableRestore(
    String backupDirectory, {
    bool sessionBound = false,
  }) {
    final runtime = runtimeSelection;
    if (runtime == null) {
      throw StateError('Runtime restart selection unavailable');
    }
    return runtime.prepare(backupDirectory, sessionBound: sessionBound);
  }

  @override
  Future<void> discardPortableRestore(LexiconRestorePreviewV2 preview) {
    final runtime = runtimeSelection;
    if (runtime == null) {
      throw StateError('Runtime restart selection unavailable');
    }
    return runtime.discardPreview(preview);
  }

  @override
  Future<void> confirmPortableRestore(
    LexiconRestorePreviewV2 preview,
    String requestId,
  ) async {
    final runtime = runtimeSelection;
    if (runtime == null) {
      throw StateError('Runtime restart selection unavailable');
    }
    await runtime.ensureSafetyRoot();
    await runtime.confirm(
      preview,
      requestId,
      beforeCommit: () async {
        await catalog.backupApplication(runtime.safetyRoot);
      },
    );
  }

  final LexiconPresentationV2 Function() presentation;

  @override
  int? canonicalBookGeneration(int wordbookId) =>
      catalog.bookGeneration(wordbookId);

  @override
  Future<LexiconBookUpdatePreviewV2> previewCanonicalBookUpdate(
    String source, {
    required int wordbookId,
  }) => catalog.previewBookUpdate(source, wordbookId: wordbookId);

  @override
  Future<LexiconBookUpdateV2> updateCanonicalBook(
    String source, {
    required int wordbookId,
    required int expectedGeneration,
    required String requestId,
    String? expectedPackageId,
  }) => catalog.updateBook(
    source,
    wordbookId: wordbookId,
    expectedGeneration: expectedGeneration,
    requestId: requestId,
    expectedPackageId: expectedPackageId,
  );

  @override
  bool canExportCanonicalBook(int wordbookId) =>
      catalog.canExportWordbookContent(wordbookId);

  @override
  Future<LexiconWordbookExportV2> exportCanonicalBook(
    int wordbookId,
    String outputRoot,
  ) => catalog.exportWordbookContent(wordbookId, outputRoot);

  @override
  bool canImportCollection(int wordbookId) =>
      catalog.canImportCollection(wordbookId);

  @override
  Future<LexiconCollectionImportV2> importCollection(
    int wordbookId,
    String directory, {
    LexiconCollectionImportV2? confirmedPreview,
  }) => catalog.importCollection(
    wordbookId,
    directory,
    confirmedPreview: confirmedPreview,
  );

  @override
  Future<LexiconEditDraftV2> loadEditDraft(WordEntry summary) =>
      catalog.loadEditDraft(summary);

  @override
  Future<int> saveEditDraft(
    LexiconEditDraftV2 draft,
    List<LexiconOverlayOp> operations, {
    required String eventId,
  }) => saveEditDraftWithMedia(
    draft,
    operations,
    eventId: eventId,
    media: const [],
  );

  @override
  Future<int> saveEditDraftWithMedia(
    LexiconEditDraftV2 draft,
    List<LexiconOverlayOp> operations, {
    required String eventId,
    required List<LexiconLocalMediaDraftV2> media,
  }) => catalog.saveOverlay(
    summary: draft.summary,
    expectedContentRevision: draft.upstream.revision,
    expectedOverlayVersion: draft.overlayVersion,
    operations: operations,
    eventId: eventId,
    localMedia: media,
  );

  @override
  Future<PinnedPracticeQuestion> preparePracticeQuestion(
    String snapshotId,
    int position,
    PracticeQuestionType requested,
  ) {
    final context = presentation();
    return catalog.preparePracticeQuestion(
      snapshotId,
      position,
      requested,
      presentationRevision: context.revision,
      fieldLabel: context.fieldLabel,
      resolveMedia: context.resolveMedia,
    );
  }

  @override
  Future<LexiconPracticeContentSnapshotV2> capturePracticeContent({
    required int wordbookId,
    required List<int> orderedIds,
    String? requestId,
    PracticeContentScopeV2 scope = PracticeContentScopeV2.wordbook,
  }) => catalog.capturePracticeContent(
    wordbookId: wordbookId,
    orderedIds: orderedIds,
    requestId: requestId,
    scope: scope,
  );

  @override
  Future<List<WordEntry>> readPracticeContent(
    String snapshotId, {
    required int offset,
    required int limit,
  }) async {
    final context = presentation();
    final page = await catalog.readPracticeContent(
      snapshotId,
      offset: offset,
      limit: limit,
      fieldLabel: context.fieldLabel,
      resolveMedia: context.resolveMedia,
      rememberForQuestions: true,
    );
    return List.unmodifiable(page.map((projection) => projection.word));
  }

  @override
  String? wordDetailsRevision(WordEntry entry) {
    final revision = catalog.detailsRevision(entry);
    return revision == null ? null : '$revision|${presentation().revision}';
  }

  @override
  Future<List<WordEntry>> readPracticeContentPositions(
    String snapshotId,
    List<int> positions,
  ) async {
    final context = presentation();
    final page = await catalog.readPracticeContentPositions(
      snapshotId,
      positions,
      fieldLabel: context.fieldLabel,
      resolveMedia: context.resolveMedia,
    );
    return List.unmodifiable(page.map((projection) => projection.word));
  }

  @override
  FutureOr<WordEntry?> hydrateWordEntry(WordEntry entry) {
    if (catalog.detailsRevision(entry) == null) {
      return super.hydrateWordEntry(entry);
    }
    final context = presentation();
    return catalog.hydrate(
      entry,
      fieldLabel: context.fieldLabel,
      resolveMedia: context.resolveMedia,
    );
  }
}
