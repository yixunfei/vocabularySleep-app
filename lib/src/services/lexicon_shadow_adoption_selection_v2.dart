part of 'lexicon_shadow_preparation_v2.dart';

/// Verify a pristine adopted candidate against the held legacy endpoint.
/// Both checkpoints retain their OS locks and read transactions for the caller.
Future<String> verifyLexiconShadowAdoptionForSelectionV2({
  required LexiconApplicationCheckpointV2 source,
  required LexiconApplicationCheckpointV2 candidate,
  required String rehearsalRoot,
}) async {
  final root = p.dirname(candidate.path);
  if (!p.isWithin(rehearsalRoot, root) ||
      !p.isWithin(rehearsalRoot, source.path) ||
      p.basename(candidate.path) != 'application.sqlite') {
    throw StateError('Adoption selection requires owned checkpoints');
  }
  final path = await _regularShadowFile(p.join(root, 'adoption.json'));
  final evidence = await _shadowFileEvidence(path);
  final manifest = await _contentReadJson(path);
  final stage = await _contentReadJson(p.join(root, 'stage.json'));
  final preparation = stage['preparation_directory'] as String;
  if (!p.isWithin(rehearsalRoot, p.normalize(preparation))) {
    throw StateError('Adoption preparation escapes the rehearsal');
  }
  _validateAdoptionManifest(root, manifest);
  await _verifyAdoptionFiles(root, manifest, stage);
  final input = await LexiconApplicationCheckpointV2.open(
    p.join(root, 'input.sqlite'),
  );
  try {
    final identity = sqlite3.open(
      p.join(root, 'identity.sqlite'),
      mode: OpenMode.readOnly,
    )..execute('BEGIN');
    try {
      _validateContentDatabase(input.db, identity, stage);
      final practiceSessions = _adoptionPracticeGate(input.db);
      await _verifyContentDependencies(
        root,
        {...stage, 'directory': root},
        identity,
        heldSource: source,
      );
      await _verifyAdoptionMediaFiles(candidate.db, root, manifest);
      _validateAdoptionDatabase(
        candidate.db,
        input.db,
        identity,
        manifest,
        stage,
      );
      _verifyAdoptionPractice(candidate.db, manifest, practiceSessions);
      assertCompletedLexiconAdoption(candidate.db);
      await _verifyAdoptionFiles(root, manifest, stage);
      await _verifyShadowFileEvidence(path, evidence);
    } finally {
      identity.dispose();
    }
    await input.verify();
  } finally {
    input.close();
  }
  await source.verify();
  await candidate.verify();
  return evidence['sha256'] as String;
}
