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
import 'package:vocabulary_sleep_app/src/models/practice_question_type.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_reference_layout_v2.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/app_shell.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_recovery_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_launch_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_support.dart';

import 'support/learning_page_profile_support.dart';
import 'support/lexicon_real50k_application.dart';
import 'support/lexicon_real50k_question_controls.dart';
import 'support/lexicon_runtime_session.dart';
import 'support/practice_process_sandbox.dart';

const _dataset = LexiconScaleDataset.real50k;
const _initialAnswers = 3;
const _totalAnswers = 33;
const _modes = [
  PracticeQuestionType.meaningChoice,
  PracticeQuestionType.spelling,
  PracticeQuestionType.mixed,
];

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  WidgetController.hitTestWarningShouldBeFatal = true;
  testWidgets(
    'real50k pinned meaning choice, spelling and mixed resume',
    _run,
    timeout: const Timeout(Duration(minutes: 14)),
  );
}

Future<void> _run(WidgetTester tester) async {
  expect(kProfileMode, isTrue);
  final sandbox = PracticeProcessSandbox.open();
  final root = sandbox.root.path;
  final phase = (await File(
    p.join(root, 'question-types-phase'),
  ).readAsString()).trim();
  expect(phase, isIn(['install', 'reopen']));
  final install = phase == 'install';
  expect(File(sandbox.databasePath).existsSync(), !install);
  final report = File(p.join(root, 'question-types-$phase.json'));
  expect(report.existsSync(), isFalse);
  final prior = install
      ? null
      : jsonDecode(
              await File(
                p.join(root, 'question-types-install.json'),
              ).readAsString(),
            )
            as Map<String, dynamic>;
  if (prior != null) {
    expect(prior['pid'], isNot(pid));
    expect(prior['phase'], 'install');
    expect(prior['packageSha256'], _dataset.packageSha256);
  }
  final paths = PathProviderPlatform.instance;
  final secrets = FlutterSecureStoragePlatform.instance;
  final network = HttpOverrides.current;
  PathProviderPlatform.instance = sandbox;
  FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
  HttpOverrides.global = ProfileOfflineHttp();
  tester.testTextInput.register();
  LexiconRuntimeSession? session;
  AppDependencies? app;
  late final Map<String, Object?> evidence;
  try {
    final runtime = session = await LexiconRuntimeSession.open(
      root,
      compactReferences: true,
    );
    final database = runtime.database;
    expect(usesLexiconProjectedReferences(database.isolatedConnection), isTrue);
    if (install) {
      final source =
          Platform.environment['LEXICON_SCALE_SOURCE'] ??
          p.join(root, 'package');
      await validateScaleSeed(source, true, _dataset, _dataset.packageSha256);
      await runtime.catalog.installNewBook(
        source,
        name: _dataset.bookName,
        glossLanguage: 'zh',
        expectedPackageId: _dataset.packageSha256,
      );
      configureLexiconProfile(database);
    }
    app = real50kDependencies(database, runtime);
    final state = await mountLexiconProfileApp(tester, app);
    expect(state.supportsPinnedPracticeContent, isTrue);
    final book = state.wordbooks.singleWhere(
      (b) => b.name == _dataset.bookName,
    );
    await state.selectWordbook(book);
    await state.loadSelectedWordbook();
    final words = state.words as IndexedWordEntries;
    expect(words.length, _dataset.count);
    expect(words.orderedIds.toSet(), hasLength(_dataset.count));
    final targets = [
      for (var index = 0; index <= _totalAnswers; index++)
        await state.wordDetailsForEntry(words[index]),
    ];
    for (final target in targets) {
      expect(practiceMeaningText(target), isNotEmpty);
    }
    final cases = <String, Object>{};
    for (final type in _modes) {
      final name = type.storageValue;
      cases[name] = await _case(
        tester,
        state,
        words,
        targets,
        type,
        prior == null ? null : prior['cases'][name] as Map<String, dynamic>,
      );
    }
    evidence = {
      'phase': phase,
      'pid': pid,
      'platform': Platform.operatingSystem,
      'buildMode': 'profile',
      'sourceSha256': _dataset.sourceSha256,
      'packageSha256': _dataset.packageSha256,
      'wordbookId': book.id,
      'words': words.length,
      'viewport': {
        'width': tester.view.physicalSize.width,
        'height': tester.view.physicalSize.height,
        'pixelRatio': tester.view.devicePixelRatio,
      },
      'cases': cases,
    };
  } finally {
    try {
      await tester.pumpWidget(const SizedBox.shrink());
      if (!(tester.binding.focusedEditable?.mounted ?? false)) {
        tester.binding.focusedEditable = null;
      }
      await app?.appState.closePracticePersistence();
      if (app == null) {
        await session?.close();
      } else {
        await session?.catalog.close();
        if (!app.appState.isDisposed) app.appState.dispose();
      }
    } finally {
      tester.testTextInput.unregister();
      PathProviderPlatform.instance = paths;
      FlutterSecureStoragePlatform.instance = secrets;
      HttpOverrides.global = network;
    }
  }
  expect(tester.takeException(), isNull);
  await report.writeAsString(jsonEncode(evidence), flush: true);
}

Future<Map<String, Object>> _case(
  WidgetTester tester,
  AppState state,
  IndexedWordEntries words,
  List<WordEntry> targets,
  PracticeQuestionType type,
  Map<String, dynamic>? prior,
) async {
  final start = prior == null ? 0 : _initialAnswers;
  final end = prior == null ? _initialAnswers : _totalAnswers;
  final page = find.byType(PracticeSessionPage);
  final history = find.byType(PracticeRecoveryPage);
  if (prior == null) {
    state.updatePracticeSessionPreferences(
      defaultQuestionType: type,
      autoAddWeakWordsToTask: false,
      autoPlayPronunciation: false,
      showAnswerFeedbackDialog: false,
    );
    Navigator.of(tester.element(find.byType(AppShell))).push(
      MaterialPageRoute<void>(
        builder: (_) => PracticeSessionLaunchPage(
          title: '50k ${type.storageValue}',
          words: words,
          wordbookId: state.selectedWordbook!.id,
        ),
      ),
    );
  } else {
    expect(prior['cursor'], start);
    final recoveries = find.byKey(const ValueKey('practice-recovery-entry'));
    await profileUntil(tester, () => recoveries.evaluate().isNotEmpty);
    await tapReal50kControl(tester, recoveries);
    final resume = find.byKey(
      ValueKey('practice-recovery-resume-${prior['sessionId']}'),
    );
    final available = find.descendant(
      of: history,
      matching: find.byWidgetPredicate(
        (widget) => widget is FilledButton && widget.onPressed != null,
      ),
    );
    await profileUntil(tester, () => available.evaluate().isNotEmpty);
    await tapReal50kControl(tester, resume, within: history);
  }
  await readyReal50kQuestion(tester, targets[start], type, start, words.length);
  final pinned = tester.widget<PracticeSessionPage>(page).pinnedSession!;
  expect(pinned.cursor, start);
  if (prior != null) expect(pinned.sessionId, prior['sessionId']);
  final samples = <Map<String, Object?>>[];
  for (var index = start; index < end; index++) {
    samples.add(
      await answerReal50kQuestion(
        tester,
        state,
        current: targets[index],
        next: targets[index + 1],
        requested: type,
        index: index,
        total: words.length,
        remembered: index % 4 != 2,
      ),
    );
  }
  Navigator.of(tester.element(page)).pop();
  await profileUntil(tester, () => page.evaluate().isEmpty);
  if (prior != null) {
    expect(history, findsOneWidget);
    Navigator.of(tester.element(history)).pop();
    await profileUntil(tester, () => history.evaluate().isEmpty);
  }
  await state.closePracticePersistence();
  return {'sessionId': pinned.sessionId, 'cursor': end, 'samples': samples};
}
