import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:vocabulary_sleep_app/src/app/app_dependencies.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/models/reading_draft.dart';
import 'package:vocabulary_sleep_app/src/models/study_sense_snapshot.dart';
import 'package:vocabulary_sleep_app/src/repositories/reading_library_store.dart';
import 'package:vocabulary_sleep_app/src/services/ai/ai_study_controller.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/ai/ai_study_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_library_page.dart';

import '../test/test_support/ai_study_harness.dart';
import 'support/lexicon_real50k_application.dart';
import 'support/practice_process_sandbox.dart';

const _original = 'Original passage';
const _staged = 'Previously staged passage';
const _stale = 'Passage from the old connection';
const _newTitle = 'Passage from the new connection';
const _oldEndpoint = 'https://original.test/v1/chat/completions';
const _newEndpoint = 'https://replacement.test/v1/chat/completions';
const _oldModel = 'initial-model';
const _newModel = 'replacement-model';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Android reading preserves drafts across connection rotation', (
    tester,
  ) async {
    if (!Platform.isAndroid || !kProfileMode) {
      throw StateError('Use the isolated Android Profile build');
    }
    final sandbox = PracticeProcessSandbox.open();
    final root = sandbox.root.path;
    final phase = File(p.join(root, 'reading-phase')).readAsStringSync().trim();
    expect(phase, isIn(['reject', 'reopen']));
    PathProviderPlatform.instance = sandbox;
    FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
    HttpOverrides.global = OfflineProcessHttpOverrides();
    await AppI18nCatalog.loadFromAssets();
    await sandbox.getApplicationSupportPath();
    final database = phase == 'reject'
        ? await AppDatabaseService.createIsolated(sandbox.databasePath)
        : await AppDatabaseService.openIsolated(sandbox.databasePath);
    configureLexiconProfile(database);
    final app = AppDependencies.create(database: database);
    final requests = <String>[];
    Future<void>? rotated;
    late final AiStudyController ai;
    ai = AiStudyController(
      settings: app.settings,
      secureStore: AiMemorySecrets()..value = 'synthetic-test-key',
      clientFactory: () => ClosingAiTestClient(
        (request) async {
          requests.add(request.url.toString());
          return _reply(
            phase == 'reopen'
                ? _newTitle
                : [_original, _staged, _stale][requests.length - 1],
          );
        },
        () {
          if (phase == 'reject' && requests.length == 3) {
            rotated = ai.save(
              enabled: true,
              endpoint: _newEndpoint,
              model: _newModel,
              apiKey: 'replacement-test-key',
            );
          }
        },
      ),
    );
    try {
      final store = database.readingLibrary;
      if (phase == 'reject') {
        await ai.save(enabled: true, endpoint: _oldEndpoint, model: _oldModel);
        store.saveDraft(
          ReadingDraft(
            targets: const [
              StudySenseSnapshot(
                wordbookId: 1,
                identity: 'android-fixture:platform',
                senseIndex: 0,
                word: 'platform',
                meaning: 'where travelers board',
                language: 'en',
              ),
            ],
          ).encode(),
        );
      }
      await app.appState.init();
      expect(
        ai.onlineConnection?.model,
        phase == 'reject' ? _oldModel : _newModel,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appStateProvider.overrideWith((_) => app.appState),
            aiStudyProvider.overrideWithValue(ai),
          ],
          child: const MaterialApp(home: ReadingLibraryPage()),
        ),
      );
      await _tap(tester, find.text('Continue editing the draft'));
      final dialog = find.byType(AlertDialog);
      final confirm = find.descendant(
        of: dialog,
        matching: find.widgetWithText(FilledButton, 'Generate this passage'),
      );
      final again = find.descendant(
        of: find.byType(ListView).last,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is FilledButton &&
              widget.child is Text &&
              const {
                'Generate another passage',
                'Generate this passage',
              }.contains((widget.child as Text).data),
        ),
      );
      StoredReadingDraft draft() => store.loadDraft()!;
      final Map<String, Object?> details;
      if (phase == 'reject') {
        await _tap(
          tester,
          find.widgetWithText(FilledButton, 'Generate this passage'),
        );
        expect(
          find.descendant(of: dialog, matching: find.text(_oldModel)),
          findsOneWidget,
        );
        await _tap(tester, confirm);
        expect(requests, [_oldEndpoint]);
        expect(
          ReadingDraft.decode(draft().payload).preview?.title,
          _original,
          reason: tester
              .widgetList<Text>(find.byType(Text))
              .map((text) => text.data)
              .join('\n'),
        );
        await _tap(tester, again);
        await _tap(tester, confirm);
        final before = draft();
        expect(
          ReadingDraft.decode(before.payload).candidate?.material.title,
          _staged,
        );
        await _tap(tester, again);
        await _tap(tester, confirm);
        await rotated!;
        expect(draft(), before);
        expect(find.text(_stale), findsNothing);
        expect(
          find.text(
            'The AI connection changed. Review and confirm the request again.',
          ),
          findsOneWidget,
        );
        expect(requests, [_oldEndpoint, _oldEndpoint, _oldEndpoint]);
        details = {'before': _record(before), 'after': _record(draft())};
      } else {
        final previous =
            jsonDecode(File(p.join(root, 'reject.json')).readAsStringSync())
                as Map;
        expect(pid, isNot(previous['pid']));
        final before = draft();
        expect(_record(before), previous['after']);
        expect(requests, isEmpty);
        await _tap(tester, again);
        expect(
          find.descendant(of: dialog, matching: find.text(_newModel)),
          findsOneWidget,
        );
        expect(requests, isEmpty);
        await _tap(tester, confirm);
        expect(requests, [_newEndpoint]);
        final revised = ReadingDraft.decode(draft().payload);
        expect(revised.preview!.title, _original);
        expect(revised.candidate!.material.title, _newTitle);
        details = {'before': _record(before), 'after': _record(draft())};
      }
      expect(store.list(), isEmpty);
      File(p.join(root, '$phase.json')).writeAsStringSync(
        jsonEncode({'pid': pid, 'requests': requests, ...details}),
        flush: true,
      );
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      ai.dispose();
      if (!app.appState.isDisposed) app.appState.dispose();
    }
  });
}

Map<String, Object?> _record(StoredReadingDraft draft) => {
  'id': draft.version.id,
  'revision': draft.version.revision,
  'payload': draft.payload,
};

http.Response _reply(String title) => http.Response(
  jsonEncode({
    'choices': [
      {
        'message': {
          'content': jsonEncode({
            'version': 1,
            'title': title,
            'paragraphs': [
              {
                'spans': [
                  {'text': 'Wait at the '},
                  {'text': 'platform', 'target': 0},
                  {'text': '.'},
                ],
              },
            ],
            'questions': [],
          }),
        },
        'finish_reason': 'stop',
      },
    ],
  }),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.pumpAndSettle();
  if (target.evaluate().isEmpty) {
    final listScroll = find
        .descendant(
          of: find.byType(ListView).last,
          matching: find.byType(Scrollable),
        )
        .first;
    tester.state<ScrollableState>(listScroll).position.jumpTo(0);
    await tester.pump();
    await tester.scrollUntilVisible(target, 180, scrollable: listScroll);
  }
  await tester.ensureVisible(target);
  await tester.pump();
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target.hitTestable());
  await tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 15),
  );
}
