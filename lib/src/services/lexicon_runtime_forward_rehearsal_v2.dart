part of 'lexicon_runtime_selection_v2.dart';

const _forwardSelectionsTable = 'runtime_rehearsal_forwards';
const _legacySelectionsTable = 'runtime_rehearsal_legacy';

bool _legacyRehearsal(Database ledger, int generation) =>
    _hasRuntimeTable(ledger, _legacySelectionsTable) &&
    ledger.select('SELECT 1 FROM $_legacySelectionsTable WHERE generation=?', [
      generation,
    ]).isNotEmpty;

void _assertLegacyRehearsal(Database database) {
  const stagedTables = [
    'v2_content_meta',
    'v2_shadow_adoption_meta',
    'v2_shadow_content_meta',
    'v2_app_catalog_meta',
    'lexicon_rollback_meta',
  ];
  if (stagedTables.any((table) => _hasRuntimeTable(database, table))) {
    throw StateError('Forward rehearsal requires a legacy application DB');
  }
}

extension LexiconRuntimeForwardRehearsalV2 on LexiconRuntimeSelectionV2 {
  Future<LexiconForwardRehearsalPreviewV2> prepareForwardRehearsal(
    String candidateDirectory,
  ) async {
    final owner = await acquireRehearsalRuntime();
    try {
      final source = await openLocation();
      if (!source.isLegacyRehearsal) {
        throw StateError('Forward rehearsal requires the selected legacy DB');
      }
      final directory = await _insideDirectory(candidateDirectory);
      await _insideDirectory(p.join(directory, 'content'));
      final input = await LexiconApplicationCheckpointV2.open(
        source.databasePath,
      );
      try {
        final candidate = await LexiconApplicationCheckpointV2.open(
          p.join(directory, 'application.sqlite'),
        );
        try {
          return await _reviewForwardRehearsal(source, input, candidate);
        } finally {
          candidate.close();
        }
      } finally {
        input.close();
      }
    } finally {
      owner.close();
    }
  }

  Future<int> confirmForwardRehearsal(
    LexiconForwardRehearsalPreviewV2 preview,
    String requestId,
  ) => _confirmRehearsal(preview, requestId);

  Future<LexiconForwardRehearsalPreviewV2> _reviewForwardRehearsal(
    LexiconRuntimeLocationV2 source,
    LexiconApplicationCheckpointV2 input,
    LexiconApplicationCheckpointV2 candidate,
  ) async {
    final manifestSha256 = await verifyLexiconShadowAdoptionForSelectionV2(
      source: input,
      candidate: candidate,
      rehearsalRoot: root,
    );
    return LexiconForwardRehearsalPreviewV2(
      directory: p.dirname(candidate.path),
      expectedGeneration: source.generation,
      sourceSha256: input.evidence['sha256'] as String,
      databaseSha256: candidate.evidence['sha256'] as String,
      manifestSha256: manifestSha256,
    );
  }

  Future<String> _adoptionManifestSha(String directory) async {
    final path = await _insideFile(p.join(directory, 'adoption.json'));
    if (await File(path).length() > 8 * 1024 * 1024) {
      throw StateError('Adoption manifest limit');
    }
    return (await lexiconCheckpointEvidenceV2(path))['sha256'] as String;
  }
}
