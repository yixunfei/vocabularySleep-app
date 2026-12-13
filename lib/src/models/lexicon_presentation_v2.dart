import '../services/lexicon_word_projection_v2.dart';

/// Capture labels and media policy for one presentation revision before awaits.
class LexiconPresentationV2 {
  const LexiconPresentationV2({
    required this.revision,
    required this.fieldLabel,
    this.resolveMedia,
  });
  final String revision;
  final LexiconFieldLabelV2 fieldLabel;
  final LexiconMediaResolverV2? resolveMedia;
}
