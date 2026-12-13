import '../models/lexicon_application_backup_v2.dart';
import '../models/lexicon_restore_preview_v2.dart';

abstract interface class LexiconBackupRepository {
  bool get canRestoreOnRestart;
  bool get hasPendingRestart;
  Future<LexiconApplicationBackupV2> createPortableBackup(String outputRoot);
  Future<LexiconRestorePreviewV2> preparePortableRestore(
    String backupDirectory, {
    bool sessionBound = false,
  });
  Future<void> discardPortableRestore(LexiconRestorePreviewV2 preview);
  Future<void> confirmPortableRestore(
    LexiconRestorePreviewV2 preview,
    String requestId,
  );
}
