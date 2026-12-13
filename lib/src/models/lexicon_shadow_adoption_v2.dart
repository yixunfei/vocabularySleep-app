/// Initial reference adoption only; no authorization to switch or publish.
class LexiconShadowAdoptionV2 {
  const LexiconShadowAdoptionV2(
    this.directory,
    this.phase,
    this.adoptedBooks,
    this.adoptedWords,
    this.retainedBooks,
    this.retainedWords,
  );
  final String directory, phase;
  final int adoptedBooks, adoptedWords, retainedBooks, retainedWords;
}
