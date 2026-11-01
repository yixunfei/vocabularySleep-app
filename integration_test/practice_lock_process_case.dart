part of 'practice_process_recovery_test.dart';

Future<Map<String, Object?>> _confirmWithWriteLock(
  WidgetTester tester,
  PracticeProcessSandbox sandbox,
  AppState state,
) async {
  final before = _read(sandbox.databasePath);
  expect(before['cursor'], 0);
  final lock = sqlite3.open(sandbox.databasePath, mode: OpenMode.readWrite);
  var lockHeld = false;
  late Map<String, Object?> failed;
  late DateTime failedAt;
  try {
    lock.execute('BEGIN IMMEDIATE');
    lockHeld = true;
    await _tapVisible(tester, find.text('Next word'));
    await _until(tester, () => find.text('Retry save').evaluate().isNotEmpty);
    failedAt = DateTime.now();
    failed = _read(sandbox.databasePath);
    failed['reviewed'] = state.practiceTodayReviewed;
    for (final key in [
      'cursor',
      'receipts',
      'events',
      'tasks',
      'outbox',
      'reviewed',
    ]) {
      expect(failed[key], 0, reason: 'Failed save must not publish $key');
    }
    expect(find.text('alpha'), findsWidgets);
    _writeMarker(sandbox, 'lock-failed', failed);
    await _until(
      tester,
      () => File(p.join(sandbox.root.path, 'lock-release')).existsSync(),
    );
  } finally {
    try {
      if (lockHeld) lock.execute('ROLLBACK');
    } finally {
      lock.dispose();
    }
  }
  await _tapVisible(tester, find.text('Retry save'));
  await _until(tester, () => _cursor(sandbox.databasePath) == 1);
  final retried = _read(sandbox.databasePath);
  expect(retried['session_id'], before['session_id']);
  expect(retried['receipts'], 1);
  expect(retried['events'], 1);
  final db = sqlite3.open(sandbox.databasePath, mode: OpenMode.readOnly);
  try {
    final payload =
        jsonDecode(
              db
                      .select('SELECT payload FROM practice_answer_receipts')
                      .single['payload']
                  as String,
            )
            as Map;
    expect(payload['quality'], 1);
    expect(
      DateTime.parse(payload['createdAt'] as String).isAfter(failedAt),
      isFalse,
    );
    retried['quality'] = payload['quality'];
    retried['original_timestamp'] = true;
  } finally {
    db.dispose();
  }
  return {'failed': failed, 'retried': retried};
}
