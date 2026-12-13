class ModuleIds {
  ModuleIds._();

  // Top-level navigation modules.
  static const String study = 'study';
  static const String practice = 'practice';
  static const String focus = 'focus';
  static const String toolbox = 'toolbox';
  static const String more = 'more';
  static const String studyReading = 'study.reading';

  // Toolbox modules.
  static const String toolboxSleepAssistant = 'toolbox.sleep_assistant';
  static const String toolboxMiniGames = 'toolbox.mini_games';
  static const String toolboxHumanTests = 'toolbox.human_tests';
  static const String toolboxSoothingMusic = 'toolbox.soothing_music';
  static const String toolboxSoundDeck = 'toolbox.sound_deck';
  static const String toolboxFreeChimes = 'toolbox.free_chimes';
  static const String toolboxSingingBowls = 'toolbox.singing_bowls';
  static const String toolboxFocusBeats = 'toolbox.focus_beats';
  static const String toolboxWoodfish = 'toolbox.woodfish';
  static const String toolboxSchulteGrid = 'toolbox.schulte_grid';
  static const String toolboxBreathing = 'toolbox.breathing';
  static const String toolboxPrayerBeads = 'toolbox.prayer_beads';
  static const String toolboxZenSand = 'toolbox.zen_sand';
  static const String toolboxDailyDecision = 'toolbox.daily_decision';
  static const String toolboxLifeTools = 'toolbox.life_tools';
  static const String toolboxCryptoSecurity = 'toolbox.crypto_security';

  static const List<String> topLevelModules = <String>[
    study,
    practice,
    focus,
    toolbox,
    more,
  ];

  static const List<String> toolboxModules = <String>[
    toolboxHumanTests,
    toolboxLifeTools,
    toolboxCryptoSecurity,
    toolboxSoundDeck,
    toolboxFreeChimes,
    toolboxZenSand,
    toolboxDailyDecision,
    toolboxBreathing,
    toolboxSoothingMusic,
    toolboxSingingBowls,
    toolboxFocusBeats,
    toolboxSchulteGrid,
    toolboxPrayerBeads,
    toolboxWoodfish,
    toolboxSleepAssistant,
    toolboxMiniGames,
  ];

  static const List<String> allModules = <String>[
    ...topLevelModules,
    studyReading,
    ...toolboxModules,
  ];
}
