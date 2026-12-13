import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/app/app_dependencies.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/models/reading_draft.dart';
import 'package:vocabulary_sleep_app/src/models/reading_material.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart'
    show ReadingPracticeDomain;
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/word_detail_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_library_page.dart';
import 'package:vocabulary_sleep_app/src/ui/theme/app_theme.dart';

import 'support/lexicon_real50k_application.dart';
import 'support/practice_process_sandbox.dart';

const _source = 'custom:inflection-acceptance';
const _book = 'Rail vocabulary';
const _word = 'wait';
const _meaning = 'stay until an event';
const _example = 'They waited by the door and are still waiting.';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Android reads and saves offline dictionary inflections', (
    tester,
  ) async {
    if (!Platform.isAndroid || !kProfileMode) {
      throw StateError('Use the isolated Android Profile build');
    }
    final sandbox = PracticeProcessSandbox.open();
    final root = sandbox.root.path;
    final phase = File(p.join(root, 'reading-phase')).readAsStringSync().trim();
    expect(phase, isIn(['save', 'reopen']));
    final saving = phase == 'save';
    PathProviderPlatform.instance = sandbox;
    FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
    HttpOverrides.global = OfflineProcessHttpOverrides();
    await AppI18nCatalog.loadFromAssets();
    await sandbox.getApplicationSupportPath();
    final database = saving
        ? await AppDatabaseService.createIsolated(sandbox.databasePath)
        : await AppDatabaseService.openIsolated(sandbox.databasePath);
    configureLexiconProfile(database);
    if (saving) await _seedDictionary(database, sandbox.databasePath);
    final app = AppDependencies.create(database: database);
    try {
      await app.appState.init();
      final book = database.getWordbooks().singleWhere(
        (b) => b.path == _source,
      );
      final entry = database.getWords(book.id).single;
      expect(app.appState.studySensesForEntry(entry).single.language, 'en');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appStateProvider.overrideWith((_) => app.appState)],
          child: MaterialApp(
            theme: buildAppTheme(app.appState.config.appearance),
            home: saving
                ? WordDetailPage(initialWord: entry, lockToInitialEntry: true)
                : const ReadingLibraryPage(),
          ),
        ),
      );
      final store = database.readingLibrary;
      if (saving) {
        await _tap(tester, find.byTooltip('AI study assistant'));
        expect(find.text('Dictionary example'), findsOneWidget);
        expect(find.text(_example, findRichText: true), findsOneWidget);
        await _tap(tester, find.text('Try recalling the word'));
        expect(
          find.text('They … by the door and are still ….'),
          findsOneWidget,
        );
        expect(find.text(_example, findRichText: true), findsNothing);
        await _tap(tester, find.text('Reveal answer'));
        await _tap(tester, find.text('Add to reading draft'));
        await _tap(tester, find.text('Read the dictionary example'));
        await _openInflection(tester, 'waited');
        await _tap(tester, find.text('Mark as unfamiliar'));
        await _tap(tester, find.text('Save to my library'));
      } else {
        final previous =
            jsonDecode(File(p.join(root, 'save.json')).readAsStringSync())
                as Map<String, dynamic>;
        expect(pid, isNot(previous['pid']));
        expect(store.list().single.id, previous['materialId']);
        await _tap(tester, find.text('Continue reading wait'));
        await _openInflection(tester, 'waiting');
        expect(find.text('Remove unfamiliar mark'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await _tap(tester, find.text('Practice marked words'));
        expect(find.text('Practice preview · 1 words'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await _tap(tester, find.text('Continue editing the draft'));
        await _tap(tester, find.text('Generate this passage'));
        await _tap(
          tester,
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Generate this passage'),
          ),
        );
      }
      final saved = store.load(store.list().single.id)!;
      final material = saved.material;
      final selected = material.targets.single;
      final draft = ReadingDraft.decode(store.loadDraft()!.payload);
      expect(material.source, ReadingMaterialSource.dictionary);
      expect(material.language, 'en');
      expect(material.paragraphs.single.text, _example);
      expect(material.coveredTargets, {0});
      expect(saved.progress.unfamiliar, {0});
      expect(selected.wordId, entry.id);
      expect(selected.wordbookId, book.id);
      expect(draft.targets.single.key, selected.key);
      expect(draft.targets.single.example, _example);
      if (!saving) {
        final generated = draft.preview!;
        expect(generated.source, ReadingMaterialSource.dictionary);
        expect(generated.paragraphs.single.text, _example);
        expect(generated.coveredTargets, {0});
      }
      File(p.join(root, '$phase.json')).writeAsStringSync(
        jsonEncode({
          'pid': pid,
          'materialId': material.id,
          'digest': material.digest,
          'wordId': selected.wordId,
          'bookId': selected.wordbookId,
          'previewId': draft.preview?.id,
        }),
        flush: true,
      );
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      if (!app.appState.isDisposed) app.appState.dispose();
    }
  });
}

Future<void> _seedDictionary(
  AppDatabaseService database,
  String databasePath,
) async {
  await database.importWordbook(
    sourcePath: _source,
    name: _book,
    entries: const [
      WordEntryPayload(
        word: _word,
        primaryGloss: _meaning,
        fields: [
          WordFieldItem(key: 'examples', label: 'Example', value: [_example]),
        ],
      ),
    ],
  );
  final sqlite = sqlite3.open(databasePath);
  try {
    sqlite.execute('UPDATE wordbooks SET metadata_json = ? WHERE path = ?', [
      jsonEncode({'source_language': 'en'}),
      _source,
    ]);
  } finally {
    sqlite.dispose();
  }
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.pumpAndSettle();
  if (target.evaluate().isEmpty) {
    final scroll = find.byType(Scrollable).first;
    tester.state<ScrollableState>(scroll).position.jumpTo(0);
    await tester.pump();
    await tester.scrollUntilVisible(target, 180, scrollable: scroll);
  }
  await tester.ensureVisible(target);
  await tester.pump();
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target.hitTestable());
  await tester.pumpAndSettle();
}

Future<void> _openInflection(WidgetTester tester, String form) async {
  final paragraph = find.byWidgetPredicate(
    (widget) => widget is EditableText && widget.controller.text == _example,
  );
  await tester.ensureVisible(paragraph);
  await tester.pumpAndSettle();
  final render = tester.state<EditableTextState>(paragraph).renderEditable;
  final start = _example.indexOf(form);
  final box = render
      .getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: start + form.length),
      )
      .first;
  await tester.tapAt(render.localToGlobal(box.toRect().center));
  await tester.pumpAndSettle();
  final sheet = find.byType(BottomSheet);
  for (final text in [
    form,
    _word,
    _meaning,
    _book,
    'Sentence from the passage',
  ]) {
    expect(
      find.descendant(of: sheet, matching: find.text(text, findRichText: true)),
      findsOneWidget,
    );
  }
}
