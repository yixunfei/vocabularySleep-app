part of 'practice_session_launch_page.dart';

class _PinnedLaunchRequest {
  _PinnedLaunchRequest({
    required this.book,
    required this.ids,
    required this.scope,
    required this.isCurrent,
    required this.view,
    required this.sourceCount,
    this.rotation,
  });
  final String id = const Uuid().v4();
  final int book, sourceCount;
  final List<int> ids;
  final PracticeContentScopeV2 scope;
  final bool Function() isCurrent;
  final Map<String, Object?> view;
  final PinnedPracticeLaunchCursor? rotation;
}

extension _LaunchRequestPreparation on _LaunchPageState {
  Future<(List<WordEntry>, bool Function()?)> _readSource() async {
    await Future<void>.delayed(Duration.zero);
    await _state.waitForPracticeSubmission();
    if (!_live) throw StateError('Practice launch closed');
    var words = widget.words;
    var valid = _next ? null : widget.sourceIsCurrent;
    final source = widget.rotationSource;
    if (_next) {
      if (_state.selectedWordbook?.id != _selectedBook) {
        throw StateError('Practice source wordbook changed');
      }
      if (source == PracticeRoundSource.currentScope &&
          (_state.searchMode.name, _state.searchQuery.trim().toLowerCase()) !=
              _scopeSearch) {
        throw StateError('Practice search scope changed');
      }
      if (source == PracticeRoundSource.taskWords ||
          source == PracticeRoundSource.favorites) {
        final collections = await _state.practiceCollectionsAsync();
        if (collections == null) {
          throw StateError('Practice collections unavailable');
        }
        words = source == PracticeRoundSource.taskWords
            ? collections.taskWords
            : collections.favoriteWords;
        valid = collections.isSourceCurrent;
      } else {
        words = _state.practiceBatchSourceWords(source!);
      }
    }
    return (words, valid);
  }

  bool Function() _sourceValidity(
    List<WordEntry> words,
    bool Function()? valid,
  ) {
    final baseWords = _state.words;
    final sourceValid = valid;
    final source = widget.rotationSource;
    final trackedIds =
        source == PracticeRoundSource.wrongNotebook ||
            source == PracticeRoundSource.recentWeak
        ? _launchSourceIds(words)
        : null;
    return () {
      if (_state.isDisposed || _state.busy || _state.wordbookImportActive) {
        return false;
      }
      if (sourceValid != null && !sourceValid()) return false;
      if (source == null) return true;
      if (_state.selectedWordbook?.id != _selectedBook ||
          !identical(_state.words, baseWords)) {
        return false;
      }
      if (source == PracticeRoundSource.currentScope &&
          !identical(_state.visibleWords, words)) {
        return false;
      }
      // Publishing a failed launch also bumps practiceRevision. Compare actual
      // membership/order so that our own publication cannot disable a retry.
      if (trackedIds != null &&
          !listEquals(
            trackedIds,
            _launchSourceIds(_state.practiceBatchSourceWords(source)),
          )) {
        return false;
      }
      return true;
    };
  }

  Future<_PinnedLaunchRequest> _buildRequest() async {
    final (words, valid) = await _readSource();
    final source = widget.rotationSource;
    if (words.isEmpty) throw StateError('Empty practice launch queue');
    final sourceCount = words.length;
    final book = widget.wordbookId ?? _selectedBook ?? words.first.wordbookId;
    PinnedPracticeLaunchCursor? rotation;
    var start = 0, length = sourceCount;
    if (source != null) {
      final key = widget.rotationKey;
      final size = widget.rotationBatchSize;
      if (key == null || size == null || size < 1) {
        throw StateError('Missing rotation scope');
      }
      rotation = _state.previewPinnedPracticeLaunchCursor(
        cursorKey: key,
        sourceWords: words,
        startMode: !_next && widget.rotationAnchorWord != null
            ? PracticeRoundStartMode.currentWord
            : PracticeRoundStartMode.resumeCursor,
        anchorWord: _next ? null : widget.rotationAnchorWord,
      );
      start = rotation.startIndex;
      length = size.clamp(1, sourceCount);
    }
    if (length > maxPracticeSessionWords) {
      throw StateError('Practice queue limit exceeded');
    }
    final ids = <int>[
      for (var i = 0; i < length; i++)
        if (words is IndexedWordEntries)
          words.orderedIds[(start + i) % sourceCount]
        else
          words[(start + i) % sourceCount].id ??
              (throw StateError('Missing canonical word ID')),
    ];
    if (widget.shuffle) ids.shuffle();
    final scoped =
        source == PracticeRoundSource.wholeWordbook ||
        source == PracticeRoundSource.currentScope ||
        source == PracticeRoundSource.taskWords ||
        source == PracticeRoundSource.favorites;
    return _PinnedLaunchRequest(
      book: book,
      ids: List.unmodifiable(ids),
      sourceCount: sourceCount,
      rotation: rotation,
      isCurrent: _sourceValidity(words, valid),
      scope: scoped
          ? PracticeContentScopeV2.wordbook
          : PracticeContentScopeV2.explicitQueue,
      view: PracticeSessionPreferences(
        autoAddWeakWordsToTask: _state.practiceAutoAddWeakWordsToTask,
        autoPlayPronunciation: _state.practiceAutoPlayPronunciation,
        showHintsByDefault: _state.practiceShowHintsByDefault,
        showAnswerFeedbackDialog: _state.practiceShowAnswerFeedbackDialog,
        defaultQuestionType:
            widget.questionType ?? _state.practiceDefaultQuestionType,
      ).toJsonMap(),
    );
  }
}

List<int?> _launchSourceIds(List<WordEntry> words) =>
    words is IndexedWordEntries
    ? words.orderedIds
    : words.map((word) => word.id).toList(growable: false);
