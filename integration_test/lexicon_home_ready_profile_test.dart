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
import 'package:vocabulary_sleep_app/src/services/lexicon_reference_layout_v2.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';

import 'support/home_ready_capture.dart';
import 'support/learning_frame_capture.dart';
import 'support/learning_page_profile_support.dart';
import 'support/lexicon_real50k_application.dart';
import 'support/lexicon_runtime_session.dart';
import 'support/practice_process_sandbox.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  testWidgets(
    'projected real50k loaded study and practice homes',
    _profileHomes,
    timeout: const Timeout(Duration(minutes: 10)),
  );
}

Future<void> _profileHomes(WidgetTester tester) async {
  if (!kProfileMode || !(Platform.isWindows || Platform.isAndroid)) {
    throw StateError('Use the native Windows or Android Profile target');
  }
  final scope = PracticeProcessSandbox.open();
  final package =
      Platform.environment['LEXICON_SCALE_SOURCE'] ??
      const String.fromEnvironment('LEXICON_SCALE_SOURCE');
  const dataset = LexiconScaleDataset.real50k;
  final output = File(p.join(scope.root.path, 'lexicon-home-ready.json'));
  expect(output.existsSync(), isFalse);
  expect(File(scope.databasePath).existsSync(), isFalse);
  await validateScaleSeed(package, true, dataset, dataset.packageSha256);

  final paths = PathProviderPlatform.instance;
  final secrets = FlutterSecureStoragePlatform.instance;
  final http = HttpOverrides.current;
  PathProviderPlatform.instance = scope;
  FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
  HttpOverrides.global = ProfileOfflineHttp();
  LexiconRuntimeSession? runtime;
  AppDependencies? app;
  final report = <String, Object?>{
    'format': 'wordbook.p6.native-home-ready.v1',
    'pid': pid,
    'platform': Platform.operatingSystem,
    'buildMode': 'profile',
    'sourceSha256': dataset.sourceSha256,
    'packageSha256': dataset.packageSha256,
    'projectedReferences': true,
    'wordCount': dataset.count,
  };
  try {
    final opened = runtime = await LexiconRuntimeSession.open(
      scope.root.path,
      compactReferences: true,
    );
    expect(
      usesLexiconProjectedReferences(opened.database.isolatedConnection),
      isTrue,
    );
    await opened.catalog.installNewBook(
      package,
      name: dataset.bookName,
      glossLanguage: 'zh',
      expectedPackageId: dataset.packageSha256,
    );
    configureLexiconProfile(opened.database);
    app = real50kDependencies(opened.database, opened);
    final state = await mountLexiconProfileApp(tester, app);
    final book = state.wordbooks.singleWhere((b) => b.name == dataset.bookName);
    if (state.selectedWordbook?.id != book.id) await state.selectWordbook(book);
    await state.loadSelectedWordbook();
    expect(state.supportsPinnedPracticeContent, isTrue);
    expect(
      state.words,
      isA<IndexedWordEntries>().having(
        (words) => words.length,
        'length',
        dataset.count,
      ),
    );
    report['bookId'] = book.id;
    report['viewport'] = {
      'width': tester.view.physicalSize.width,
      'height': tester.view.physicalSize.height,
      'pixelRatio': tester.view.devicePixelRatio,
    };
    await _captureTransitions(tester, state, report);
    expect(tester.takeException(), isNull);
  } catch (error) {
    report['failure'] = '$error';
    rethrow;
  } finally {
    try {
      await tester.pumpWidget(const SizedBox.shrink());
      await app?.appState.closePracticePersistence();
      if (app == null) {
        await runtime?.close();
      } else {
        await runtime?.catalog.close();
        if (!app.appState.isDisposed) app.appState.dispose();
      }
    } finally {
      PathProviderPlatform.instance = paths;
      FlutterSecureStoragePlatform.instance = secrets;
      HttpOverrides.global = http;
      await output.writeAsString(jsonEncode(report), flush: true);
    }
  }
}

Future<void> _captureTransitions(
  WidgetTester tester,
  AppState state,
  Map<String, Object?> report,
) async {
  await profileUntil(
    tester,
    () => homeButtonReady(tester, 'practice-today-start'),
  );
  final summary = tester
      .widget<Text>(homeControl('practice-today-summary'))
      .data!;
  expect(summary, isNotEmpty);
  final revision = state.practiceRevisionListenable.value;
  final version = state.wordsVersion;
  final capture = LearningFrameCapture()..start();
  final samples = <Map<String, Object?>>[];
  final warmup = <Map<String, Object?>>[];
  try {
    for (var i = -1; i < 25; i++) {
      await captureHomeRound(
        tester: tester,
        state: state,
        capture: capture,
        prefix: i == -1 ? 'warmup' : 'repeat-$i',
        summary: summary,
        samples: i == -1 ? warmup : samples,
      );
      expect(state.wordsVersion, version);
      expect(state.practiceRevisionListenable.value, revision);
    }
  } finally {
    await tester.pump(const Duration(milliseconds: 1200));
    capture.stop();
    report.addAll(capture.toJson());
    report.addAll({
      'wordsVersion': version,
      'practiceRevision': revision,
      'summaryText': summary,
      'warmup': warmup,
      'samples': samples,
    });
  }
}
