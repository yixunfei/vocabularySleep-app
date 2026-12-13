import 'lexicon_package_media_reference_v2.dart';

final class LexiconLocalMediaReferenceV2 {
  static const prefix = 'local-media:';
  static const extensions = ['png', 'jpg', 'jpeg', 'webp', 'wav'];

  static bool matches(Map reference) {
    final source = reference['source'];
    return source is String && source.startsWith(prefix);
  }

  static LexiconPackageMediaReferenceV2 parse(Map reference) {
    final name = (reference['source'] as String).substring(prefix.length);
    final file = LexiconPackageMediaReferenceV2.fromReference({
      ...reference,
      'source': '${LexiconPackageMediaReferenceV2.prefix}$name',
    });
    if (!extensions.contains(name.split('.').last) ||
        reference['mimeType'] != file.mime) {
      throw const FormatException('Invalid local media type');
    }
    return file;
  }

  static bool isAttachment(Map reference) =>
      matches(reference) || LexiconPackageMediaReferenceV2.isLocal(reference);

  static Iterable<Map> references(Map entry) sync* {
    final media = entry['media'];
    if (media is List) yield* media.whereType<Map>().where(matches);
    final extensions = entry['extensions'];
    final source = extensions is Map ? extensions['source'] : null;
    final fields = source is Map ? source['fields'] : null;
    if (fields is List) {
      for (final field in fields.whereType<Map>()) {
        final attachments = field['media'];
        if (attachments is List) {
          yield* attachments.whereType<Map>().where(matches);
        }
      }
    }
  }
}
