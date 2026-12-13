import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../models/lexicon_local_media_reference_v2.dart';
import '../models/lexicon_package_manifest_v2.dart';
import '../models/lexicon_package_media_reference_v2.dart';

final class LexiconLocalMediaDraftV2 {
  LexiconLocalMediaDraftV2._(this.path, this.label, this.media, this.bytes);
  final String path, label;
  final LexiconPackageMediaReferenceV2 media;
  final int bytes;

  Map<String, Object?> get reference => {
    'type': media.type,
    'source': '${LexiconLocalMediaReferenceV2.prefix}${media.path}',
    'label': label,
    'mimeType': media.mime,
  };

  static Future<LexiconLocalMediaDraftV2> stage(
    String path,
    String name,
  ) async {
    final label = p.basename(name);
    var extension = p.extension(label).toLowerCase().replaceFirst('.', '');
    if (!LexiconLocalMediaReferenceV2.extensions.contains(extension) ||
        label.isEmpty ||
        label.length > 255) {
      throw const FormatException('Unsupported local media type');
    }
    if (extension == 'jpeg') extension = 'jpg';
    final selected = File(path).absolute;
    await LexiconPackageManifestV2.requireFile(selected.path);
    // Android's picker cache can use a system alias for the app sandbox.
    final source = File(await selected.resolveSymbolicLinks());
    await LexiconPackageManifestV2.requireFile(source.path);
    final length = await source.length();
    const limit = LexiconPackageMediaReferenceV2.fileLimit;
    if (length < 1 || length > limit) {
      throw const FormatException('Local media file size limit');
    }
    final temporaryRoot = Directory(
      await Directory.systemTemp.resolveSymbolicLinks(),
    );
    final root = await temporaryRoot.createTemp('lexicon-draft-');
    final file = File(p.join(root.path, 'media.$extension'));
    try {
      final output = await file.open(mode: FileMode.write);
      var count = 0;
      try {
        await for (final chunk in source.openRead(0, length + 1)) {
          count += chunk.length;
          if (count > length) throw const FormatException('Media size changed');
          await output.writeFrom(chunk);
        }
        await output.flush();
      } finally {
        await output.close();
      }
      if (count != length) throw const FormatException('Media size changed');
      await _validateFormat(file, extension, length);
      if (extension != 'wav') await _checkImage(file);
      final digest = await sha256.bind(file.openRead(0, length)).first;
      return LexiconLocalMediaDraftV2._(
        file.path,
        label,
        LexiconPackageMediaReferenceV2.parse('media-$digest.$extension'),
        length,
      );
    } catch (_) {
      await root.delete(recursive: true);
      rethrow;
    }
  }

  Future<void> dispose() => File(path).parent.delete(recursive: true);
}

Future<void> _checkImage(File file) async {
  final buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      if (descriptor.width > 8192 ||
          descriptor.height > 8192 ||
          descriptor.width * descriptor.height > 32 * 1024 * 1024) {
        throw const FormatException('Media image dimensions exceed limit');
      }
      final codec = await descriptor.instantiateCodec(
        targetWidth: descriptor.width > 256 ? 256 : descriptor.width,
      );
      try {
        (await codec.getNextFrame()).image.dispose();
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

Future<void> _validateFormat(File file, String extension, int length) async {
  final stream = await file.open();
  try {
    final bytes = await stream.read(33);
    final header = ByteData.sublistView(bytes);
    final valid = switch (extension) {
      'png' =>
        bytes.length >= 33 &&
            header.getUint32(0) == 0x89504e47 &&
            header.getUint32(4) == 0x0d0a1a0a &&
            header.getUint32(8) == 13 &&
            header.getUint32(12) == 0x49484452 &&
            header.getUint32(16) > 0 &&
            header.getUint32(20) > 0,
      'jpg' =>
        bytes.length >= 4 &&
            bytes[0] == 255 &&
            bytes[1] == 216 &&
            bytes[2] == 255 &&
            await _hasJpegEnd(stream, length),
      'webp' =>
        bytes.length >= 20 &&
            header.getUint32(0) == 0x52494646 &&
            header.getUint32(4, Endian.little) == length - 8 &&
            header.getUint32(8) == 0x57454250 &&
            {0x56503820, 0x5650384c, 0x56503858}.contains(header.getUint32(12)),
      'wav' =>
        bytes.length >= 12 &&
            header.getUint32(0) == 0x52494646 &&
            header.getUint32(4, Endian.little) == length - 8 &&
            header.getUint32(8) == 0x57415645 &&
            await _isPcmWave(stream, length),
      _ => false,
    };
    if (!valid) {
      throw const FormatException('Media bytes do not match the type');
    }
  } finally {
    await stream.close();
  }
}

Future<bool> _hasJpegEnd(RandomAccessFile file, int length) async {
  await file.setPosition(length - 2);
  final marker = await file.read(2);
  return marker.length == 2 && marker[0] == 255 && marker[1] == 217;
}

Future<bool> _isPcmWave(RandomAccessFile file, int length) async {
  var offset = 12, block = 0;
  var hasData = false;
  // Bound chunk traversal even for adversarial files containing tiny chunks.
  for (var chunks = 0; chunks < 1024 && offset + 8 <= length; chunks++) {
    await file.setPosition(offset);
    final chunk = ByteData.sublistView(await file.read(8));
    final type = chunk.getUint32(0);
    final size = chunk.getUint32(4, Endian.little);
    offset += 8 + size + (size.isOdd ? 1 : 0);
    if (offset > length) return false;
    if (type == 0x666d7420) {
      if (size < 16 || block != 0) return false;
      final fmt = ByteData.sublistView(await file.read(16));
      final pcm = fmt.getUint16(0, Endian.little);
      final channels = fmt.getUint16(2, Endian.little);
      final rate = fmt.getUint32(4, Endian.little);
      final bytesPerSecond = fmt.getUint32(8, Endian.little);
      block = fmt.getUint16(12, Endian.little);
      final bits = fmt.getUint16(14, Endian.little);
      if (pcm != 1 ||
          !{1, 2}.contains(channels) ||
          rate == 0 ||
          !{8, 16, 24, 32}.contains(bits) ||
          block != channels * bits ~/ 8 ||
          bytesPerSecond != rate * block) {
        return false;
      }
    }
    if (type == 0x64617461) {
      if (hasData || block == 0 || size == 0 || size % block != 0) return false;
      hasData = true;
    }
  }
  return offset == length && hasData;
}
