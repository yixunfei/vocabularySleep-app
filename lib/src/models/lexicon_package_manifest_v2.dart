import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'lexicon_package_media_reference_v2.dart';

/// The current offline package contract. No publication authorization implied.
class LexiconPackageManifestV2 {
  LexiconPackageManifestV2._(this.json, this.packageId, this.files);

  static const rowLimit = 4 * 1024 * 1024;
  static const chunkTarget = 2 * 1024 * 1024;
  static const packageLimit = 1024 * 1024 * 1024;
  final String json;
  final String packageId;
  final List<Map<String, Object?>> files;
  Map<String, dynamic> get data => jsonDecode(json) as Map<String, dynamic>;
  String get bookId => data['book']['book_id'] as String;
  Iterable<Map<String, Object?>> get mediaFiles =>
      files.where((file) => file['kind'] == 'media');

  static Future<LexiconPackageManifestV2> read(String directory) async {
    final file = File(p.join(directory, 'manifest.json'));
    await requireFile(file.path);
    if (await file.length() > rowLimit) {
      throw const FormatException('Manifest size limit');
    }
    final bytes = await file.readAsBytes();
    if (bytes.length > rowLimit) {
      throw const FormatException('Manifest size limit');
    }
    final json = utf8.decode(bytes);
    final raw = jsonDecode(json);
    _validate(raw);
    return LexiconPackageManifestV2._(
      json,
      sha256.convert(bytes).toString(),
      List.unmodifiable([
        for (final file in raw['files'] as List)
          Map<String, Object?>.unmodifiable(file as Map),
      ]),
    );
  }

  static Future<void> requireFile(String path) async {
    if (await FileSystemEntity.type(path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const FormatException('Package payload must be a regular file');
    }
  }

  static void fields(Object? value, Set<String> keys) {
    if (value is! Map ||
        value.length != keys.length ||
        !keys.every(value.containsKey)) {
      throw const FormatException('Invalid package fields');
    }
  }

  static void identity(Object? value) {
    if (value is! String ||
        !RegExp(
          r'^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$',
        ).hasMatch(value)) {
      throw const FormatException('Invalid package identity');
    }
  }

  static void _digest(Object? value) {
    if (value is! String || !RegExp(r'^[a-f0-9]{64}$').hasMatch(value)) {
      throw const FormatException('Invalid package digest');
    }
  }

  static void _text(Object? value) {
    if (value is! String || value.trim().isEmpty) {
      throw const FormatException('Invalid package text');
    }
  }

  static void integer(Object? value, [int minimum = 0]) {
    if (value is! int || value < minimum) {
      throw const FormatException('Invalid package integer');
    }
  }

  static void sourceRef(Object? value, Map source) {
    fields(value, {'source_id', 'sha256', 'location'});
    final ref = value as Map;
    _text(ref['location']);
    if (ref['source_id'] != source['source_id'] ||
        ref['sha256'] != source['sha256']) {
      throw const FormatException('Package source reference mismatch');
    }
  }

  static bool packedSqliteRows(Map manifest) {
    if (!manifest.containsKey('sqlite_row_codec')) return false;
    if (manifest['sqlite_row_codec'] != 'zlib-v1') {
      throw const FormatException('Unsupported SQLite row codec');
    }
    return true;
  }

  static void _validate(Object? raw) {
    fields(raw, {
      'schema',
      'tool_version',
      'source',
      'book',
      'entries',
      'items',
      'release_allowed',
      'files',
      'chunk_target',
      if (raw is Map && raw.containsKey('sqlite_row_codec')) 'sqlite_row_codec',
    });
    final m = raw as Map;
    packedSqliteRows(m);
    final media = m['schema'] == LexiconPackageMediaReferenceV2.schema;
    if ((!media && m['schema'] != 'pipeline.v2.0') ||
        m['release_allowed'] != false ||
        m['chunk_target'] != chunkTarget) {
      throw const FormatException('Unsupported offline content package');
    }
    _text(m['tool_version']);
    integer(m['entries']);
    integer(m['items']);
    fields(m['source'], {
      'source_id',
      'sha256',
      'name',
      'license_status',
      'metadata',
    });
    final source = m['source'] as Map;
    for (final key in ['source_id', 'name', 'license_status']) {
      _text(source[key]);
    }
    _digest(source['sha256']);
    if (source['metadata'] is! Map) {
      throw const FormatException('Invalid package source metadata');
    }
    fields(m['book'], {
      'book_id',
      'revision',
      'source_language',
      'gloss_language',
    });
    final book = m['book'] as Map;
    identity(book['book_id']);
    _digest(book['revision']);
    for (final key in ['source_language', 'gloss_language']) {
      if (book[key] is! String ||
          !RegExp(r'^[A-Za-z]{2,8}(-[A-Za-z0-9]{1,8})*$').hasMatch(book[key])) {
        throw const FormatException('Invalid package language');
      }
    }
    _validateFiles(m['files'], media: media);
  }

  static void _validateFiles(Object? raw, {required bool media}) {
    if (raw is! List || raw.length > 10000) {
      throw const FormatException('Invalid package file list');
    }
    final names = <String>{};
    var total = 0;
    var hasMedia = false;
    for (final value in raw) {
      if (value is! Map) throw const FormatException('Invalid package file');
      final kind = value['kind'];
      if (!{'entries', 'items', 'sqlite', if (media) 'media'}.contains(kind)) {
        throw const FormatException('Invalid package file kind');
      }
      final shard = kind == 'entries' || kind == 'items';
      fields(value, {
        'path',
        'sha256',
        'bytes',
        'kind',
        if (shard) ...['records', 'uncompressed_bytes'],
      });
      final name = value['path'];
      if (name is! String ||
          !names.add(name) ||
          (kind == 'sqlite' && name != 'content.sqlite') ||
          (shard && !RegExp('^$kind-[0-9]{5}\\.jsonl\\.gz\$').hasMatch(name))) {
        throw const FormatException('Unsafe or duplicate package path');
      }
      _digest(value['sha256']);
      integer(value['bytes'], 1);
      final bytes = value['bytes'] as int;
      final limit = switch (kind) {
        'sqlite' => packageLimit,
        'media' => LexiconPackageMediaReferenceV2.fileLimit,
        _ => 8 * 1024 * 1024,
      };
      if (bytes > limit) {
        throw const FormatException('Package file size limit');
      }
      total += bytes;
      if (kind == 'media') {
        hasMedia = true;
        if (LexiconPackageMediaReferenceV2.parse(name).digest !=
            value['sha256']) {
          throw const FormatException('Package media filename digest mismatch');
        }
      }
      if (shard) {
        integer(value['records'], 1);
        integer(value['uncompressed_bytes'], 1);
        if (value['uncompressed_bytes'] > chunkTarget + rowLimit) {
          throw const FormatException('Package chunk size limit');
        }
      }
    }
    if (!names.contains('content.sqlite') ||
        total > packageLimit ||
        hasMedia != media) {
      throw const FormatException('Invalid package payload inventory or size');
    }
  }
}
