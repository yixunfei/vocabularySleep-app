import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vocabulary_sleep_app/src/app/app_bootstrap.dart';
import 'package:vocabulary_sleep_app/src/app/app_dependencies.dart';
import 'package:vocabulary_sleep_app/src/app/app_root.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_restore_preview_v2.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_rollback_wordbook_repository_v2.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_wordbook_repository_v2.dart';
import 'package:vocabulary_sleep_app/src/repositories/wordbook_repository.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/app_shell.dart';
import 'package:vocabulary_sleep_app/src/ui/ui_copy.dart';

Future<void> runLexiconRehearsalApplication(
  WidgetTester tester,
  LexiconRuntimeLocationV2 location,
  Future<void> Function(AppState, AppDatabaseService) drive,
) async {
  final database = await AppDatabaseService.openIsolated(location.databasePath);
  AppDependencies? dependencies;
  Future<void> Function()? closeRepository;

  LexiconPresentationV2 presentation() {
    final language = dependencies?.appState.uiLanguage ?? 'zh';
    return LexiconPresentationV2(
      revision: language,
      fieldLabel: (key) => localizedFieldLabel(
        AppI18n(language),
        WordFieldItem(key: key, label: key, value: ''),
      ),
    );
  }

  try {
    WordbookRepository? repository;
    if (location.isRollbackRehearsal) {
      final rollback = await LexiconRollbackWordbookRepositoryV2.open(
        database,
        p.dirname(location.databasePath),
        presentation: presentation,
      );
      closeRepository = rollback.close;
      repository = rollback;
    } else if (!location.isLegacyRehearsal) {
      final catalog = await LexiconApplicationCatalogV2.open(
        database,
        location.contentRoot,
      );
      closeRepository = catalog.close;
      repository = LexiconWordbookRepositoryV2(
        catalog,
        presentation: presentation,
      );
    }
    final app = dependencies = AppDependencies.create(
      database: database,
      wordbookRepositoryBuilder: repository == null ? null : (_) => repository!,
    );
    await tester.pumpWidget(
      VocabularySleepBootstrap(
        catalogLoader: () => AppI18nCatalog.loadFromAssets(),
        applicationBuilder: () => ProviderScope(
          overrides: app.riverpodOverrides,
          child: app.wrapWithProviders(const VocabularySleepApp()),
        ),
      ),
    );
    final deadline = DateTime.now().add(const Duration(seconds: 60));
    final shell = find.byType(AppShell);
    while (!app.appState.initialized || shell.evaluate().isEmpty) {
      if (DateTime.now().isAfter(deadline)) {
        fail('Rehearsal app did not initialize');
      }
      await tester.pump(const Duration(milliseconds: 50));
    }
    final state = ProviderScope.containerOf(
      tester.element(shell),
    ).read(appStateProvider);
    expect(identical(state, app.appState), isTrue);
    expect(state.supportsPinnedPracticeContent, !location.isLegacyRehearsal);
    await drive(state, database);
    expect(tester.takeException(), isNull);
  } finally {
    try {
      await dependencies?.appState.closePracticePersistence();
    } finally {
      try {
        await closeRepository?.call();
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        if (dependencies == null) {
          database.dispose();
        } else if (!dependencies.appState.isDisposed) {
          dependencies.appState.dispose();
        }
      }
    }
  }
}
