import '../models/lexicon_edit_draft_v2.dart';
import '../models/lexicon_overlay_v2.dart';
import '../models/word_entry.dart';
import '../services/lexicon_local_media_draft_v2.dart';

abstract interface class LexiconEditRepository {
  Future<LexiconEditDraftV2> loadEditDraft(WordEntry summary);
  Future<int> saveEditDraft(
    LexiconEditDraftV2 draft,
    List<LexiconOverlayOp> operations, {
    required String eventId,
  });
}

abstract interface class LexiconLocalMediaEditRepository
    implements LexiconEditRepository {
  Future<int> saveEditDraftWithMedia(
    LexiconEditDraftV2 draft,
    List<LexiconOverlayOp> operations, {
    required String eventId,
    required List<LexiconLocalMediaDraftV2> media,
  });
}
