import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Bounded, strict reader for the typed records in a shadow identity ledger.
/// Unread cells remain typed bytes, including invalid historical TEXT.
class LexiconLegacyArchiveV2 {
  LexiconLegacyArchiveV2._(this.tables, this.sha256Value);
  final Map<String, List<LexiconLegacyRowV2>> tables;
  final String sha256Value;

  factory LexiconLegacyArchiveV2.read(
    Iterable<String> records,
    String expectedSha,
  ) {
    final tables = <String, List<LexiconLegacyRowV2>>{};
    final digest = _LegacyDigest();
    final hash = sha256.startChunkedConversion(digest);
    List<String>? columns;
    List<LexiconLegacyRowV2>? rows;
    var total = 0;
    try {
      for (final record in records) {
        final bytes = utf8.encode('$record\n');
        total += bytes.length;
        if (bytes.length > 4 * 1024 * 1024 + 1 || total > 8 * 1024 * 1024) {
          throw const FormatException('Legacy word archive size limit');
        }
        hash.add(bytes);
        final raw = jsonDecode(record);
        if (raw is Map) {
          const names = {
            'words',
            'word_fields',
            'word_field_styles',
            'word_field_tags',
            'word_field_media',
          };
          if (raw.length != 2 ||
              !names.contains(raw['table']) ||
              raw['columns'] is! List ||
              tables.containsKey(raw['table'])) {
            throw const FormatException('Invalid legacy archive table');
          }
          if ((raw['columns'] as List).any((v) => v is! String)) {
            throw const FormatException('Invalid legacy column name');
          }
          columns = (raw['columns'] as List).cast<String>();
          if (columns.isEmpty || columns.toSet().length != columns.length) {
            throw const FormatException('Invalid legacy archive columns');
          }
          tables[raw['table'] as String] = rows = [];
        } else if (raw is List &&
            columns != null &&
            rows != null &&
            raw.length == columns.length) {
          rows.add(
            LexiconLegacyRowV2({
              for (var i = 0; i < columns.length; i++)
                columns[i]: _cell(raw[i]),
            }),
          );
        } else {
          throw const FormatException('Invalid legacy archive row');
        }
      }
    } finally {
      hash.close();
    }
    if (digest.value != expectedSha ||
        tables.length != 5 ||
        tables['words']!.length != 1) {
      throw const FormatException('Legacy archive identity or digest mismatch');
    }
    return LexiconLegacyArchiveV2._(tables, digest.value!);
  }

  /// Each remainder carries its original row locator and typed values.
  List<Map<String, Object?>> remaining() => [
    for (final table in tables.entries)
      for (final row in table.value)
        if (row.remaining.isNotEmpty)
          {
            'table': table.key,
            'identity': row.identity,
            'values': row.remaining,
          },
  ];

  static List<Object?> _cell(Object? raw) {
    if (raw is! List ||
        raw.isEmpty ||
        (raw.first == 'null' ? raw.length != 1 : raw.length != 2) ||
        !{'null', 'text', 'blob', 'integer', 'real'}.contains(raw.first) ||
        (raw.first != 'null' && raw[1] is! String)) {
      throw const FormatException('Invalid typed legacy cell');
    }
    if (raw.first == 'integer') {
      if (int.tryParse(raw[1] as String)?.toString() != raw[1]) {
        throw const FormatException('Invalid legacy integer encoding');
      }
    } else if (raw.first != 'null') {
      final bytes = base64Decode(raw[1] as String);
      if (base64Encode(bytes) != raw[1] ||
          (raw.first == 'real' && bytes.length != 8)) {
        throw const FormatException('Invalid legacy byte encoding');
      }
    }
    return List<Object?>.unmodifiable(raw);
  }
}

class LexiconLegacyRowV2 {
  LexiconLegacyRowV2(Map<String, List<Object?>> values)
    : _values = values,
      remaining = Map.of(values),
      identity = values['id'] ?? values['word_field_id'];
  final Map<String, List<Object?>> _values;
  final Map<String, List<Object?>> remaining;
  final List<Object?>? identity;

  Object? read(String name) {
    final value = _values[name];
    if (value == null) throw FormatException('Missing legacy column $name');
    switch (value.first) {
      case 'null':
        return null;
      case 'text':
        return utf8.decode(base64Decode(value[1] as String));
      case 'integer':
        return int.parse(value[1] as String);
      case 'real':
        final bytes = base64Decode(value[1] as String);
        if (bytes.length != 8) {
          throw const FormatException('Invalid legacy real');
        }
        return ByteData.sublistView(bytes).getFloat64(0, Endian.big);
      case 'blob':
        return base64Decode(value[1] as String);
      default:
        throw const FormatException('Invalid legacy type');
    }
  }

  Object? take(String name) {
    final value = read(name);
    remaining.remove(name);
    return value;
  }

  String text(String name, {bool nullable = false}) {
    final value = read(name);
    if (value == null && nullable) return '';
    if (value is! String) throw FormatException('Invalid legacy text $name');
    return value;
  }

  int integer(String name) {
    final value = read(name);
    if (value is! int) throw FormatException('Invalid legacy integer $name');
    return value;
  }

  /// Identity/order/derived cells stay in the immutable archive, not content.
  void account(Iterable<String> columns) {
    for (final column in columns) {
      remaining.remove(column);
    }
  }
}

class _LegacyDigest implements Sink<Digest> {
  String? value;
  @override
  void add(Digest digest) => value = digest.toString();
  @override
  void close() {}
}
