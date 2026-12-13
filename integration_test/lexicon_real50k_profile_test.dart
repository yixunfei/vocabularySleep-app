import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:vocabulary_sleep_app/src/app/app_dependencies.dart';
import 'package:vocabulary_sleep_app/src/models/indexed_word_entries.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_reference_layout_v2.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';

import 'support/learning_page_profile_support.dart';
import 'support/learning_rss_sampler.dart';
import 'support/lexicon_real50k_application.dart';
import 'support/lexicon_real50k_metrics.dart';
import 'support/lexicon_real50k_practice.dart';
import 'support/lexicon_runtime_session.dart';
import 'support/practice_process_sandbox.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  final dataset = LexiconScaleDataset.values.byName(
    Platform.environment['LEXICON_SCALE_DATASET'] ??
        const String.fromEnvironment(
          'LEXICON_SCALE_DATASET',
          defaultValue: 'real50k',
        ),
  );
  testWidgets(
    'same-source native ${dataset.name} install and long-queue resume',
    (tester) => _runScale(tester, dataset),
    timeout: const Timeout(Duration(minutes: 12)),
  );
}

Future<void> _runScale(WidgetTester tester, LexiconScaleDataset dataset) async {
  final sandbox = PracticeProcessSandbox.open();
  final mode =
      Platform.environment['LEXICON_SCALE_MODE'] ??
      const String.fromEnvironment('LEXICON_SCALE_MODE');
  final phase =
      Platform.environment['LEXICON_SCALE_PHASE'] ??
      const String.fromEnvironment('LEXICON_SCALE_PHASE');
  final source =
      Platform.environment['LEXICON_SCALE_SOURCE'] ??
      const String.fromEnvironment('LEXICON_SCALE_SOURCE');
  if (!{'legacy', 'canonical'}.contains(mode) ||
      !{'install', 'reopen'}.contains(phase)) {
    throw ArgumentError('Choose an explicit scale mode and phase');
  }
  final canonical = mode == 'canonical';
  final install = phase == 'install';
  const profileFrames = bool.fromEnvironment('LEXICON_SCALE_PROFILE_FRAMES');
  if (profileFrames &&
      (!kProfileMode ||
          !Platform.isAndroid ||
          !canonical ||
          dataset != LexiconScaleDataset.real50k)) {
    throw ArgumentError(
      'Frame timings require the Android canonical Profile run',
    );
  }
  final overridePackage =
      Platform.environment['LEXICON_SCALE_PACKAGE_SHA256'] ??
      const String.fromEnvironment('LEXICON_SCALE_PACKAGE_SHA256');
  if (overridePackage.isNotEmpty &&
      (!canonical ||
          dataset != LexiconScaleDataset.bundled15k ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(overridePackage))) {
    throw ArgumentError('A pinned alternate package requires canonical 15k');
  }
  final packageSha = overridePackage.isEmpty
      ? dataset.packageSha256
      : overridePackage;
  final projected =
      Platform.environment['LEXICON_SCALE_PROJECTED_REFERENCES'] ??
      const String.fromEnvironment('LEXICON_SCALE_PROJECTED_REFERENCES');
  if (projected.isNotEmpty && (projected != '1' || !canonical)) {
    throw ArgumentError('Projected references require a canonical scale run');
  }
  final compactReferences = projected == '1';
  final answerCount = int.parse(
    Platform.environment['LEXICON_SCALE_RESUME_ANSWERS'] ??
        const String.fromEnvironment(
          'LEXICON_SCALE_RESUME_ANSWERS',
          defaultValue: '1',
        ),
  );
  if (answerCount < 1 ||
      answerCount > 32 ||
      (answerCount > 1 &&
          (install ||
              !compactReferences ||
              dataset != LexiconScaleDataset.real50k))) {
    throw ArgumentError('Repeated answers require a projected real50k reopen');
  }
  expect(File(sandbox.databasePath).existsSync(), !install);
  final priorFile = File(
    p.join(sandbox.root.path, '${dataset.name}-install.json'),
  );
  expect(priorFile.existsSync(), !install);
  final prior = install
      ? null
      : jsonDecode(await priorFile.readAsString()) as Map<String, dynamic>;
  if (prior != null) {
    expect(prior['mode'], mode);
    expect(prior['sourceSha256'], dataset.sourceSha256);
    if (canonical) expect(prior['packageSha256'], packageSha);
    expect(prior['projectedReferences'] ?? false, compactReferences);
    expect(prior['words'], dataset.count);
    expect(prior['pid'], isNot(pid));
    expect(prior['failure'], isNull);
    expect(source, isEmpty);
  } else {
    await validateScaleSeed(source, canonical, dataset, packageSha);
  }
  final oldPaths = PathProviderPlatform.instance;
  final oldSecrets = FlutterSecureStoragePlatform.instance;
  final oldHttp = HttpOverrides.current;
  PathProviderPlatform.instance = sandbox;
  FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
  HttpOverrides.global = ProfileOfflineHttp();
  final metrics = LexiconReal50kMetrics(await LearningRssSampler.start());
  final report = <String, Object?>{
    'mode': mode,
    'phase': phase,
    'platform': Platform.operatingSystem,
    'buildMode': kProfileMode ? 'profile' : (kDebugMode ? 'debug' : 'release'),
    'pid': pid,
    'sourceSha256': dataset.sourceSha256,
    if (canonical) 'packageSha256': packageSha,
    'projectedReferences': compactReferences,
  };
  LexiconRuntimeSession? runtime;
  AppDatabaseService? database;
  AppDependencies? app;
  try {
    runtime = await openReal50kCatalog(
      sandbox,
      canonical,
      metrics,
      compactReferences: compactReferences,
    );
    final AppDatabaseService opened =
        runtime?.database ??
        await metrics.measure(
          'openDatabase',
          () => openReal50kLegacy(sandbox, install),
        );
    database = opened;
    if (canonical) {
      expect(
        usesLexiconProjectedReferences(opened.isolatedConnection),
        compactReferences,
      );
    }
    if (install) {
      await installScaleBook(
        opened,
        runtime,
        source,
        metrics,
        dataset,
        packageSha,
      );
    }
    app = real50kDependencies(opened, runtime);
    final state = await metrics.measure(
      'mountAndInitialize',
      () => mountLexiconProfileApp(tester, app!),
    );
    expect(state.supportsPinnedPracticeContent, canonical);
    final book = state.wordbooks.singleWhere((b) => b.name == dataset.bookName);
    expect(book.wordCount, dataset.count);
    await metrics.measure('selectAndLoadBook', () async {
      await state.selectWordbook(book);
      await state.loadSelectedWordbook();
      await tester.pump();
    });
    final words = state.words as IndexedWordEntries;
    expect(words.length, dataset.count);
    expect(words.orderedIds.toSet(), hasLength(dataset.count));
    report['bookId'] = book.id;
    report['words'] = words.length;
    report['firstWords'] = words.take(3).map((w) => w.word).toList();
    report['warm'] = await _profileReal50kQueries(state, words);
    report['practice'] = await profileReal50kPractice(
      tester,
      state,
      opened,
      words,
      metrics,
      prior?['practice'] as Map<String, dynamic>?,
      answerCount: answerCount,
      captureEngineFrames: profileFrames && !install,
      answerTimelinePath:
          const bool.fromEnvironment('LEXICON_SCALE_TRACE_ANSWER')
          ? p.join(sandbox.root.path, '$phase-answer-timeline.json')
          : null,
    );
    if (!install && dataset == LexiconScaleDataset.bundled15k) {
      report['backup'] = await metrics.measure(
        'backupAfterSecondAnswer',
        () => captureScaleBackup(sandbox, state, opened, canonical),
      );
    }
  } catch (error) {
    report['failure'] = error.toString();
    rethrow;
  } finally {
    report['measurements'] = await metrics.finish();
    // Detach the application before closing repositories used by frame callbacks.
    await tester.pumpWidget(const SizedBox.shrink());
    await app?.appState.closePracticePersistence();
    await runtime?.catalog.close();
    if (app == null) {
      database?.dispose();
    } else if (!app.appState.isDisposed) {
      app.appState.dispose();
    }
    PathProviderPlatform.instance = oldPaths;
    FlutterSecureStoragePlatform.instance = oldSecrets;
    HttpOverrides.global = oldHttp;
    await File(
      p.join(sandbox.root.path, '${dataset.name}-$phase.json'),
    ).writeAsString(jsonEncode(report), flush: true);
  }
  expect(tester.takeException(), isNull);
}

Future<Map<String, Object>> _profileReal50kQueries(
  AppState state,
  IndexedWordEntries words,
) async {
  final stride = words.length == 50000 ? 1511 : 421;
  final offsets = [for (var i = 0; i < 30; i++) 2000 + i * stride];
  final tail = words.headwordsAt([
    for (var i = words.length - 100; i < words.length; i++) i,
  ]);
  final queries = tail.where((word) => word.length >= 5).take(30).toList();
  expect(queries, hasLength(30));
  final firstPage = await measureReal50kWarm((_) async {
    expect(
      state.getVisibleWordsPage(limit: 60).first.id,
      words.orderedIds.first,
    );
  });
  final randomPage = await measureReal50kWarm((i) async {
    final page = state.getVisibleWordsPage(limit: 60, offset: offsets[i]);
    expect(page.length, 60);
    expect(page.first.id, words.orderedIds[offsets[i]]);
  });
  final detail = await measureReal50kWarm((i) async {
    final entry = words[offsets[i]];
    final hydrated = await state.wordDetailsForEntry(entry);
    expect(hydrated.id, entry.id);
    expect(hydrated.meaning?.isNotEmpty, isTrue);
  });
  await state.setSearchMode(SearchMode.word);
  final search = await measureReal50kWarm((i) async {
    await state.setSearchQuery(queries[i]);
    final page = state.getVisibleWordsPage(limit: 60);
    expect(page.any((entry) => entry.word == queries[i]), isTrue);
  });
  await state.setSearchQuery('');
  return {
    'first60Cached': firstPage,
    'random60': randomPage,
    'distinctDetail': detail,
    'wordSearch': search,
  };
}
