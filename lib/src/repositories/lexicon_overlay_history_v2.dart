part of 'lexicon_user_store_v2.dart';

/// References the existing immutable edit event; never copies its base content.
class LexiconOverlayPinV2 {
  LexiconOverlayPinV2({required this.version, this.revision, this.eventId}) {
    if (version < 0 ||
        (version == 0 && (revision != null || eventId != null)) ||
        (version > 0 &&
            (eventId == null ||
                eventId!.trim().isEmpty ||
                revision == null ||
                !RegExp(r'^[a-f0-9]{64}$').hasMatch(revision!)))) {
      throw const FormatException('Invalid overlay pin');
    }
  }
  final int version;
  final String? revision;
  final String? eventId;
}

String lexiconOverlayRevisionV2(String baseRevision, String opsJson) => sha256
    .convert(
      utf8.encode(
        jsonEncode({'base_revision': baseRevision, 'ops': jsonDecode(opsJson)}),
      ),
    )
    .toString();

extension LexiconOverlayHistoryV2 on LexiconUserStoreV2 {
  LexiconOverlayPinV2 pinOverlay(String studyId) {
    // Use the bound study ID on both sides so SQLite can seek to the exact
    // overlay event using the expression index inside this single snapshot.
    final rows = _db.select(
      r'''SELECT o.version,o.revision,m.event_id FROM v2_overlays o
      LEFT JOIN v2_mutations m
        ON json_extract(m.payload,'$.type')='overlay.set'
        AND json_extract(m.payload,'$.study_id')=?1
        AND json_extract(m.payload,'$.expected_version')=o.version-1
      WHERE o.study_id=?1''',
      [studyId],
    );
    if (rows.isEmpty) {
      if (_db.select('SELECT 1 FROM v2_study_items WHERE study_id=?', [
        studyId,
      ]).isEmpty) {
        throw StateError('Unknown study item');
      }
      return LexiconOverlayPinV2(version: 0);
    }
    final row = rows.single;
    return LexiconOverlayPinV2(
      version: row['version'] as int,
      revision: row['revision'] as String,
      eventId: row['event_id'] as String?,
    );
  }

  LexiconUserViewV2 resolvePinned(
    String studyId,
    LexiconEntryV2 upstream,
    LexiconOverlayPinV2 pin,
  ) {
    _checkBinding(studyId, upstream.entryId);
    if (pin.version == 0) {
      return LexiconUserViewV2(LexiconOverlayResolution(upstream, []), 0, null);
    }
    // Check size before materializing a potentially corrupt historical payload.
    final sizes = _db.select(
      'SELECT length(CAST(payload AS BLOB)) AS bytes FROM v2_mutations WHERE event_id=?',
      [pin.eventId],
    );
    if (sizes.length != 1 || (sizes.single['bytes'] as int) > 4 * 1024 * 1024) {
      throw const FormatException('Missing or oversized pinned overlay event');
    }
    final data =
        jsonDecode(
              _db.select('SELECT payload FROM v2_mutations WHERE event_id=?', [
                    pin.eventId,
                  ]).single['payload']
                  as String,
            )
            as Map;
    if (data['type'] != 'overlay.set' ||
        data['study_id'] != studyId ||
        data['expected_version'] != pin.version - 1) {
      throw const FormatException('Pinned overlay event identity mismatch');
    }
    final base = LexiconEntryV2.fromJson(
      Map<String, Object?>.from(data['base'] as Map),
    );
    final ops = LexiconUserStoreV2._operations(data['ops']);
    final revision = lexiconOverlayRevisionV2(
      base.revision,
      jsonEncode(ops.map((op) => op.toJson()).toList()),
    );
    if (revision != pin.revision) {
      throw const FormatException('Pinned overlay revision mismatch');
    }
    return LexiconUserViewV2(
      LexiconOverlayV2.resolve(base: base, upstream: upstream, operations: ops),
      pin.version,
      revision,
    );
  }
}
