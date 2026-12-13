import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vocabulary_sleep_app/src/core/module_system/module_id.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/models/reading_draft.dart';
import 'package:vocabulary_sleep_app/src/models/reading_progress.dart';
import 'package:vocabulary_sleep_app/src/models/study_sense_snapshot.dart';
import 'package:vocabulary_sleep_app/src/repositories/reading_library_store.dart';
import 'package:vocabulary_sleep_app/src/services/learning/reading_generation.dart';
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/ai/ai_study_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_library_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_reader_page.dart';

import 'test_support/ai_study_harness.dart';
import 'test_support/practice_recovery_harness.dart';

const _previewTitle = 'Delay at platform four';
const _revisedTitle = 'New train notice';
const _partial = 'Partial draft. Missing from the passage: delay.';
const _rateLimited =
    'Too many requests. Wait a moment or let the previous one finish.';
const _failed = 'Could not generate. Try again or return to studying.';
const _previewWords = [
  StudySenseSnapshot(
    wordbookId: 5,
    identity: 'fixture:platform',
    senseIndex: 0,
    word: 'platform',
    meaning: 'where people board a train',
    language: 'en',
  ),
  StudySenseSnapshot(
    wordbookId: 5,
    identity: 'fixture:delay',
    senseIndex: 0,
    word: 'delay',
    meaning: 'a late departure',
    language: 'en',
  ),
];

http.Response _response(
  String title, {
  bool partial = false,
  String reason = 'stop',
}) {
  final content = jsonEncode({
    'version': 1,
    'title': title,
    'paragraphs': [
      {
        'spans': [
          if (!partial) ...[
            {'text': 'A '},
            {'text': 'delay', 'target': 1},
            {'text': ' was reported. '},
          ],
          {'text': 'Wait on '},
          {'text': 'platform', 'target': 0},
          {'text': ' four.'},
        ],
      },
    ],
    'questions': [
      {
        'prompt': 'Where should you wait?',
        'answer': 'Platform four.',
        'evidence': 0,
      },
    ],
  });
  return http.Response(
    jsonEncode({
      'choices': [
        {
          'message': {'content': content},
          'finish_reason': reason,
        },
      ],
    }),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PracticeRecoveryHarness h;
  setUpAll(AppI18nCatalog.loadFromAssets);
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    h = PracticeRecoveryHarness();
    await h.setUp();
  });
  tearDown(() => h.tearDown());

  Future<void> tap(
    WidgetTester tester,
    Finder finder, {
    bool settle = true,
  }) async {
    if (finder.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        finder,
        200,
        scrollable: find.byType(Scrollable).first,
      );
    }
    await h.tap(tester, finder, settle: settle);
  }

  Future<void> mountLibraryWithAi(
    WidgetTester tester,
    AiStudyHarness ai,
  ) async {
    await tester.runAsync(ai.enable);
    await h.drive(
      tester,
      () => tester.pumpWidget(
        ProviderScope(
          overrides: [
            appStateProvider.overrideWith((_) => h.state),
            aiStudyProvider.overrideWithValue(ai.controller),
          ],
          child: MaterialApp(
            theme: h.previewTheme,
            home: const ReadingLibraryPage(),
          ),
        ),
      ),
    );
  }

  testWidgets(
    'a connection change at response delivery preserves both reading drafts',
    (tester) async {
      final requests = <Uri>[];
      late AiStudyHarness ai;
      Future<void>? changed;
      ai = AiStudyHarness(
        clientFactory: () => ClosingAiTestClient(
          (request) async {
            requests.add(request.url);
            return _response(switch (requests.length) {
              1 => _previewTitle,
              2 => _revisedTitle,
              3 => 'Response from the previous connection',
              _ => 'Response from the replacement connection',
            });
          },
          () {
            if (requests.length != 3) return;
            changed = ai.controller.save(
              enabled: true,
              endpoint: 'https://replacement.test/v1/chat/completions',
              model: 'replacement-model',
              apiKey: 'replacement-fixture-key',
            );
          },
        ),
      );
      addTearDown(ai.controller.dispose);
      final store = h.database.readingLibrary;
      store.saveDraft(ReadingDraft(targets: _previewWords).encode());
      await mountLibraryWithAi(tester, ai);
      await tap(tester, find.text('Continue editing the draft'));
      final confirm = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, 'Generate this passage'),
      );
      final generate = find.widgetWithText(
        FilledButton,
        'Generate this passage',
      );
      final again = find.widgetWithText(
        FilledButton,
        'Generate another passage',
      );
      await tap(tester, generate);
      await tap(tester, confirm);
      await tap(tester, again);
      await tap(tester, confirm);
      final before = store.loadDraft()!;
      final drafts = ReadingDraft.decode(before.payload);
      expect(drafts.preview!.title, _previewTitle);
      expect(drafts.candidate!.material.title, _revisedTitle);

      await tap(tester, again);
      await tap(tester, confirm);
      expect(changed, isNotNull);
      await h.drive(tester, () => changed!);
      expect(store.loadDraft(), before);
      expect(find.text('Response from the previous connection'), findsNothing);
      expect(
        find.text(
          'The AI connection changed. Review and confirm the request again.',
        ),
        findsOneWidget,
      );
      expect(requests, hasLength(3));

      await tap(tester, again);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('replacement-model'),
        ),
        findsOneWidget,
      );
      expect(requests, hasLength(3));
      await tap(tester, confirm);
      expect(requests.last.host, 'replacement.test');
      final applied = ReadingDraft.decode(store.loadDraft()!.payload);
      expect(applied.preview!.encode(), drafts.preview!.encode());
      expect(
        applied.candidate!.material.title,
        'Response from the replacement connection',
      );
      expect(store.list(), isEmpty);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'a pending form counts only after confirmation and preserves its saved sense',
    (tester) async {
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const sense = StudySenseSnapshot(
        wordbookId: 5,
        identity: 'fixture:stop',
        senseIndex: 2,
        word: 'stop',
        meaning: 'cease moving',
        language: 'en',
        sourceName: 'Road vocabulary',
      );
      const title = 'The road ahead';
      final task = ReadingGeneration(
        targets: const [sense],
        language: 'en',
        translationLanguage: 'zh',
        genre: ReadingGenre.story,
        level: ReadingLevel.basic,
        length: ReadingLength.brief,
        topic: '',
      );
      final material = task.decode(
        jsonEncode({
          'version': 1,
          'title': title,
          'paragraphs': [
            {
              'spans': [
                {'text': 'The driver '},
                {'text': 'stopped', 'target': 0},
                {'text': ' at the crossing.'},
              ],
            },
          ],
          'questions': [
            {
              'prompt': 'Where did the driver stop?',
              'answer': 'At the crossing.',
              'evidence': 9,
            },
          ],
        }),
      );
      final store = h.database.readingLibrary;
      store.saveDraft(
        ReadingDraft(targets: const [sense], preview: material).encode(),
      );
      await h.mount(tester, const ReadingLibraryPage(), textScale: 1.4);
      await tap(tester, find.text('Continue editing the draft'));
      final review = find.text('Review unverified word forms');
      await tap(tester, review);
      expect(
        find.text('No comprehension questions are available.'),
        findsOneWidget,
      );
      expect(find.text('Where did the driver stop?'), findsNothing);
      expect(find.text('Passage covers 0/1 targets'), findsOneWidget);
      expect(find.text('stopped'), findsOneWidget);
      expect(find.text('stop · cease moving'), findsOneWidget);
      expect(store.list(), isEmpty);
      await tap(
        tester,
        find.byTooltip('Confirm this form matches the meaning'),
      );
      final confirmed = ReadingDraft.decode(store.draft()!).preview!;
      expect(confirmed.paragraphs.single.text, material.paragraphs.single.text);
      expect(confirmed.coveredTargets, {0});
      expect(confirmed.targets.single.toJson(), sense.toJson());
      expect(find.text('Passage covers 1/1 targets'), findsOneWidget);
      await tap(
        tester,
        find.widgetWithText(FilledButton, 'Save to my library'),
      );
      expect(store.list().single.id, confirmed.id);
      await h.drive(tester, tester.binding.handlePopRoute);
      await tap(tester, find.text(title));
      final reader = tester.widget<ReadingReaderPage>(
        find.byType(ReadingReaderPage),
      );
      expect(reader.reading.material.encode(), confirmed.encode());
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'generation failures keep the readable draft and recovery waits for explicit retry',
    (tester) async {
      final requests = <Map>[];
      final authorization = <String?>[];
      final cancellationGate = Completer<http.Response>();
      var clock = DateTime.utc(2026, 12, 2);
      final ai = AiStudyHarness(
        now: () => clock,
        clientFactory: () => MockClient((request) async {
          final prompt =
              (jsonDecode(request.body)['messages'] as List).last['content']
                  as String;
          requests.add(jsonDecode(prompt.split('\n').last) as Map);
          authorization.add(request.headers['authorization']);
          return switch (requests.length) {
            1 => _response(_previewTitle, partial: true),
            2 => http.Response('x' * (50 * 1024), 429),
            3 => _response('Truncated preview', reason: 'length'),
            4 => throw TimeoutException('transport timeout'),
            5 => throw const SocketException('offline'),
            6 => http.Response(
              '${_response('Oversized preview').body}${' ' * (24 * 1024)}',
              200,
            ),
            7 => http.Response('', 303, headers: {'location': '/other'}),
            8 => await cancellationGate.future,
            _ => _response(_revisedTitle),
          };
        }),
      );
      addTearDown(ai.controller.dispose);
      final store = h.database.readingLibrary;
      store.saveDraft(
        ReadingDraft(
          targets: _previewWords,
          genre: ReadingGenre.practical,
          topic: 'Changes to departures',
        ).encode(),
      );
      await mountLibraryWithAi(tester, ai);
      final resume = find.text('Continue editing the draft');
      final confirm = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, 'Generate this passage'),
      );
      Future<void> generate({bool initial = false, bool settle = true}) async {
        final before = requests.length;
        await tap(
          tester,
          find.widgetWithText(
            FilledButton,
            initial ? 'Generate this passage' : 'Generate another passage',
          ),
        );
        expect(confirm, findsOneWidget);
        expect(requests, hasLength(before));
        await tap(tester, confirm, settle: settle);
        expect(requests, hasLength(before + 1));
      }

      await tap(tester, resume);
      expect(requests, isEmpty);
      await generate(initial: true);
      final original = store.draft()!;
      final oldMaterial = ReadingDraft.decode(original).preview!;
      expect(oldMaterial.coveredTargets, {0});
      expect(find.text(_partial), findsOneWidget);
      expect(find.text('Passage covers 1/2 targets'), findsOneWidget);
      expect(store.list(), isEmpty);

      await tap(
        tester,
        find.widgetWithText(FilledButton, 'Generate another passage'),
      );
      expect(confirm, findsOneWidget);
      await h.drive(
        tester,
        () => ai.controller.save(
          enabled: true,
          endpoint: ai.controller.endpoint,
          model: ai.controller.model,
          apiKey: 'rotated-reading-key',
        ),
      );
      await tap(tester, confirm);
      expect(requests, hasLength(1));
      expect(authorization, ['Bearer fake-key']);
      expect(store.draft(), original);
      expect(find.text(_previewTitle), findsOneWidget);
      expect(
        find.text(
          'The AI connection changed. Review and confirm the request again.',
        ),
        findsOneWidget,
      );

      await generate();
      expect(authorization.last, 'Bearer rotated-reading-key');
      expect(find.text(_rateLimited), findsOneWidget);
      expect(store.draft(), original);
      await tap(tester, find.text('Open the reader'));
      expect(find.byType(ReadingReaderPage), findsOneWidget);
      expect(find.text(_previewTitle), findsOneWidget);
      await tap(
        tester,
        find.widgetWithText(FilledButton, 'Save to my library'),
      );
      await h.drive(tester, tester.binding.handlePopRoute);
      final saved = find.widgetWithText(FilledButton, 'Saved to my library');
      expect(tester.widget<FilledButton>(saved).onPressed, isNull);
      expect(store.list().single.id, oldMaterial.id);

      await h.drive(tester, tester.binding.handlePopRoute);
      await tap(tester, resume);
      expect(requests, hasLength(2));
      expect(store.draft(), original);
      for (var index = 0; index < 4; index++) {
        await generate();
        expect(find.text(_failed), findsOneWidget);
        expect(find.text(_previewTitle), findsOneWidget);
        expect(store.draft(), original);
      }
      expect(store.list().single.id, oldMaterial.id);

      clock = clock.add(const Duration(minutes: 1));
      await generate();
      expect(find.text(_failed), findsOneWidget);
      expect(find.text(_previewTitle), findsOneWidget);
      expect(store.draft(), original);
      expect(requests, hasLength(7));
      try {
        await generate(settle: false);
        await tap(tester, find.text('Cancel'));
        expect(store.draft(), original);
      } finally {
        cancellationGate.complete(_response('Cancelled response'));
      }
      await h.drive(tester, () {});
      expect(find.text('Cancelled response'), findsNothing);
      expect(requests, hasLength(8));
      await generate();
      final staged = store.loadDraft()!;
      final recovered = ReadingDraft.decode(staged.payload);
      expect(recovered.preview!.encode(), oldMaterial.encode());
      final candidate = recovered.candidate!.material;
      expect(candidate.title, _revisedTitle);
      expect(candidate.coveredTargets, {0, 1});
      expect(store.list().single.id, oldMaterial.id);
      await tap(tester, find.text('Current passage'));
      expect(find.text(_previewTitle), findsOneWidget);
      expect(find.text(_revisedTitle), findsNothing);
      await h.drive(tester, tester.binding.handlePopRoute);
      await tap(tester, resume);
      expect(requests, hasLength(9));
      expect(store.loadDraft(), staged);
      final candidateChoice = find.widgetWithText(
        ChoiceChip,
        'New passage to save',
      );
      await tester.scrollUntilVisible(
        candidateChoice,
        160,
        scrollable: find.byType(Scrollable).first,
      );
      expect(tester.widget<ChoiceChip>(candidateChoice).selected, isTrue);
      await tap(tester, find.text('Open the reader'));
      expect(find.text(_revisedTitle), findsOneWidget);

      final save = find.widgetWithText(FilledButton, 'Save to my library');
      Future<void> checkFailedSave() async {
        await tap(tester, save);
        expect(find.text('Could not save. Tap to retry.'), findsWidgets);
        expect(store.list().single.id, oldMaterial.id);
        expect(store.loadDraft(), staged);
      }

      h.sql.execute('BEGIN IMMEDIATE');
      try {
        await checkFailedSave();
      } finally {
        h.sql.execute('ROLLBACK');
      }
      h.sql.execute(
        'CREATE TRIGGER fail_candidate_index BEFORE INSERT ON ${ReadingLibraryStore.indexTable} '
        "BEGIN SELECT RAISE(ABORT, 'injected candidate index failure'); END",
      );
      try {
        await checkFailedSave();
      } finally {
        h.sql.execute('DROP TRIGGER fail_candidate_index');
      }
      await tap(tester, save);
      final committed = store.loadDraft()!;
      final imported = ReadingDraft.decode(committed.payload);
      expect(committed.version.id, staged.version.id);
      expect(committed.version.revision, staged.version.revision + 1);
      expect(imported.candidate, isNull);
      expect(imported.preview!.encode(), candidate.encode());
      expect(store.load(candidate.id)!.progress.status, ReadingStatus.reading);
      expect(store.load(oldMaterial.id), isNotNull);
      await h.drive(tester, tester.binding.handlePopRoute);
      expect(find.text('Current passage'), findsNothing);
      expect(find.text(_revisedTitle), findsOneWidget);
      expect(requests, everyElement(requests.first));
      await h.disposeUi(tester);
    },
  );

  const interruptedRequests = [
    ('invalidates the open confirmation', false, false),
    ('invalidates the outgoing request', true, false),
    ('keeps a new request active when the old response arrives', true, true),
  ];
  for (final (importing, (name, afterSend, retryWhilePending)) in [
    for (final importing in [false, true])
      for (final request in interruptedRequests) (importing, request),
  ]) {
    final interruption = importing ? 'wordbook import' : 'module revocation';
    testWidgets('reading $interruption $name', (tester) async {
      final obsoleteResponse = Completer<http.Response>();
      final newResponse = Completer<http.Response>();
      var sends = 0;
      final ai = AiStudyHarness(
        clientFactory: () => MockClient((_) async {
          sends++;
          if (sends == 1) return _response(_previewTitle);
          if (afterSend && sends == 2) return obsoleteResponse.future;
          if (retryWhilePending && sends == 3) return newResponse.future;
          return _response(_revisedTitle);
        }),
      );
      addTearDown(ai.controller.dispose);
      final store = h.database.readingLibrary;
      store.saveDraft(ReadingDraft(targets: _previewWords).encode());
      await mountLibraryWithAi(tester, ai);
      final confirm = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, 'Generate this passage'),
      );
      final again = find.widgetWithText(
        FilledButton,
        'Generate another passage',
      );
      try {
        await tap(tester, find.text('Continue editing the draft'));
        await tap(tester, find.text('Generate this passage'));
        await tap(tester, confirm);
        expect(sends, 1);
        final original = store.loadDraft()!;
        expect(find.text(_previewTitle), findsOneWidget);

        await tap(tester, again);
        expect(confirm, findsOneWidget);
        if (afterSend) {
          await tap(tester, confirm, settle: false);
          expect(sends, 2);
        }
        await h.drive(tester, () async {
          if (importing) {
            final input = File('${h.temp.path}/reading-import.csv');
            await input.writeAsString('word,meaning\nconcourse,station hall\n');
            final job = h.state.importWordbookFile(
              input.path,
              'Station import',
            );
            expect(h.state.wordbookImportActive, isTrue);
            await job;
            expect(h.state.wordbookImportActive, isFalse);
            expect(
              h.state.wordbooks.map((book) => book.name),
              contains('Station import'),
            );
          } else {
            h.state.setModuleEnabled(ModuleIds.studyReading, false);
            expect(h.state.isModuleEnabled(ModuleIds.studyReading), isFalse);
            h.state.setModuleEnabled(ModuleIds.studyReading, true);
          }
        }, settle: !afterSend);
        if (afterSend) expect(again, findsOneWidget);

        if (afterSend && !retryWhilePending) {
          await h.drive(
            tester,
            () => obsoleteResponse.complete(_response('Obsolete passage')),
          );
        } else if (!afterSend) {
          await tap(tester, confirm);
        }
        final expectedSends = afterSend ? 2 : 1;
        expect(sends, expectedSends);
        expect(store.loadDraft(), original);
        expect(find.text(_previewTitle), findsOneWidget);
        expect(find.text('Obsolete passage'), findsNothing);
        expect(store.list(), isEmpty);

        await tap(tester, again);
        expect(sends, expectedSends);
        await tap(tester, confirm, settle: !retryWhilePending);
        expect(sends, expectedSends + 1);
        if (retryWhilePending) {
          await h.drive(
            tester,
            () => obsoleteResponse.complete(_response('Obsolete passage')),
            settle: false,
          );
          expect(store.loadDraft(), original);
          expect(find.text('Cancel'), findsOneWidget);
          await h.drive(
            tester,
            () => newResponse.complete(_response(_revisedTitle)),
          );
        }
        final staged = ReadingDraft.decode(store.draft()!);
        expect(staged.preview!.title, _previewTitle);
        expect(staged.candidate!.material.title, _revisedTitle);
      } finally {
        if (!obsoleteResponse.isCompleted) {
          obsoleteResponse.complete(_response('Obsolete passage'));
        }
        if (!newResponse.isCompleted) {
          newResponse.complete(_response(_revisedTitle));
        }
        await h.disposeUi(tester);
      }
    });
  }
}
