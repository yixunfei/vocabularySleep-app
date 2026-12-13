class LexiconApplicationDeltaV2 {
  const LexiconApplicationDeltaV2(
    this.directory,
    this.changedTables,
    this.before,
    this.after,
  );
  final String directory;
  final int changedTables;
  final String before, after;
}
