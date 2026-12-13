import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../models/lexicon_package_manifest_v2.dart';

typedef LexiconDirectoryInstallationV2 = ({int wordbookId, String packageId});

final class LexiconDirectoryBookV2 {
  LexiconDirectoryBookV2._(Map<String, dynamic> row)
    : id = row['bookId'] as String,
      name = row['name'] as String,
      category = List<String>.unmodifiable(row['category'] as List),
      itemCount = row['items'] as int,
      structureComplete = row['structureComplete'] as bool,
      sourceLanguage = row['sourceLanguage'] as String,
      glossLanguage = row['glossLanguage'] as String,
      sourceSha256 = row['sourceSha256'] as String,
      _entries = row['entries'] as int,
      _packagePath = row['package'] as String?,
      packageId = row['packageSha256'] as String?;

  final String id;
  final String name;
  final List<String> category;
  final int itemCount;
  final bool structureComplete;
  final String sourceLanguage;
  final String glossLanguage;
  final String sourceSha256;
  final int _entries;
  final String? _packagePath;
  final String? packageId;

  bool get hasLocalPackage => _packagePath != null;
}

/// A pinned offline directory. Browsing reads only its metadata.
final class LexiconLocalDirectoryV2 {
  LexiconLocalDirectoryV2._(
    this._root,
    Map<String, LexiconDirectoryBookV2> books,
  ) : _books = Map.unmodifiable(books),
      categories = List.unmodifiable({
        for (final book in books.values) book.category.first,
      });

  final String _root;
  final Map<String, LexiconDirectoryBookV2> _books;
  final List<String> categories;

  static Future<LexiconLocalDirectoryV2> open(
    String path, {
    required String expectedSha256,
  }) => Isolate.run(() async {
    final file = File(path).absolute;
    await LexiconPackageManifestV2.requireFile(file.path);
    const limit = LexiconPackageManifestV2.rowLimit;
    final input = await file.open();
    final List<int> bytes;
    try {
      bytes = await input.read(limit + 1);
    } finally {
      await input.close();
    }
    if (bytes.length > limit ||
        sha256.convert(bytes).toString() != expectedSha256) {
      throw const FormatException('Offline directory digest mismatch');
    }
    final parsed = jsonDecode(utf8.decode(bytes));
    if (parsed is! Map<String, dynamic> ||
        parsed['format'] != 'wordbook.local-directory-fixture.v1' ||
        parsed['releaseAllowed'] != false ||
        !_isDigest(parsed['governanceSha256']) ||
        parsed['books'] is! List) {
      throw const FormatException('Invalid offline directory');
    }
    final books = <String, LexiconDirectoryBookV2>{};
    final sourcePaths = <String>{};
    for (final row in parsed['books'] as List) {
      final book = _parseBook(row);
      if (books.containsKey(book.id) ||
          !sourcePaths.add((row as Map)['path'] as String)) {
        throw const FormatException('Duplicate offline directory identity');
      }
      books[book.id] = book;
    }
    return LexiconLocalDirectoryV2._(
      await file.parent.resolveSymbolicLinks(),
      books,
    );
  });

  List<LexiconDirectoryBookV2> filter({
    String query = '',
    String? category,
    bool availableOnly = false,
  }) {
    final term = query.trim().toLowerCase();
    return [
      for (final book in _books.values)
        if ((category == null || book.category.first == category) &&
            (!availableOnly || book.hasLocalPackage) &&
            (term.isEmpty || book.name.toLowerCase().contains(term)))
          book,
    ];
  }

  Future<({LexiconDirectoryBookV2 book, String path, String packageId})>
  resolvePackage(String id) async {
    final book = _books[id];
    if (book == null || !book.hasLocalPackage) {
      throw StateError('Offline directory package unavailable');
    }
    final path = await Directory(
      p.joinAll([_root, ...p.posix.split(book._packagePath!)]),
    ).resolveSymbolicLinks();
    if (!p.isWithin(_root, path)) {
      throw const FormatException('Offline package escapes directory');
    }
    final manifest = await LexiconPackageManifestV2.read(path);
    final data = manifest.data;
    final metadata = data['book'] as Map;
    if (manifest.packageId != book.packageId ||
        manifest.bookId != id ||
        data['source']['sha256'] != book.sourceSha256 ||
        data['entries'] != book._entries ||
        data['items'] != book.itemCount ||
        metadata['source_language'] != book.sourceLanguage ||
        metadata['gloss_language'] != book.glossLanguage) {
      throw const FormatException('Offline package and directory mismatch');
    }
    return (book: book, path: path, packageId: manifest.packageId);
  }

  static LexiconDirectoryBookV2 _parseBook(Object? raw) {
    if (raw is! Map<String, dynamic> ||
        raw['releaseAllowed'] != false ||
        raw['structureComplete'] is! bool ||
        !_validText(raw['name']) ||
        !_validText(raw['sourceLanguage']) ||
        !_validText(raw['glossLanguage']) ||
        !_relative(raw['path']) ||
        !_isDigest(raw['sourceSha256']) ||
        !_isDigest(raw['stageManifestSha256'])) {
      throw const FormatException('Invalid offline directory entry');
    }
    LexiconPackageManifestV2.identity(raw['bookId']);
    LexiconPackageManifestV2.integer(raw['items']);
    LexiconPackageManifestV2.integer(raw['entries']);
    final parts = p.posix.split(raw['path'] as String);
    final category = raw['category'];
    if (category is! List ||
        category.isEmpty ||
        category.length != parts.length - 1 ||
        !Iterable<int>.generate(
          category.length,
        ).every((index) => category[index] == parts[index])) {
      throw const FormatException('Invalid offline directory category');
    }
    if (raw.containsKey('package') ||
        raw.containsKey('packageSha256') ||
        raw.containsKey('packageBytes')) {
      if (raw['structureComplete'] != true ||
          !_relative(raw['package']) ||
          !_isDigest(raw['packageSha256'])) {
        throw const FormatException('Invalid offline directory package');
      }
      LexiconPackageManifestV2.integer(raw['packageBytes'], 1);
    }
    return LexiconDirectoryBookV2._(raw);
  }

  static bool _validText(Object? value) =>
      value is String && value.trim().isNotEmpty && value.length <= 1000;

  static bool _isDigest(Object? value) =>
      value is String && RegExp(r'^[a-f0-9]{64}$').hasMatch(value);

  static bool _relative(Object? value) =>
      value is String &&
      !value.contains(r'\') &&
      !value.contains(':') &&
      value
          .split('/')
          .every((part) => part.isNotEmpty && part != '.' && part != '..');
}
