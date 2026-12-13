/// Package filenames and references are portable and carry their byte identity.
class LexiconPackageMediaReferenceV2 {
  LexiconPackageMediaReferenceV2._(
    this.path,
    this.digest,
    this.type,
    this.mime,
  );

  static const schema = 'pipeline.v2.1';
  static const prefix = 'package-media:';
  static const fileLimit = 64 * 1024 * 1024;
  static final _filename = RegExp(r'^media-([a-f0-9]{64})\.([a-z0-9]+)$');
  static const _formats = {
    'png': ('image', 'image/png'),
    'jpg': ('image', 'image/jpeg'),
    'webp': ('image', 'image/webp'),
    'wav': ('audio', 'audio/wav'),
    'mp3': ('audio', 'audio/mpeg'),
    'ogg': ('audio', 'audio/ogg'),
    'm4a': ('audio', 'audio/mp4'),
    'mp4': ('video', 'video/mp4'),
    'webm': ('video', 'video/webm'),
    'bin': ('file', 'application/octet-stream'),
  };

  final String path;
  final String digest;
  final String type;
  final String mime;

  static LexiconPackageMediaReferenceV2 parse(String path) {
    final match = _filename.firstMatch(path);
    final format = _formats[match?.group(2)];
    if (match == null || match.end != path.length || format == null) {
      throw const FormatException('Invalid package media filename');
    }
    return LexiconPackageMediaReferenceV2._(
      path,
      match.group(1)!,
      format.$1,
      format.$2,
    );
  }

  static bool isLocal(Map reference) {
    final source = reference['source'];
    return source is String && source.startsWith(prefix);
  }

  static LexiconPackageMediaReferenceV2 fromReference(Map reference) {
    final file = parse(
      (reference['source'] as String).substring(prefix.length),
    );
    final mime = reference['mimeType'];
    if (reference['type'] != file.type || (mime != null && mime != file.mime)) {
      throw const FormatException('Invalid package media reference type');
    }
    return file;
  }

  static Iterable<Map> references(Map entry) sync* {
    final media = entry['media'];
    if (media is List) yield* media.whereType<Map>().where(isLocal);
    final extensions = entry['extensions'];
    final source = extensions is Map ? extensions['source'] : null;
    final fields = source is Map ? source['fields'] : null;
    if (fields is List) {
      for (final field in fields.whereType<Map>()) {
        final attachments = field['media'];
        if (attachments is List) {
          yield* attachments.whereType<Map>().where(isLocal);
        }
      }
    }
  }
}
