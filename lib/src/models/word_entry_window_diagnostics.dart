/// Immutable counters for one window instance, not a process-wide history.
/// Accesses count valid index reads; failed loads remain misses, not successes.
class WordEntryWindowDiagnostics {
  const WordEntryWindowDiagnostics({
    required this.hits,
    required this.misses,
    required this.loads,
    required this.failures,
    required this.evictions,
    required this.seededPages,
    required this.retainedPages,
    required this.retainedWords,
  });

  final int hits;
  final int misses;
  final int loads;
  final int failures;
  final int evictions;
  final int seededPages;
  final int retainedPages;
  final int retainedWords;

  int get accesses => hits + misses;

  Map<String, int> toJson() => {
    'accesses': accesses,
    'hits': hits,
    'misses': misses,
    'loads': loads,
    'failures': failures,
    'evictions': evictions,
    'seededPages': seededPages,
    'retainedPages': retainedPages,
    'retainedWords': retainedWords,
  };
}
