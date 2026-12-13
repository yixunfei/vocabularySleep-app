import 'practice_session_limits.dart';

/// Only a page budget failure may be retried with a smaller page. Corruption
/// and missing packages must retain their original error.
class PracticeContentPageLimitException extends FormatException {
  const PracticeContentPageLimitException()
    : super('Practice content page byte limit');
}

enum PracticeContentScopeV2 { wordbook, explicitQueue }

/// Portable identity of a durable content queue, independent of native handles.
class LexiconPracticeContentSnapshotV2 {
  const LexiconPracticeContentSnapshotV2(
    this.id,
    this.wordbookId,
    this.length, {
    this.scope = PracticeContentScopeV2.wordbook,
  });
  final String id;

  /// Launch context in explicitQueue mode; individual items retain source books.
  final int wordbookId;
  final int length;
  final PracticeContentScopeV2 scope;

  Map<String, Object?> toJson() => {
    'id': id,
    'wordbookId': wordbookId,
    'length': length,
    if (scope != PracticeContentScopeV2.wordbook) 'scope': scope.name,
  };

  factory LexiconPracticeContentSnapshotV2.fromJson(Object? value) {
    if (value is! Map ||
        (value.length != 3 && value.length != 4) ||
        value.keys.any(
          (k) => !['id', 'wordbookId', 'length', 'scope'].contains(k),
        ) ||
        (value.containsKey('scope') &&
            value['scope'] != PracticeContentScopeV2.explicitQueue.name) ||
        value['id'] is! String ||
        !RegExp(
          r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
        ).hasMatch(value['id'] as String) ||
        value['wordbookId'] is! int ||
        (value['wordbookId'] as int) < 1 ||
        value['length'] is! int ||
        (value['length'] as int) < 1 ||
        (value['length'] as int) > maxPracticeSessionWords) {
      throw const FormatException('Invalid pinned content snapshot');
    }
    return LexiconPracticeContentSnapshotV2(
      value['id'] as String,
      value['wordbookId'] as int,
      value['length'] as int,
      scope: value.containsKey('scope')
          ? PracticeContentScopeV2.explicitQueue
          : PracticeContentScopeV2.wordbook,
    );
  }
}
