import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:vocabulary_sleep_app/src/models/practice_pinned_recovery_checkpoint.dart';
import 'package:vocabulary_sleep_app/src/models/reading_material.dart';
import 'package:vocabulary_sleep_app/src/models/reading_progress.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/study_sense_snapshot.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/app_shell.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';

import '../test/support/lexicon_package_fixture.dart';
import 'support/learning_page_profile_support.dart';
import 'support/lexicon_real50k_application.dart';
import 'support/lexicon_runtime_session.dart';
import 'support/practice_process_sandbox.dart';

const _materialId = '434506fc-dd47-4d12-886e-73f8fc53568d';
const _sessionId = 'b2b91ea6-3fbf-4678-927c-d53ea56e96e4';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'current reading replay survives termination before opening',
    (tester) async {
      if (!Platform.isAndroid || !kProfileMode) {
        throw StateError('Use an isolated Android Profile build');
      }
      final sandbox = PracticeProcessSandbox.open();
      final root = sandbox.root.path;
      final phase = File(
        p.join(root, 'reading-phase'),
      ).readAsStringSync().trim();
      expect(phase, isIn(['register', 'reopen']));
      final paths = PathProviderPlatform.instance;
      final storage = FlutterSecureStoragePlatform.instance;
      final network = HttpOverrides.current;
      PathProviderPlatform.instance = sandbox;
      FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
      HttpOverrides.global = OfflineProcessHttpOverrides();
      final runtime = await LexiconRuntimeSession.open(root);
      configureLexiconProfile(runtime.database);
      final app = real50kDependencies(runtime.database, runtime);
      try {
        final state = await mountLexiconProfileApp(tester, app);
        if (phase == 'register') {
          final targets = await _seed(root, runtime, state);
          await _register(root, state, runtime, targets);
        } else {
          await _reopen(tester, root, state, runtime);
        }
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await app.appState.closePracticePersistence();
        await runtime.catalog.close();
        if (!app.appState.isDisposed) app.appState.dispose();
        PathProviderPlatform.instance = paths;
        FlutterSecureStoragePlatform.instance = storage;
        HttpOverrides.global = network;
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

Future<List<StudySenseSnapshot>> _seed(
  String root,
  LexiconRuntimeSession runtime,
  AppState state,
) async {
  final results = <StudySenseSnapshot>[];
  for (final (index, meaning) in [
    'river edge',
    'financial institution',
  ].indexed) {
    final fixture = await LexiconPackageFixture.create(
      p.join(root, 'source-$index'),
      sourceBookId: '00211258-9fed-4e8c-a072-4206964e440$index',
      lemma: 'bank',
      gloss: meaning,
    );
    final book = await runtime.catalog.installNewBook(
      fixture.root.path,
      name: 'Source $index',
      glossLanguage: 'zh',
    );
    final word = runtime.database.getWordsLite(book).single;
    results.add(
      state.studySensesForEntry(await state.wordDetailsForEntry(word)).single,
    );
  }
  final store = runtime.database.readingLibrary;
  store.save(
    ReadingMaterial(
      id: _materialId,
      createdAt: DateTime.utc(2026),
      source: ReadingMaterialSource.template,
      title: 'Two kinds of bank',
      language: 'en',
      targets: results,
      paragraphs: [
        ReadingParagraph(const [
          ReadingSpan('Water rose past the river '),
          ReadingSpan('bank', target: 0),
          ReadingSpan('.'),
        ]),
        ReadingParagraph(const [
          ReadingSpan('A '),
          ReadingSpan('bank', target: 1),
          ReadingSpan(' funded the repairs.'),
        ]),
      ],
    ),
    progress: ReadingProgress(paragraph: 1, unfamiliar: {0, 1}),
  );
  return results;
}

Future<void> _register(
  String root,
  AppState state,
  LexiconRuntimeSession runtime,
  List<StudySenseSnapshot> targets,
) async {
  final checkpoint = await state.launchCurrentReadingPractice(
    targets: targets,
    wordbookId: targets.first.wordbookId,
    title: 'Reading replay',
    requestId: _sessionId,
    view: const PracticeSessionPreferences().toJsonMap(),
    isCurrent: () => true,
  );
  expect(checkpoint.status, 'paused');
  await _check(state, runtime, checkpoint);
  _report(root, 'register', {'status': checkpoint.status});
  await Completer<void>().future;
}

Future<void> _reopen(
  WidgetTester tester,
  String root,
  AppState state,
  LexiconRuntimeSession runtime,
) async {
  final previous =
      jsonDecode(File(p.join(root, 'register.json')).readAsStringSync()) as Map;
  expect(previous['pid'], isNot(pid));
  final checkpoint = await state.readPinnedPracticeRecovery(_sessionId);
  expect(checkpoint.status, 'paused');
  await _check(state, runtime, checkpoint);
  Navigator.of(tester.element(find.byType(AppShell))).push<void>(
    MaterialPageRoute(builder: (_) => PracticeSessionPage.pinned(checkpoint)),
  );
  await profileUntil(tester, () {
    final row = runtime.database.isolatedConnection.select(
      'SELECT status FROM practice_session_recovery WHERE session_id=?',
      [_sessionId],
    ).single;
    return row['status'] == 'active' &&
        find.byType(PracticeSessionPage).evaluate().isNotEmpty;
  });
  final opened = await state.readPinnedPracticeRecovery(_sessionId);
  expect(opened.status, 'active');
  await _check(state, runtime, opened);
  _report(root, 'reopen', {
    'beforeOpen': checkpoint.status,
    'status': opened.status,
  });
}

Future<void> _check(
  AppState state,
  LexiconRuntimeSession runtime,
  PracticePinnedRecoveryCheckpoint checkpoint,
) async {
  expect(checkpoint.sessionId, _sessionId);
  expect(checkpoint.cursor, 0);
  expect(checkpoint.contentSnapshot.length, 2);
  final reading = state.readingLibrary.load(_materialId)!;
  expect(reading.progress.paragraph, 1);
  expect(reading.progress.unfamiliar, {0, 1});
  final words = (await runtime.catalog.readPracticeContentPositions(
    checkpoint.contentSnapshot.id,
    [0, 1],
    fieldLabel: (key) => key,
  )).map((projection) => projection.word);
  expect(
    words.map((word) => word.id),
    reading.material.targets.map((sense) => sense.wordId),
  );
  expect(words.map((word) => word.wordbookId).toSet(), hasLength(2));
  final db = runtime.database.isolatedConnection;
  expect(db.select('SELECT * FROM practice_answer_receipts'), isEmpty);
  expect(db.select('SELECT * FROM word_memory_events'), isEmpty);
}

void _report(String root, String phase, Map<String, Object?> data) {
  final path = p.join(root, '$phase.json');
  final staged = File('$path.tmp');
  staged.writeAsStringSync(jsonEncode({'pid': pid, ...data}), flush: true);
  staged.renameSync(path);
}
