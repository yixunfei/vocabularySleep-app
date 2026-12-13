part of 'lexicon_application_catalog_v2.dart';

extension LexiconApplicationPracticeQuestionsV2 on LexiconApplicationCatalogV2 {
  Future<PinnedPracticeQuestion> preparePracticeQuestion(
    String snapshotId,
    int position,
    PracticeQuestionType requested, {
    required String presentationRevision,
    required LexiconFieldLabelV2 fieldLabel,
    LexiconMediaResolverV2? resolveMedia,
    Random? random,
  }) => _enqueueRead(() async {
    if (_closed) throw StateError('Catalog closed');
    final question = await _practiceQuestions.prepare(
      snapshot: _practiceContent.snapshot(snapshotId),
      position: position,
      requested: requested,
      presentationRevision: presentationRevision,
      random: random,
      readPage: (offset, limit) async => (await _readPracticeContent(
        snapshotId,
        offset,
        limit,
        fieldLabel,
        resolveMedia,
      )).map((projection) => projection.word).toList(),
    );
    if (_closed) throw StateError('Catalog closed');
    return question;
  });
}
