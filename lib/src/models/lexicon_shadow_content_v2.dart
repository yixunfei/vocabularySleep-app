/// Content staging only; no package activation or application switch implied.
class LexiconShadowContentV2 {
  const LexiconShadowContentV2({
    required this.directory,
    required this.phase,
    required this.total,
    required this.processed,
    required this.converted,
    required this.quarantined,
    required this.mediaReferences,
  });
  final String directory;
  final String phase;
  final int total;
  final int processed;
  final int converted;
  final int quarantined;
  final int mediaReferences;
}
