import 'dart:io';
import 'dart:ui' as ui;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/data_management_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/lexicon_backup_page.dart';
import 'test_support/pinned_practice_ui_harness.dart';

class _Picker extends FilePicker {
  String? directory;
  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    bool lockParentWindow = false,
    String? initialDirectory,
  }) async => directory;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PinnedPracticeUiHarness h;
  late _Picker picker;
  late String backup;
  FilePicker? previous;
  setUpAll(() async {
    try {
      previous = FilePicker.platform;
    } catch (_) {
      /* no platform picker */
    }
    await AppI18nCatalog.loadFromAssets();
  });
  tearDownAll(() {
    if (previous != null) FilePicker.platform = previous!;
    AppI18nCatalog.resetForTesting();
  });
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    h = PinnedPracticeUiHarness(enableRuntimeSelection: true);
    await h.setUp();
    await h.state.init();
    final output = await Directory(p.join(h.temp.path, 'output')).create();
    backup = (await h.state.backupLexiconApplication(output.path)).directory;
    picker = _Picker()..directory = backup;
    FilePicker.platform = picker;
  });
  tearDown(() => h.tearDown());
  Finder key(String name) => find.byKey(ValueKey('lexicon-backup-$name'));
  List<Directory> candidates() => Directory(
    h.repository.runtimeSelection!.restoreRoot,
  ).listSync().whereType<Directory>().toList();

  Future<void> disposePreviewPage(WidgetTester tester) async {
    await h.disposeUi(tester);
    final root = Directory(h.repository.runtimeSelection!.restoreRoot);
    bool hasReview() => root.listSync().any(
      (entry) => p.basename(entry.path).startsWith('.review-'),
    );
    await tester.runAsync(() async {
      final end = DateTime.now().add(const Duration(seconds: 10));
      while (hasReview() && DateTime.now().isBefore(end)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    expect(hasReview(), isFalse);
  }

  Future<void> action(WidgetTester tester, String name) async {
    await h.tap(tester, key(name), settle: false);
    await tester.runAsync(() async {
      final end = DateTime.now().add(const Duration(seconds: 20));
      do {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump(const Duration(milliseconds: 100));
        if (DateTime.now().isAfter(end)) fail('Backup UI did not settle');
      } while (find.byType(LinearProgressIndicator).evaluate().isNotEmpty);
    });
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> open(WidgetTester tester, {double scale = 1}) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await h.mount(tester, const DataManagementPage(), textScale: scale);
    expect(find.byType(LexiconBackupPage), findsOneWidget);
  }

  testWidgets(
    'canonical settings creates complete backup; cancelled selection retains preview',
    (tester) async {
      await open(tester);
      picker.directory = p.dirname(backup);
      await action(tester, 'create');
      expect(key('created'), findsOneWidget);
      picker.directory = backup;
      await action(tester, 'choose');
      expect(key('statistics'), findsOneWidget);
      final original = candidates().single;
      picker.directory = null;
      await action(tester, 'choose');
      expect(key('statistics'), findsOneWidget);
      expect(candidates().single.path, original.path);
      picker.directory = backup;
      await action(tester, 'choose');
      expect(key('statistics'), findsOneWidget);
      expect(candidates(), hasLength(1));
      expect(candidates().single.path, isNot(original.path));
      expect(h.repository.runtimeSelection!.current.generation, 1);
      await disposePreviewPage(tester);
    },
  );

  testWidgets(
    'lost reply displays durable restart state and blocks route dismissal',
    (tester) async {
      await open(tester);
      await action(tester, 'choose');
      await tester.runAsync(
        () => File(p.join(backup, 'manifest.json')).writeAsString('{}'),
      );
      h.repository.loseRestoreReply = true;
      await action(tester, 'confirm');
      expect(key('restart'), findsOneWidget);
      expect(key('error'), findsNothing);
      expect(key('confirm'), findsNothing);
      final scope = tester.widget<PopScope>(find.byType(PopScope).first);
      expect(scope.canPop, false);
      expect(h.repository.runtimeSelection!.current.generation, 2);
      await h.disposeUi(tester);
    },
  );

  testWidgets('leaving review releases its unselected copy', (tester) async {
    await open(tester);
    await action(tester, 'choose');
    expect(candidates(), hasLength(1));
    expect(tester.widget<PopScope>(find.byType(PopScope).first).canPop, true);
    await disposePreviewPage(tester);
    expect(candidates(), isEmpty);
    expect(h.repository.runtimeSelection!.current.generation, 1);
  });

  testWidgets('corrupted input has no confirmation', (tester) async {
    await open(tester);
    await tester.runAsync(
      () => File(p.join(backup, 'manifest.json')).writeAsString('{}'),
    );
    await action(tester, 'choose');
    expect(key('error'), findsOneWidget);
    expect(key('confirm'), findsNothing);
    await h.disposeUi(tester);
  });

  for (final locale in ['zh', 'en', 'ja', 'de', 'fr', 'es', 'ru']) {
    testWidgets('$locale review and retry fit 375dp large text', (
      tester,
    ) async {
      h.state.setUiLanguage(locale);
      if (locale == 'en' || locale == 'de') {
        await tester.runAsync(h.loadPreviewFont);
      }
      await open(tester, scale: 1.4);
      await action(tester, 'choose');
      expect(tester.getSize(key('confirm')).height, greaterThanOrEqualTo(48));
      h.repository.failRestore = true;
      await action(tester, 'confirm');
      expect(key('error'), findsOneWidget);
      expect(tester.getRect(key('confirm')).bottom, lessThanOrEqualTo(812));
      if (locale == 'en' || locale == 'de') {
        await tester.runAsync(() async {
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(const ValueKey('practice-recovery-capture')),
          );
          final picture = await boundary.toImage(pixelRatio: 1.5);
          try {
            final bytes = await picture.toByteData(
              format: ui.ImageByteFormat.png,
            );
            await File(
              'build/lexicon-backup-$locale.png',
            ).writeAsBytes(bytes!.buffer.asUint8List());
          } finally {
            picture.dispose();
          }
        });
      }
      h.repository.failRestore = false;
      await action(tester, 'confirm');
      expect(h.repository.restoreRequests, hasLength(2));
      expect(h.repository.restoreRequests.toSet(), hasLength(1));
      expect(key('restart'), findsOneWidget);
      await h.disposeUi(tester);
    });
  }
}
