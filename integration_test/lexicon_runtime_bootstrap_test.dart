import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:vocabulary_sleep_app/src/app/app_bootstrap.dart';
import 'package:vocabulary_sleep_app/src/app/app_dependencies.dart';
import 'package:vocabulary_sleep_app/src/app/app_root.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_wordbook_repository_v2.dart';
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/app_shell.dart';
import 'package:vocabulary_sleep_app/src/ui/ui_copy.dart';
import 'support/lexicon_native_audio_probe.dart';
import 'support/lexicon_android_acceptance_control.dart';
import 'support/lexicon_native_ime_probe.dart';
import 'support/lexicon_package_fault_process_probe.dart';
import 'support/lexicon_runtime_session.dart';
import 'support/lexicon_restore_process_probe.dart';
import 'support/practice_process_sandbox.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('complete application boots with explicit canonical dependencies', (
    tester,
  ) async {
    final acceptance = await LexiconAndroidAcceptanceControl.read();
    final sandbox = acceptance?.sandbox ?? PracticeProcessSandbox.open();
    final package =
        acceptance?.package ??
        Platform.environment['LEXICON_RUNTIME_PACKAGE'] ??
        const String.fromEnvironment('LEXICON_RUNTIME_PACKAGE');
    final packageFaultPhase =
        Platform.environment['LEXICON_RUNTIME_PACKAGE_FAULT_PHASE'] ??
        const String.fromEnvironment('LEXICON_RUNTIME_PACKAGE_FAULT_PHASE');
    final restorePhase =
        acceptance?.phase ??
        Platform.environment['LEXICON_RUNTIME_RESTORE_PHASE'] ??
        const String.fromEnvironment('LEXICON_RUNTIME_RESTORE_PHASE');
    final audioMeter =
        Platform.environment['LEXICON_RUNTIME_AUDIO_METER'] ?? '';
    const androidAudio = String.fromEnvironment(
      'LEXICON_RUNTIME_ANDROID_AUDIO_PHASE',
    );
    const nativeIme = bool.fromEnvironment('LEXICON_RUNTIME_NATIVE_IME');
    if ([
          restorePhase,
          packageFaultPhase,
          audioMeter,
          androidAudio,
          if (nativeIme) 'native-ime',
        ].where((value) => value.isNotEmpty).length >
        1) {
      throw ArgumentError('Use a single isolated probe per process');
    }
    final priorIme = nativeIme ? readNativeImeInstall(sandbox.root.path) : null;
    // Open validates every platform directory before adapters start using them.
    final session = await LexiconRuntimeSession.open(
      sandbox.root.path,
      packagePath: package.isEmpty || priorIme != null ? null : package,
    );
    final oldPaths = PathProviderPlatform.instance;
    final oldSecrets = FlutterSecureStoragePlatform.instance;
    final oldHttp = HttpOverrides.current;
    final oldErrors = FlutterError.onError;
    if (nativeIme) {
      FlutterError.onError = (details) {
        FlutterError.dumpErrorToConsole(details, forceReport: true);
        oldErrors?.call(details);
      };
    }
    PathProviderPlatform.instance = sandbox;
    FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
    HttpOverrides.global = OfflineProcessHttpOverrides();
    AppDependencies? dependencies;
    try {
      dependencies = AppDependencies.create(
        database: session.database,
        wordbookRepositoryBuilder: (_) => LexiconWordbookRepositoryV2(
          runtimeSelection: session.runtimeSelection,
          session.catalog,
          presentation: () {
            final language = dependencies?.appState.uiLanguage ?? 'zh';
            return LexiconPresentationV2(
              revision: language,
              fieldLabel: (key) => localizedFieldLabel(
                AppI18n(language),
                WordFieldItem(key: key, label: key, value: ''),
              ),
            );
          },
        ),
      );
      final app = dependencies;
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
      while (!app.appState.initialized ||
          find.byType(AppShell).evaluate().isEmpty) {
        if (DateTime.now().isAfter(deadline)) {
          fail('Isolated app did not initialize');
        }
        await tester.pump(const Duration(milliseconds: 50));
      }
      final state = ProviderScope.containerOf(
        tester.element(find.byType(AppShell)),
      ).read(appStateProvider);
      expect(identical(state, app.appState), isTrue);
      expect(state.supportsPinnedPracticeContent, isTrue);
      final book = state.wordbooks.firstWhere((book) => !book.isSpecial);
      await state.selectWordbook(book);
      await state.loadSelectedWordbook();
      expect(state.words, isNotEmpty);
      final verifyReadVariants =
          Platform.environment['LEXICON_RUNTIME_VERIFY_READ_VARIANTS'] ??
          const String.fromEnvironment('LEXICON_RUNTIME_VERIFY_READ_VARIANTS');
      final readVariants = <Map<String, Object?>>[];
      if (verifyReadVariants == '1') {
        final matches = state.words.where((word) => word.word == 'read');
        expect(matches, hasLength(2));
        for (final word in matches) {
          final detail = await state.wordDetailsForEntry(word);
          final ipa = detail.fields
              .singleWhere((field) => field.key == 'pronunciations')
              .asList();
          expect(detail.entryUid, isNotNull);
          readVariants.add({'id': detail.entryUid, 'ipa': ipa});
        }
        expect(
          readVariants.map((variant) => variant['id']).toSet(),
          hasLength(2),
        );
        expect(readVariants.map((variant) => variant['ipa']), [
          ['[riːd]'],
          ['[red]'],
        ]);
      }
      if (restorePhase.isNotEmpty) {
        await runLexiconRestoreProcessProbe(
          restorePhase,
          sandbox.root.path,
          session,
          state,
        );
      }
      if (packageFaultPhase.isNotEmpty) {
        await runLexiconPackageFaultProbe(
          packageFaultPhase,
          sandbox.root.path,
          package,
          session,
          state,
        );
      }
      if (audioMeter.isNotEmpty) {
        await runLexiconNativeAudioProbe(
          tester,
          sandbox.root.path,
          audioMeter,
          state,
        );
      }
      if (androidAudio.isNotEmpty) {
        await runLexiconAndroidAudioProbe(
          tester,
          sandbox.root.path,
          androidAudio,
          state,
          selectVoice: const bool.fromEnvironment(
            'LEXICON_RUNTIME_ANDROID_SELECT_VOICE',
          ),
        );
      }
      if (nativeIme) {
        await runLexiconNativeImeProbe(
          tester,
          sandbox.root.path,
          state,
          priorIme,
        );
      }
      await File(
        p.join(sandbox.root.path, 'lexicon-runtime-ready.json'),
      ).writeAsString(
        jsonEncode({
          'pid': pid,
          'restorePhase': restorePhase,
          'databasePath': session.database.dbPath,
          'wordbookId': book.id,
          'words': state.words.length,
          'canonical': state.supportsPinnedPracticeContent,
          if (packageFaultPhase.isNotEmpty)
            'packageFaultPhase': packageFaultPhase,
          'platform': Platform.operatingSystem,
          if (acceptance != null) 'androidAcceptance': acceptance.receipt,
          if (readVariants.isNotEmpty) 'readVariants': readVariants,
        }),
      );
      expect(tester.takeException(), isNull);
    } finally {
      await dependencies?.appState.closePracticePersistence();
      await session.catalog.close();
      await tester.pumpWidget(const SizedBox.shrink());
      if (dependencies == null) {
        session.database.dispose();
      } else if (!dependencies.appState.isDisposed) {
        dependencies.appState.dispose();
      }
      PathProviderPlatform.instance = oldPaths;
      FlutterSecureStoragePlatform.instance = oldSecrets;
      HttpOverrides.global = oldHttp;
      FlutterError.onError = oldErrors;
    }
  });
}
