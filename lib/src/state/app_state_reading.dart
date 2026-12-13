part of 'app_state.dart';

class ReadingPracticeSourceUnavailable extends StateError {
  ReadingPracticeSourceUnavailable()
    : super('Reading practice source meaning unavailable');
}

typedef ReadingPracticeSource = ({
  WordEntry entry,
  String? originalSessionTitle,
});

extension ReadingPracticeDomain on AppState {
  Future<bool> speakReadingParagraph(
    String text,
    String language, {
    bool Function()? isCurrent,
  }) async {
    final session = _playbackStore.playSessionId;
    bool canStart() =>
        !_disposed &&
        !_busy &&
        !wordbookImportActive &&
        !lexiconMaintenanceActive &&
        !isPlaying &&
        session == _playbackStore.playSessionId &&
        isModuleEnabled(ModuleIds.studyReading) &&
        (isCurrent?.call() ?? true);
    if (!canStart()) return false;
    final config = _config;
    final hasReadingLanguage = language.toLowerCase() != 'und';
    try {
      await _playback.speakText(
        text,
        config.copyWith(
          tts: config.tts.copyWith(
            provider: TtsProviderType.local,
            language: hasReadingLanguage ? language : config.tts.language,
            // A named voice can override the requested language in the engine.
            localVoice: hasReadingLanguage ? '' : config.tts.localVoice,
          ),
        ),
        requireLocalLanguage: hasReadingLanguage,
        shouldStartLocal: canStart,
      );
      return canStart();
    } catch (_) {
      return false;
    }
  }

  ReadingLibraryStore get readingLibrary {
    if (_disposed ||
        _busy ||
        wordbookImportActive ||
        _lexiconBackupActive ||
        _lexiconRestartRequired ||
        _lexiconUpdateActive) {
      throw StateError('Reading library unavailable during maintenance');
    }
    return _database.readingLibrary;
  }

  String? readingSourceName(WordEntry entry) {
    final name = _resolveWordbookForEntry(entry)?.name.trim();
    return name == null || name.isEmpty ? null : clipStudyText(name, 120);
  }

  List<StudySenseSnapshot> studySensesForEntry(
    WordEntry entry, {
    String? fallbackMeaning,
  }) => StudySenseSnapshot.fromEntry(
    entry,
    language: _studyLanguageForEntry(entry),
    sourceName: readingSourceName(entry),
    fallbackMeaning: fallbackMeaning,
  );

  String _studyLanguageForEntry(WordEntry entry) {
    final declared = _knownStudyLanguage(entry.sourceLanguage);
    if (declared != null) return declared;
    final metadata = _resolveWordbookForEntry(entry)?.metadataJson;
    if (metadata != null && metadata.isNotEmpty) {
      try {
        if (jsonDecode(metadata) case {
          'source_language': final String source,
        }) {
          return _knownStudyLanguage(source) ?? 'und';
        }
      } on FormatException {
        // A legacy book can lack usable language metadata.
      }
    }
    return 'und';
  }

  /// An empty list means the source exists and can accept a passage meaning.
  /// A null result means the original source could not be resolved.
  Future<List<StudySenseSnapshot>?> readingSenseChoices(
    StudySenseSnapshot target,
  ) async {
    final entry = (await _readReadingSource(target))?.entry;
    if (entry == null) return null;
    final source = target.pinned;
    if (source == null) return studySensesForEntry(entry);
    return [
      for (final sense in StudySenseSnapshot.fromEntry(
        entry,
        language: _knownStudyLanguage(entry.sourceLanguage) ?? target.language,
        sourceName: target.sourceName,
      ))
        sense.withPinned(source.session, source.snapshot, source.position),
    ];
  }

  Future<ReadingPracticeSource?> _readReadingSource(
    StudySenseSnapshot target,
  ) async {
    if (_disposed ||
        _busy ||
        wordbookImportActive ||
        lexiconMaintenanceActive) {
      return null;
    }
    final source = target.pinned;
    if (source != null) {
      final checkpoint = await readPinnedPracticeRecovery(source.session);
      if (checkpoint.contentSnapshot.id != source.snapshot ||
          source.position >= checkpoint.cursor ||
          checkpoint.status == 'abandoned') {
        return null;
      }
      final entry = (await _pinnedContentReader().readPracticeContentPositions(
        source.snapshot,
        [source.position],
      )).singleOrNull;
      if (entry == null ||
          entry.wordbookId != target.wordbookId ||
          entry.stableIdentityKey != target.identity) {
        return null;
      }
      return (entry: entry, originalSessionTitle: checkpoint.context.title);
    }
    final entry = await _readCurrentReadingEntry(target, target.wordId);
    return entry == null ? null : (entry: entry, originalSessionTitle: null);
  }

  Future<WordEntry?> _readCurrentReadingEntry(
    StudySenseSnapshot target,
    int? id,
  ) async {
    if (id == null) return null;
    final lite = _wordbookRepository.getWordsLiteByIds(target.wordbookId, [
      id,
    ]).singleOrNull;
    if (lite == null || lite.stableIdentityKey != target.identity) return null;
    // Reading validates a selected sense even when the book's normal UI
    // already uses full entries and would skip hydrating this summary row.
    final full = await _wordbookRepository.hydrateWordEntry(lite);
    return full?.id == id && full?.stableIdentityKey == target.identity
        ? full
        : null;
  }

  Future<WordEntry?> resolveReadingPracticeWord(
    StudySenseSnapshot target,
  ) async => (await resolveReadingPracticeSource(target))?.entry;

  Future<ReadingPracticeSource?> resolveReadingPracticeSource(
    StudySenseSnapshot target,
  ) async {
    final source = await _readReadingSource(target);
    if (source == null || !_matchesReadingTarget(target, source.entry)) {
      return null;
    }
    if (target.pinned != null &&
        !await _matchesCurrentReadingTarget(target, source.entry)) {
      return null;
    }
    return source;
  }

  Future<bool> _matchesCurrentReadingTarget(
    StudySenseSnapshot target,
    WordEntry frozen,
  ) async {
    final current = await _readCurrentReadingEntry(target, frozen.id);
    return current != null && _matchesReadingTarget(target, current);
  }

  bool _matchesReadingTarget(StudySenseSnapshot target, WordEntry entry) =>
      target.wordbookId == entry.wordbookId &&
      target.identity == entry.stableIdentityKey &&
      StudySenseSnapshot.fromEntry(entry).any(
        (sense) =>
            sense.senseIndex == target.senseIndex &&
            sense.word == target.word &&
            sense.meaning == target.meaning,
      );

  bool _readingPracticeAllowed(bool Function() isCurrent) =>
      !_disposed &&
      !_busy &&
      !wordbookImportActive &&
      !lexiconMaintenanceActive &&
      isModuleEnabled(ModuleIds.studyReading) &&
      isModuleEnabled(ModuleIds.practice) &&
      isCurrent();

  Future<PracticePinnedRecoveryCheckpoint> launchCurrentReadingPractice({
    required List<StudySenseSnapshot> targets,
    required int wordbookId,
    required String title,
    required String requestId,
    required Map<String, Object?> view,
    required bool Function() isCurrent,
  }) {
    final confirmed = List<StudySenseSnapshot>.unmodifiable(targets);
    if (confirmed.isEmpty ||
        confirmed.any(
          (target) => target.pinned != null || target.wordId == null,
        )) {
      throw ReadingPracticeSourceUnavailable();
    }
    final byWord = <int, List<StudySenseSnapshot>>{};
    for (final target in confirmed) {
      (byWord[target.wordId!] ??= []).add(target);
    }
    return _withRecoveryWriter((writer) async {
      // Canonical edits and version updates acquire this same barrier.
      if (!_readingPracticeAllowed(isCurrent)) {
        throw StateError('Reading practice no longer available');
      }
      final orderedIds = byWord.keys.toList(growable: false);
      for (final MapEntry(key: id, value: senses) in byWord.entries) {
        final entry = await _readCurrentReadingEntry(senses.first, id);
        if (entry == null ||
            senses.any((target) => !_matchesReadingTarget(target, entry))) {
          throw ReadingPracticeSourceUnavailable();
        }
      }
      final snapshot = await AppStatePinnedPractice(this)._capturePinnedContent(
        wordbookId: wordbookId,
        orderedIds: orderedIds,
        requestId: requestId,
        scope: PracticeContentScopeV2.explicitQueue,
      );
      final captured = await AppStatePinnedPractice(this)
          ._readPinnedOutcomeWords(_pinnedContentReader(), snapshot.id, [
            for (final (index, _) in orderedIds.indexed) index,
          ]);
      for (final (index, senses) in byWord.values.indexed) {
        final entry = captured[index];
        if (entry.id != orderedIds[index] ||
            senses.any((target) => !_matchesReadingTarget(target, entry))) {
          throw ReadingPracticeSourceUnavailable();
        }
      }
      if (!_readingPracticeAllowed(isCurrent)) {
        throw StateError('Reading practice no longer available');
      }
      final context = PracticeRecoveryContext.pinned(
        sessionId: requestId,
        title: title,
        contentSnapshot: snapshot,
      );
      try {
        return await writer.launchPinnedPractice(
          context,
          view,
          startPaused: true,
        );
      } finally {
        AppStatePinnedPractice(this)._publishPinnedLaunch();
      }
    });
  }

  Future<PracticePinnedRecoveryCheckpoint> launchFrozenReadingPractice({
    required List<StudySenseSnapshot> targets,
    required String title,
    required String requestId,
    required bool Function() isCurrent,
  }) async {
    final source = targets.firstOrNull?.pinned;
    if (source == null ||
        targets.any(
          (target) =>
              target.pinned?.session != source.session ||
              target.pinned?.snapshot != source.snapshot,
        )) {
      throw StateError('Incompatible frozen reading sources');
    }
    if (!_readingPracticeAllowed(isCurrent)) {
      throw StateError('Reading practice no longer available');
    }
    final byPosition = <int, List<StudySenseSnapshot>>{};
    for (final target in targets) {
      (byPosition[target.pinned!.position] ??= []).add(target);
    }
    final positions = byPosition.keys.toList(growable: false);
    return _withRecoveryWriter((writer) async {
      final checkpoint = await writer.readPinnedRecovery(source.session);
      if (checkpoint.contentSnapshot.id != source.snapshot ||
          checkpoint.status == 'abandoned' ||
          positions.any((position) => position >= checkpoint.cursor)) {
        throw ReadingPracticeSourceUnavailable();
      }
      final entries = await AppStatePinnedPractice(this)
          ._readPinnedOutcomeWords(
            _pinnedContentReader(),
            source.snapshot,
            positions,
          );
      // Canonical edits and version updates use this same practice barrier.
      for (final (index, senses) in byPosition.values.indexed) {
        final frozen = entries[index];
        final current = await _readCurrentReadingEntry(senses.first, frozen.id);
        if (current == null ||
            senses.any(
              (target) =>
                  !_matchesReadingTarget(target, frozen) ||
                  !_matchesReadingTarget(target, current),
            )) {
          throw ReadingPracticeSourceUnavailable();
        }
      }
      if (!_readingPracticeAllowed(isCurrent)) {
        throw StateError('Reading practice no longer available');
      }
      try {
        return await writer.launchPinnedReading(
          checkpoint,
          positions,
          title,
          requestId,
        );
      } finally {
        AppStatePinnedPractice(this)._publishPinnedLaunch();
      }
    });
  }
}

String? _knownStudyLanguage(String? code) {
  final normalized = code?.toLowerCase();
  return normalized != null &&
          normalized != 'und' &&
          isStudyLanguageCode(normalized)
      ? normalized
      : null;
}
