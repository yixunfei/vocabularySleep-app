import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/lexicon_entry_v2.dart';
import '../models/lexicon_package_manifest_v2.dart';
import '../models/lexicon_package_media_reference_v2.dart';
import '../models/word_field.dart';
import 'lexicon_frozen_media_v2.dart';
import 'lexicon_word_projection_v2.dart';

/// Only the package resolver can make paths available to the attachment UI.
class LexiconPackageMediaItemV2 extends WordFieldMediaItem {
  const LexiconPackageMediaItemV2.verified({
    required super.type,
    required super.source,
    required super.label,
    required super.mimeType,
  });
}

typedef LexiconMediaVerificationV2 = Map<String, (DateTime, DateTime)>;

/// The package inventory is fixed. Byte verification is scoped to a reader.
class LexiconPackageMediaV2 {
  LexiconPackageMediaV2(this.directory) : _files = const {};

  LexiconPackageMediaV2._(this.directory, this._files);

  final String directory;
  final Map<String, int> _files;
  final _verified = <String, (DateTime, DateTime)>{};

  /// Rollback and other complete-copy callers still verify the whole inventory.
  static Future<LexiconPackageMediaV2> open(
    String directory,
    String packageId,
  ) async {
    final media = await readIndex(directory, packageId);
    await media.verifyFiles(media._files.keys);
    return media;
  }

  static Future<LexiconPackageMediaV2> readIndex(
    String directory,
    String packageId,
  ) async {
    final manifest = await LexiconPackageManifestV2.read(directory);
    if (manifest.packageId != packageId) {
      throw const FormatException('Media package identity mismatch');
    }
    return LexiconPackageMediaV2._(directory, {
      for (final info in manifest.mediaFiles)
        info['path']! as String: info['bytes']! as int,
    });
  }

  Set<String> usedFiles(LexiconEntryV2 entry) {
    if (_files.isEmpty) return const {};
    final names = <String>{};
    for (final reference in LexiconPackageMediaReferenceV2.references(
      entry.data,
    )) {
      final name = (reference['source'] as String).substring(
        LexiconPackageMediaReferenceV2.prefix.length,
      );
      if (_files.containsKey(name)) names.add(name);
    }
    return names;
  }

  Future<LexiconMediaVerificationV2> verifyFiles(Iterable<String> names) async {
    final checks = <String, (DateTime, DateTime)>{};
    for (final name in names) {
      final bytes = _files[name];
      if (bytes == null) throw StateError('Undeclared package media');
      final file = File(p.join(directory, name));
      final before = await file.stat();
      final evidence = (before.modified, before.changed);
      if (before.type != FileSystemEntityType.file || before.size != bytes) {
        throw StateError('Missing package media or incorrect size');
      }
      if (_verified[name] != evidence) {
        _verified.remove(name);
        await verifyLexiconFrozenMediaFileV2(
          file.path,
          LexiconPackageMediaReferenceV2.parse(name).digest,
          bytes,
        );
        final after = await file.stat();
        if ((after.modified, after.changed) != evidence ||
            after.size != bytes ||
            after.type != FileSystemEntityType.file) {
          throw StateError('Package media changed during verification');
        }
        _verified[name] = evidence;
      }
      checks[name] = evidence;
    }
    return checks;
  }

  WordFieldMediaItem? resolve(
    Map reference,
    LexiconMediaResolverV2? fallback, {
    LexiconMediaVerificationV2? checks,
  }) {
    if (!LexiconPackageMediaReferenceV2.isLocal(reference)) {
      return fallback?.call(reference);
    }
    final media = LexiconPackageMediaReferenceV2.fromReference(reference);
    final bytes = _files[media.path];
    if (bytes == null) return null;
    final evidence = (checks ?? _verified)[media.path];
    final file = File(p.join(directory, media.path));
    final current = file.statSync();
    if (evidence == null ||
        current.type != FileSystemEntityType.file ||
        FileSystemEntity.typeSync(file.path, followLinks: false) !=
            FileSystemEntityType.file ||
        !p.equals(file.path, file.resolveSymbolicLinksSync()) ||
        current.size != bytes ||
        (current.modified, current.changed) != evidence) {
      throw StateError('Package media changed after verification');
    }
    final label = reference['label'];
    return LexiconPackageMediaItemV2.verified(
      type: WordFieldMediaType.values.byName(media.type),
      source: file.path,
      label: label is String ? label.trim() : '',
      mimeType: media.mime,
    );
  }
}
