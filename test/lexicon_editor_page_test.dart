import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/lexicon_editor_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/word_editor_page.dart';
import 'test_support/pinned_practice_ui_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(AppI18nCatalog.loadFromAssets);
  tearDownAll(AppI18nCatalog.resetForTesting);
  late PinnedPracticeUiHarness h;
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    h = PinnedPracticeUiHarness();
    await h.setUp();
    await h.state.init();
    await h.state.selectWordbook(
      h.database.getWordbooks().firstWhere(
        (book) => book.id == h.words.first.wordbookId,
      ),
    );
  });
  tearDown(() => h.tearDown());
  Finder key(String value) => find.byKey(ValueKey(value));
  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() async {
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      do {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump(const Duration(milliseconds: 100));
        if (DateTime.now().isAfter(deadline)) fail('Editor did not settle');
      } while (find.byType(LinearProgressIndicator).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
    });
    expect(tester.takeException(), isNull);
  }

  Future<void> open(WidgetTester tester, {bool add = false}) async {
    await h.mount(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<bool>(
                builder: (_) =>
                    WordEditorPage(original: add ? null : h.words.first),
              ),
            ),
            child: const Text('Open editor'),
          ),
        ),
      ),
    );
    await h.tap(tester, find.text('Open editor'), settle: false);
    await settle(tester);
  }

  Future<void> save(WidgetTester tester) async {
    await tester.ensureVisible(key('lexicon-save'));
    await tester.pumpAndSettle();
    await h.tap(tester, key('lexicon-save'), settle: false);
    await settle(tester);
  }

  Future<void> reload(WidgetTester tester) async {
    await tester.ensureVisible(key('lexicon-reload'));
    await tester.pumpAndSettle();
    await h.tap(tester, key('lexicon-reload'));
    expect(find.byType(AlertDialog), findsOneWidget);
    await h.tap(tester, key('lexicon-discard-confirm'), settle: false);
    await settle(tester);
  }

  testWidgets(
    '375dp actual route saves meanings and preserves complete other content',
    (tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final before = (await tester.runAsync(() async {
        final draft = await h.state.loadLexiconEditDraft(h.words.first);
        await h.state.saveLexiconEditDraft(draft, [
          ...draft.operations,
          LexiconOverlayOp.set(
            ['senses'],
            [
              {
                'extensions': {
                  'custom': [null, false, 0],
                },
                'glosses': [
                  {
                    'language': 'zh',
                    'text': 'first',
                    'source': {'nested': 0},
                  },
                  {'language': 'en', 'text': '  untouched spacing  '},
                ],
              },
            ],
          ),
        ], eventId: 'rich-senses');
        return h.state.loadLexiconEditDraft(h.words.first);
      }))!;
      await open(tester);
      expect(find.byType(LexiconEditorPage), findsOneWidget);
      await tester.enterText(key('lexicon-lemma'), 'changed');
      await tester.ensureVisible(key('lexicon-gloss-0-0'));
      await tester.pumpAndSettle();
      await tester.enterText(key('lexicon-gloss-0-0'), 'changed meaning');
      await save(tester);
      expect(find.byType(LexiconEditorPage), findsNothing);
      final after = await tester.runAsync(
        () => h.state.loadLexiconEditDraft(h.words.first),
      );
      expect(after!.current.lemma, 'changed');
      expect(after.current.glossesFor('zh'), ['changed meaning']);
      expect(after.current.glossesFor('en'), ['  untouched spacing  ']);
      final sense = after.current.senses.single! as Map;
      expect(sense['extensions'], {
        'custom': [null, false, 0],
      });
      expect((sense['glosses'] as List).first['source'], {'nested': 0});
      for (final field in before.current.data.keys.where(
        (k) => !{'lemma', 'senses'}.contains(k),
      )) {
        expect(after.current.data[field], before.current.data[field]);
      }
      expect(h.state.words.first.word, 'changed');
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'lost confirmation freezes fields and retries exactly one mutation',
    (tester) async {
      await open(tester);
      await tester.enterText(key('lexicon-lemma'), 'once');
      h.repository.loseEditReply = true;
      await save(tester);
      expect(key('lexicon-edit-error'), findsOneWidget);
      expect(tester.widget<TextField>(key('lexicon-lemma')).enabled, isFalse);
      expect(h.state.words.first.word, 'once');
      final count = h.sql
          .select('SELECT count(*) AS n FROM v2_mutations')
          .single['n'];
      await save(tester);
      expect(find.byType(LexiconEditorPage), findsNothing);
      expect(
        h.sql.select('SELECT count(*) AS n FROM v2_mutations').single['n'],
        count,
      );
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'stale save cannot overwrite concurrent edits and explicit reload reads latest',
    (tester) async {
      await open(tester);
      await tester.enterText(key('lexicon-lemma'), 'stale');
      await tester.runAsync(() async {
        final draft = await h.state.loadLexiconEditDraft(h.words.first);
        await h.state.saveLexiconEditDraft(draft, [
          ...draft.operations,
          LexiconOverlayOp.set(['lemma'], 'concurrent'),
        ], eventId: 'other-editor');
      });
      await save(tester);
      expect(key('lexicon-edit-error'), findsOneWidget);
      expect(h.state.words.first.word, 'concurrent');
      await reload(tester);
      expect(
        tester.widget<TextField>(key('lexicon-lemma')).controller!.text,
        'concurrent',
      );
      expect(tester.widget<TextField>(key('lexicon-lemma')).enabled, isTrue);
      expect(key('lexicon-edit-error'), findsNothing);
      await h.disposeUi(tester);
    },
  );

  testWidgets('invalid fields remain editable and leaving requires discard', (
    tester,
  ) async {
    await open(tester);
    await tester.enterText(key('lexicon-language'), 'bad code');
    await save(tester);
    expect(key('lexicon-edit-error'), findsOneWidget);
    expect(tester.widget<TextField>(key('lexicon-language')).enabled, isTrue);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(key('lexicon-discard-confirm'));
    await tester.pumpAndSettle();
    expect(find.byType(LexiconEditorPage), findsNothing);
    await h.disposeUi(tester);
  });

  testWidgets('load failure retries without falling back to legacy editor', (
    tester,
  ) async {
    h.repository.failEditLoad = true;
    await open(tester);
    expect(find.byType(LexiconEditorPage), findsOneWidget);
    expect(key('lexicon-edit-error'), findsOneWidget);
    expect(key('lexicon-lemma'), findsNothing);
    h.repository.failEditLoad = false;
    await h.tap(tester, key('lexicon-reload'), settle: false);
    await settle(tester);
    expect(key('lexicon-lemma'), findsOneWidget);
    await h.disposeUi(tester);
  });

  testWidgets('upstream conflicts require explicit review acknowledgement', (
    tester,
  ) async {
    h.repository.editConflicts = [
      LexiconOverlayConflict(
        ['lemma'],
        LexiconValueSlot(true, 'old'),
        LexiconValueSlot(true, 'source-new'),
        LexiconValueSlot(true, 'alpha'),
      ),
    ];
    await open(tester);
    expect(tester.widget<FilledButton>(key('lexicon-save')).onPressed, isNull);
    await tester.tap(key('lexicon-conflict-panel-0'));
    await tester.pumpAndSettle();
    expect(find.text('source-new'), findsOneWidget);
    expect(find.text('alpha'), findsWidgets);
    await tester.ensureVisible(key('lexicon-accept-conflicts'));
    await tester.pumpAndSettle();
    await tester.tap(key('lexicon-accept-conflicts'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<FilledButton>(key('lexicon-save')).onPressed,
      isNotNull,
    );
    await save(tester);
    expect(find.byType(LexiconEditorPage), findsNothing);
    await h.disposeUi(tester);
  });

  testWidgets('new legacy entry retains original editor', (tester) async {
    await open(tester, add: true);
    expect(find.byType(WordEditorPage), findsOneWidget);
    expect(find.byType(LexiconEditorPage), findsNothing);
    expect(find.byType(TextField), findsWidgets);
    await h.disposeUi(tester);
  });

  testWidgets(
    'sense and definition insertion/removal retain surviving controller identities',
    (tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await open(tester);
      Future<void> tapKey(String id) async {
        await tester.ensureVisible(key(id));
        await tester.pumpAndSettle();
        await tester.tap(key(id));
        await tester.pumpAndSettle();
      }

      Future<void> enter(String id, String value) async {
        await tester.ensureVisible(key(id));
        await tester.pumpAndSettle();
        await tester.enterText(key(id), value);
        await tester.pumpAndSettle();
      }

      expect(
        tester.widget<IconButton>(key('lexicon-remove-sense-0')).onPressed,
        isNull,
      );
      expect(
        tester.widget<TextButton>(key('lexicon-remove-gloss-0-0')).onPressed,
        isNull,
      );
      await tapKey('lexicon-add-gloss-0');
      await enter('lexicon-gloss-language-0-1', 'en');
      await enter('lexicon-gloss-0-1', 'new translation');
      await tapKey('lexicon-remove-gloss-0-0');
      await tester.tap(find.text(AppI18n(h.state.uiLanguage).t('cancel')));
      await tester.pumpAndSettle();
      expect(key('lexicon-gloss-0-1'), findsOneWidget);
      await tapKey('lexicon-remove-gloss-0-0');
      await tapKey('lexicon-remove-confirm');
      expect(
        tester.widget<TextField>(key('lexicon-gloss-0-0')).controller!.text,
        'new translation',
      );
      await tapKey('lexicon-add-sense');
      await enter('lexicon-gloss-1-0', 'second');
      await tapKey('lexicon-add-sense');
      await enter('lexicon-gloss-2-0', 'third');
      await tapKey('lexicon-remove-sense-1');
      await tapKey('lexicon-remove-confirm');
      expect(
        tester.widget<TextField>(key('lexicon-gloss-1-0')).controller!.text,
        'third',
      );
      await save(tester);
      final draft = await tester.runAsync(
        () => h.state.loadLexiconEditDraft(h.words.first),
      );
      expect(draft!.current.senses, hasLength(2));
      expect(draft.current.glossesFor('en'), ['new translation', 'third']);
      expect(
        draft.current.data['extensions'],
        h.fixture.entries.single['extensions'],
      );
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'selecting source conflict updates the editable form and persists that choice',
    (tester) async {
      h.repository.editConflicts = [
        LexiconOverlayConflict(
          ['lemma'],
          LexiconValueSlot(true, 'old'),
          LexiconValueSlot(true, 'source-new'),
          LexiconValueSlot(true, 'alpha'),
        ),
      ];
      await open(tester);
      expect(tester.widget<TextField>(key('lexicon-lemma')).enabled, isFalse);
      await tester.tap(key('lexicon-conflict-panel-0'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(key('lexicon-conflict-choice-0'));
      await tester.pumpAndSettle();
      await tester.tap(key('lexicon-conflict-choice-0'));
      await tester.pumpAndSettle();
      await tester.tap(
        find
            .text(AppI18n(h.state.uiLanguage).t('lexicon.editor.use_source'))
            .last,
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(key('lexicon-accept-conflicts'));
      await tester.pumpAndSettle();
      await tester.tap(key('lexicon-accept-conflicts'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(key('lexicon-lemma')).controller!.text,
        'source-new',
      );
      expect(tester.widget<TextField>(key('lexicon-lemma')).enabled, isTrue);
      await save(tester);
      expect(h.state.words.first.word, 'source-new');
      await h.disposeUi(tester);
    },
  );
}
