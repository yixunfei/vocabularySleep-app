import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:vocabulary_sleep_app/src/app/app_dependencies.dart';
import 'package:vocabulary_sleep_app/src/models/indexed_word_entries.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';

import 'support/learning_page_profile_support.dart';
import 'support/learning_rss_sampler.dart';
import 'support/lexicon_local_capacity_fixture.dart';
import 'support/lexicon_real50k_application.dart';
import 'support/lexicon_real50k_metrics.dart';
import 'support/lexicon_real50k_practice.dart';
import 'support/lexicon_runtime_session.dart';
import 'support/practice_process_sandbox.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  testWidgets(
    'local 32-book scope installs eligible books and resumes in a fresh process',
    _profileLocalCapacity,
    timeout: const Timeout(Duration(minutes: 40)),
  );
}

Future<void> _profileLocalCapacity(WidgetTester tester) async {
  final sandbox = PracticeProcessSandbox.open();
  final mode =
      Platform.environment['LEXICON_CAPACITY_MODE'] ??
      const String.fromEnvironment('LEXICON_CAPACITY_MODE');
  final phase =
      Platform.environment['LEXICON_CAPACITY_PHASE'] ??
      const String.fromEnvironment('LEXICON_CAPACITY_PHASE');
  final path =
      Platform.environment['LEXICON_CAPACITY_FIXTURE'] ??
      const String.fromEnvironment('LEXICON_CAPACITY_FIXTURE');
  final expected =
      Platform.environment['LEXICON_CAPACITY_FIXTURE_SHA256'] ??
      const String.fromEnvironment('LEXICON_CAPACITY_FIXTURE_SHA256');
  expect(mode, isIn(['legacy', 'canonical']));
  expect(phase, isIn(['install', 'reopen']));
  final install = phase == 'install';
  final canonical = mode == 'canonical';
  final projected =
      (Platform.environment['LEXICON_SCALE_PROJECTED_REFERENCES'] ??
          const String.fromEnvironment('LEXICON_SCALE_PROJECTED_REFERENCES')) ==
      '1';
  expect(!projected || canonical, isTrue);
  final fixture = await LocalCapacityFixture.open(path, expected);
  final prior = await _readPriorPhase(sandbox, fixture, mode, install);
  if (prior != null) {
    expect(prior['projectedReferences'] ?? false, projected);
  }

  final previousPaths = PathProviderPlatform.instance;
  final previousSecrets = FlutterSecureStoragePlatform.instance;
  final previousHttp = HttpOverrides.current;
  PathProviderPlatform.instance = sandbox;
  FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
  HttpOverrides.global = ProfileOfflineHttp();
  final metrics = LexiconReal50kMetrics(await LearningRssSampler.start());
  final report = <String, Object?>{
    'platform': Platform.operatingSystem,
    'pid': pid,
    'mode': mode,
    'phase': phase,
    'fixtureSha256': fixture.sha256,
    'heldBooks': fixture.held.toList(),
    'projectedReferences': projected,
  };
  LexiconRuntimeSession? runtime;
  AppDatabaseService? database;
  AppDependencies? app;
  try {
    runtime = await openReal50kCatalog(
      sandbox,
      canonical,
      metrics,
      compactReferences: projected,
    );
    final AppDatabaseService opened =
        runtime?.database ??
        await metrics.measure(
          'openDatabase',
          () => openReal50kLegacy(sandbox, install),
        );
    database = opened;
    if (install) {
      final progress = File(
        p.join(sandbox.root.path, 'local-capacity-import.jsonl'),
      );
      await progress.create(exclusive: true);
      await fixture.install(opened, runtime, metrics, progress);
      configureLexiconProfile(opened);
    }
    app = real50kDependencies(opened, runtime);
    final state = await metrics.measure(
      'mountAndInitialize',
      () => mountLexiconProfileApp(tester, app!),
    );
    expect(state.supportsPinnedPracticeContent, canonical);
    await _exerciseLocalLibrary(
      tester,
      state,
      fixture,
      metrics,
      opened,
      prior,
      report,
    );
    if (!install) {
      report['backup'] = await metrics.measure(
        'backupAfterSecondAnswer',
        () => captureScaleBackup(
          sandbox,
          state,
          opened,
          canonical,
          expectedPackages: fixture.supported.length,
        ),
      );
    }
    expect(tester.takeException(), isNull);
  } catch (error) {
    report['failure'] = error.toString();
    rethrow;
  } finally {
    report['measurements'] = await metrics.finish();
    await app?.appState.closePracticePersistence();
    await runtime?.catalog.close();
    await tester.pumpWidget(const SizedBox.shrink());
    if (app == null) {
      database?.dispose();
    } else if (!app.appState.isDisposed) {
      app.appState.dispose();
    }
    PathProviderPlatform.instance = previousPaths;
    FlutterSecureStoragePlatform.instance = previousSecrets;
    HttpOverrides.global = previousHttp;
    await File(
      p.join(sandbox.root.path, 'local-capacity-$phase.json'),
    ).writeAsString(jsonEncode(report), flush: true);
  }
}

Future<Map<String, dynamic>?> _readPriorPhase(
  PracticeProcessSandbox sandbox,
  LocalCapacityFixture fixture,
  String mode,
  bool install,
) async {
  final file = File(p.join(sandbox.root.path, 'local-capacity-install.json'));
  expect(await File(sandbox.databasePath).exists(), !install);
  expect(await file.exists(), !install);
  if (install) return null;
  final prior = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
  expect(prior['mode'], mode);
  expect(prior['fixtureSha256'], fixture.sha256);
  expect(prior['pid'], isNot(pid));
  expect(prior['failure'], isNull);
  expect(prior['practice']['cursor'], 1);
  return prior;
}

Future<void> _exerciseLocalLibrary(
  WidgetTester tester,
  AppState state,
  LocalCapacityFixture fixture,
  LexiconReal50kMetrics metrics,
  AppDatabaseService database,
  Map<String, dynamic>? prior,
  Map<String, Object?> report,
) async {
  const practiceName = '中日_12000';
  final imported = state.wordbooks.where((book) => !book.isSystem).toList();
  final byName = {for (final book in imported) book.name: book};
  expect(imported, hasLength(fixture.supported.length));
  expect(byName.keys.toSet().intersection(fixture.held.toSet()), isEmpty);
  final localBooks = <Map<String, Object?>>[];
  final reviewedDetails = <String, Object?>{};
  for (final row in fixture.supported) {
    final name = row['name'] as String;
    final bookId = row['bookId'] as String;
    expect(byName[name], isNotNull, reason: name);
    final book = byName[name]!;
    expect(book.wordCount, row['items'], reason: name);
    await metrics.measure('openBook:$bookId', () async {
      await state.selectWordbook(book);
      await state.loadSelectedWordbook();
      await tester.pump();
    });
    final words = state.words as IndexedWordEntries;
    expect(words.length, row['items'], reason: name);
    expect(words.orderedIds.toSet(), hasLength(words.length));
    await _checkBookPages(state, words, bookId, metrics);
    final detail = await metrics.measure(
      'detail:$bookId',
      () async => state.wordDetailsForEntry(words.last),
    );
    expect(detail.id, words.last.id, reason: name);
    expect(detail.displayMeaning, isNotEmpty, reason: name);
    if (name == LocalCapacityFixture.reviewedEnglish ||
        name == LocalCapacityFixture.reviewedGreek) {
      reviewedDetails[name] = await _checkReviewedDetail(state, words, name);
    }
    localBooks.add({
      'name': name,
      'bookId': bookId,
      'nativeWordbookId': book.id,
      'words': words.length,
    });
  }
  report['books'] = localBooks;
  report['reviewedDetails'] = reviewedDetails;
  expect(localBooks, hasLength(fixture.supported.length));
  expect(
    localBooks.fold<int>(0, (total, book) => total + (book['words'] as int)),
    fixture.wordCount,
  );
  if (prior != null) {
    expect(localBooks, prior['books']);
    expect(reviewedDetails, prior['reviewedDetails'] ?? <String, Object?>{});
  }
  await state.selectWordbook(byName[practiceName]!);
  await state.loadSelectedWordbook();
  final words = state.words as IndexedWordEntries;
  expect(words.length, 12000);
  report['practiceBookId'] = byName[practiceName]!.id;
  report['practice'] = await profileReal50kPractice(
    tester,
    state,
    database,
    words,
    metrics,
    prior?['practice'] as Map<String, dynamic>?,
    title: practiceName,
    preparationTimeout: Duration(minutes: Platform.isAndroid ? 20 : 4),
    checkFullDatabaseIntegrity: false,
  );
}

Future<Map<String, Object?>> _checkReviewedDetail(
  AppState state,
  IndexedWordEntries words,
  String name,
) async {
  final greek = name == LocalCapacityFixture.reviewedGreek;
  final index = greek ? 10530 : 0;
  final detail = await state.wordDetailsForEntry(words[index]);
  expect(detail.word, greek ? 'τοστ' : 'a');
  final meaning = detail.displayMeaning;
  expect(meaning, contains(greek ? '烤三明治（通常夹奶酪和火腿）' : '不定冠詞'));
  expect(detail.rawContent, isNot(contains('[object Object]')));
  return {'headword': detail.word, 'position': index, 'meaning': meaning};
}

Future<void> _checkBookPages(
  AppState state,
  IndexedWordEntries words,
  String bookId,
  LexiconReal50kMetrics metrics,
) async {
  await metrics.measure('pages:$bookId', () async {
    for (final start in [0, words.length - 60]) {
      final page = state.getVisibleWordsPage(offset: start, limit: 60);
      expect(
        page.map((word) => word.id),
        words.orderedIds.getRange(start, start + 60),
      );
    }
  });
  await state.setSearchMode(SearchMode.word);
  final center = words.length ~/ 2;
  final headword = words
      .headwordsAt([for (var i = center; i < center + 8; i++) i])
      .reduce((a, b) => a.length >= b.length ? a : b);
  await metrics.measure('search:$bookId', () async {
    await state.setSearchQuery(headword);
    expect(
      state.getVisibleWordsPage(limit: 60).any((word) => word.word == headword),
      isTrue,
    );
  });
  await state.setSearchQuery('');
}
