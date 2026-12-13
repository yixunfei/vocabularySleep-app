/// Origin evidence preserves both legacy identities; it does not merge them.
class LexiconShadowCollectionOriginsV2 {
  const LexiconShadowCollectionOriginsV2(
    this.directory,
    this.copies,
    this.claimed,
    this.unclaimed,
  );
  final String directory;
  final int copies, claimed, unclaimed;
}
