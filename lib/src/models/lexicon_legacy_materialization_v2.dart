import 'lexicon_entry_v2.dart';
import 'word_entry.dart';
import '../repositories/lexicon_user_store_v2.dart';

/// An explicit rollback representation, not the ordinary v2 display cache.
class LexiconLegacyMaterializationV2 {
  const LexiconLegacyMaterializationV2({
    required this.payload,
    required this.content,
    required this.binding,
    required this.contentSha256,
  });
  final WordEntryPayload payload;
  final LexiconEntryV2 content;
  final LexiconStudyBindingV2 binding;
  final String contentSha256;
}
