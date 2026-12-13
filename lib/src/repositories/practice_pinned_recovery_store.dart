part of 'native_practice_session_ledger.dart';

extension PracticePinnedRecoveryStore on NativePracticeSessionLedger {
  PracticePinnedReader get _pinnedReader => PracticePinnedReader(db);
  List<int> _pinnedRecoveryIds(Map data) => _pinnedReader.recoveryIds(data);
  PracticePinnedRecoveryCheckpoint readPinnedRecovery(String id) =>
      _owned(() => _readPinnedCheckpoint(id, validateQueue: true));
  PracticePinnedRecoveryCheckpoint _readPinnedCheckpoint(
    String id, {
    required bool validateQueue,
  }) => _pinnedReader.readCheckpoint(id, validateQueue: validateQueue);
  void _validatePinnedLedger(
    String id,
    LexiconPracticeContentSnapshotV2 pin,
    PracticePinnedRecoveryCheckpoint checkpoint,
  ) => _pinnedReader.validateLedger(id, pin, checkpoint);
  List<PracticeRecoveredAnswer> readPinnedRecoveryAnswers(
    String id,
    String snapshotId,
    int expectedCursor,
    int offset,
    int limit,
  ) => _owned(
    () => _pinnedReader.readPinnedRecoveryAnswers(
      id,
      snapshotId,
      expectedCursor,
      offset,
      limit,
    ),
  );
  PracticeRecoveredAnswer _readPinnedAnswer(String id, Map row) =>
      _pinnedReader.readAnswer(id, row);
  void _validatePinnedAnswer(
    String id,
    int index,
    WordEntry entry,
    Map input,
  ) => _pinnedReader.validateAnswer(
    id,
    index,
    entry,
    input,
    requireCurrent: true,
  );
}
