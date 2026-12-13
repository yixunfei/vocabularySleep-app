part of '../lexicon_android_backup_picker_test.dart';

const _mediaNames = {
  'sample.png': 'image/png',
  'sample.jpeg': 'image/jpeg',
  'sample.webp': 'image/webp',
  'sample.wav': 'audio/wav',
};

Future<void> _attachLocalMedia(
  WidgetTester tester,
  String root,
  LexiconRuntimeSession runtime,
) async {
  final fixtures = await Directory(p.join(root, 'media-fixtures')).create();
  final source = image.Image(width: 12, height: 10);
  image.fill(source, color: image.ColorRgb8(48, 91, 128));
  await localMediaPng(fixtures.path);
  await File(
    p.join(fixtures.path, 'sample.jpeg'),
  ).writeAsBytes(image.encodeJpg(source));
  await File(
    p.join(fixtures.path, 'sample.webp'),
  ).writeAsBytes(image.encodeWebP(source));
  await localMediaWave(fixtures.path);
  final inventory = <String, Object>{};
  for (final entry in _mediaNames.entries) {
    final bytes = await File(p.join(fixtures.path, entry.key)).readAsBytes();
    inventory[entry.key] = {
      'sha256': sha256.convert(bytes).toString(),
      'bytes': bytes.length,
      'mimeType': entry.value,
    };
  }
  await _marker(root, 'media-fixtures', {'files': inventory});

  final book = runtime.catalog.installedBookVersions().values.single;
  final summary = runtime.database
      .getWordsLite(book.wordbookId, limit: 1)
      .single;
  Navigator.of(tester.element(find.byType(AppShell))).push<void>(
    MaterialPageRoute(builder: (_) => WordEditorPage(original: summary)),
  );
  await _tapMedia(tester, 'lexicon-rich-fields');
  for (final name in _mediaNames.keys) {
    await _tapMedia(tester, 'lexicon-add-local-media');
    await _marker(root, 'attach-${p.extension(name).substring(1)}');
    await profileUntil(tester, () => find.text(name).evaluate().isNotEmpty);
  }
  await _marker(root, 'attachments-picked');
  await profileUntil(tester, () => !fixtures.existsSync());
  await _tapMedia(tester, 'lexicon-save');
  await profileUntil(
    tester,
    () => find.byType(WordEditorPage).evaluate().isEmpty,
  );
  expect(
    runtime.database.isolatedConnection.select('SELECT * FROM v2_local_media'),
    hasLength(4),
  );
}

Future<Map<String, Object>> _verifyLocalMedia(
  WidgetTester tester,
  String root,
  LexiconRuntimeSession runtime,
  WordEntry details,
) async {
  expect(Directory(p.join(root, 'media-fixtures')).existsSync(), isFalse);
  final evidence =
      jsonDecode(
            await File(
              p.join(root, 'backup-picker-media-fixtures.json'),
            ).readAsString(),
          )
          as Map;
  final files = evidence['files'] as Map;
  final media = details.fields
      .expand((field) => field.media)
      .where((attachment) => _mediaNames.containsKey(attachment.label));
  expect(media.map((attachment) => attachment.label), _mediaNames.keys);
  for (final attachment in media) {
    final row = files[attachment.label] as Map;
    final digest = row['sha256'] as String;
    expect(attachment.mimeType, row['mimeType']);
    expect(
      attachment.source,
      lexiconFrozenMediaPathV2(runtime.catalog.installer.root, digest),
    );
    final bytes = await File(attachment.source).readAsBytes();
    expect(bytes.length, row['bytes']);
    expect(sha256.convert(bytes).toString(), digest);
  }
  Navigator.of(tester.element(find.byType(AppShell))).push<void>(
    MaterialPageRoute(builder: (_) => WordDetailPage(initialWord: details)),
  );
  await _tapMedia(tester, 'lexicon-package-media-open');
  final list = find.descendant(
    of: find.byType(AlertDialog),
    matching: find.byType(Scrollable),
  );
  final decoded = <String, Map<String, int>>{};
  for (final name in _mediaNames.keys.where((name) => !name.endsWith('.wav'))) {
    final picture = find.byWidgetPredicate(
      (w) => w is Image && w.semanticLabel == name,
    );
    await tester.scrollUntilVisible(picture, 110, scrollable: list);
    final raw = find.descendant(of: picture, matching: find.byType(RawImage));
    await profileUntil(
      tester,
      () =>
          raw.evaluate().isNotEmpty &&
          tester.widget<RawImage>(raw).image != null,
    );
    final pixels = tester.widget<RawImage>(raw).image!;
    expect(pixels.width / pixels.height, closeTo(1.2, 0.02));
    decoded[name] = {'width': pixels.width, 'height': pixels.height};
  }
  final audio = find.ancestor(
    of: find.text('sample.wav'),
    matching: find.byType(ListTile),
  );
  Finder control(String key) =>
      find.descendant(of: audio, matching: find.byKey(ValueKey(key)));
  final play = control('lexicon-package-media-play');
  await tester.scrollUntilVisible(play, 110, scrollable: list);
  final playback = Stopwatch()..start();
  await tester.tap(play.hitTestable());
  await profileUntil(
    tester,
    () => control('lexicon-package-media-stop').evaluate().isNotEmpty,
  );
  await profileUntil(tester, () => play.evaluate().isNotEmpty);
  expect(playback.elapsed, greaterThan(const Duration(seconds: 2)));
  expect(tester.widget<ListTile>(audio).subtitle, isNull);
  expect(tester.widget<IconButton>(play).onPressed, isNotNull);
  expect(tester.takeException(), isNull);
  return {
    'files': files,
    'decoded': decoded,
    'playbackMillis': playback.elapsedMilliseconds,
  };
}

Future<void> _tapMedia(WidgetTester tester, String key) async {
  final target = find.byKey(ValueKey(key));
  await profileUntil(tester, () => target.evaluate().isNotEmpty);
  await tester.pump(const Duration(milliseconds: 350));
  await tester.ensureVisible(target);
  await profileUntil(tester, () => target.hitTestable().evaluate().length == 1);
  await tester.tap(target.hitTestable());
  await tester.pump();
}
