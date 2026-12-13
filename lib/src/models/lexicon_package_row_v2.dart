import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getAdler32;

import 'lexicon_package_manifest_v2.dart';

/// SQLite stores canonical JSON as text, or as a length-prefixed zlib blob
/// when the manifest explicitly declares the row codec.
final class LexiconPackageRowV2 {
  static String sizeProjection(String column) =>
      '''
    typeof($column) AS json_type, length(CAST($column AS BLOB)) AS json_bytes,
    CASE WHEN typeof($column)='blob' THEN substr($column,1,4) END AS json_header
  ''';

  static int decodedLength(Map<String, Object?> row, {required bool packed}) {
    final bytes = row['json_bytes'];
    if (bytes is int && bytes <= LexiconPackageManifestV2.rowLimit) {
      if (row['json_type'] == 'text') return bytes;
      final header = row['json_header'];
      if (packed && row['json_type'] == 'blob' && header is Uint8List) {
        return _packedLength(header, bytes);
      }
    }
    throw const FormatException('Package database JSON size or type');
  }

  static Object? decode(Object? value, {required bool packed}) {
    if (value is String) return jsonDecode(value);
    if (!packed || value is! Uint8List) {
      throw const FormatException('Invalid SQLite JSON storage');
    }
    final length = _packedLength(value, value.length);
    final output = _BoundedJsonBytes(length);
    final decoder = zlib.decoder.startChunkedConversion(output);
    decoder.add(Uint8List.sublistView(value, 4));
    decoder.close();
    final decoded = output.bytes.takeBytes();
    // The platform inflater may yield all bytes when the trailer is missing.
    final checksum = ByteData.sublistView(value).getUint32(value.length - 4);
    if (getAdler32(decoded) != checksum) {
      throw const FormatException('SQLite JSON checksum mismatch');
    }
    return jsonDecode(utf8.decode(decoded));
  }

  static int _packedLength(Uint8List header, int encodedSize) {
    if (header.length < 4 || encodedSize < 12) {
      throw const FormatException('Invalid compressed SQLite JSON header');
    }
    final length = ByteData.sublistView(header).getUint32(0);
    if (length <= encodedSize || length > LexiconPackageManifestV2.rowLimit) {
      throw const FormatException('Invalid compressed SQLite JSON size');
    }
    return length;
  }
}

final class _BoundedJsonBytes implements Sink<List<int>> {
  _BoundedJsonBytes(this.length);

  final int length;
  final bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> data) {
    if (data.length > length - bytes.length) {
      throw const FormatException('SQLite JSON exceeds decoded size');
    }
    bytes.add(data);
  }

  @override
  void close() {
    if (bytes.length != length) {
      throw const FormatException('SQLite JSON decoded size mismatch');
    }
  }
}
