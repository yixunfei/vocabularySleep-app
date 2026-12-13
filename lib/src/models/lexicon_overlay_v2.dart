import 'dart:convert';

import 'lexicon_entry_v2.dart';

class LexiconOverlayOp {
  LexiconOverlayOp._(this.operation, List<String> path, this._valueJson)
    : path = List.unmodifiable(path) {
    if (path.isEmpty ||
        path.length > 32 ||
        path.any((p) => p.isEmpty) ||
        {'entry_id', 'revision'}.contains(path.first)) {
      throw const FormatException('Invalid or protected overlay path');
    }
  }

  factory LexiconOverlayOp.set(List<String> path, Object? value) =>
      LexiconOverlayOp._('set', path, jsonEncode(value));
  factory LexiconOverlayOp.clear(List<String> path) =>
      LexiconOverlayOp._('clear', path, null);

  factory LexiconOverlayOp.fromJson(Map<String, Object?> raw) {
    final op = raw['op'];
    final path = raw['path'];
    final keys = op == 'set' ? {'op', 'path', 'value'} : {'op', 'path'};
    if ((op != 'set' && op != 'clear') ||
        path is! List ||
        path.any((p) => p is! String) ||
        raw.length != keys.length ||
        !raw.keys.toSet().containsAll(keys)) {
      throw const FormatException('Invalid overlay operation');
    }
    return op == 'set'
        ? LexiconOverlayOp.set(path.cast<String>(), raw['value'])
        : LexiconOverlayOp.clear(path.cast<String>());
  }

  final String operation;
  final List<String> path;
  final String? _valueJson;
  Object? get value => _valueJson == null ? null : jsonDecode(_valueJson);
  Map<String, Object?> toJson() => {
    'op': operation,
    'path': path,
    if (operation == 'set') 'value': value,
  };
}

/// Missing and JSON null are intentionally different states.
class LexiconValueSlot {
  LexiconValueSlot(this.exists, Object? value) : _json = jsonEncode(value);
  final bool exists;
  final String _json;
  Object? get value => jsonDecode(_json);

  bool sameAs(LexiconValueSlot other) =>
      exists == other.exists && (!exists || _equal(value, other.value));

  static bool _equal(Object? a, Object? b) {
    if (a is Map && b is Map) {
      return a.length == b.length &&
          a.keys.every((k) => b.containsKey(k) && _equal(a[k], b[k]));
    }
    if (a is List && b is List) {
      return a.length == b.length &&
          List.generate(a.length, (i) => i).every((i) => _equal(a[i], b[i]));
    }
    return a == b;
  }
}

class LexiconOverlayConflict {
  LexiconOverlayConflict(List<String> path, this.base, this.upstream, this.user)
    : path = List.unmodifiable(path);
  final List<String> path;
  final LexiconValueSlot base;
  final LexiconValueSlot upstream;
  final LexiconValueSlot user;
}

class LexiconOverlayResolution {
  LexiconOverlayResolution(this.entry, List<LexiconOverlayConflict> conflicts)
    : conflicts = List.unmodifiable(conflicts);
  final LexiconEntryV2 entry;
  final List<LexiconOverlayConflict> conflicts;
}

class LexiconOverlayV2 {
  /// Expresses the entire edited entry against its current upstream revision.
  static List<LexiconOverlayOp> operationsAgainst(
    LexiconEntryV2 upstream,
    LexiconEntryV2 edited,
  ) => List.unmodifiable([
    for (final key in {...upstream.data.keys, ...edited.data.keys})
      if (key != 'entry_id' &&
          key != 'revision' &&
          !LexiconValueSlot(
            upstream.data.containsKey(key),
            upstream.data[key],
          ).sameAs(
            LexiconValueSlot(edited.data.containsKey(key), edited.data[key]),
          ))
        if (edited.data.containsKey(key))
          LexiconOverlayOp.set([key], edited.data[key])
        else
          LexiconOverlayOp.clear([key]),
  ]);

  static LexiconOverlayResolution resolve({
    required LexiconEntryV2 base,
    required LexiconEntryV2 upstream,
    required List<LexiconOverlayOp> operations,
  }) {
    if (base.entryId != upstream.entryId || operations.length > 256) {
      throw const FormatException('Overlay identity or operation limit');
    }
    final user = _copy(base.data);
    for (final op in operations) {
      _write(user, op.path, LexiconValueSlot(op.operation == 'set', op.value));
    }
    // Reject edits that destroy required content before resolving a rebase.
    LexiconEntryV2.fromJson(user);
    final effective = _copy(upstream.data);
    final conflicts = <LexiconOverlayConflict>[];
    final handled = <String>{};
    for (final op in operations) {
      var path = op.path;
      for (var depth = 1; depth < path.length; depth++) {
        final ancestor = path.sublist(0, depth);
        final current = _read(upstream.data, ancestor);
        if (!current.exists || current.value is! Map) {
          path = ancestor;
          break;
        }
      }
      if (!handled.add(jsonEncode(path))) continue;
      final before = _read(base.data, path);
      final current = _read(upstream.data, path);
      final edited = _read(user, path);
      if (!before.sameAs(current) && !edited.sameAs(current)) {
        conflicts.add(LexiconOverlayConflict(path, before, current, edited));
      }
      _write(effective, path, edited);
    }
    return LexiconOverlayResolution(
      LexiconEntryV2.fromJson(effective),
      conflicts,
    );
  }

  static Map<String, Object?> _copy(Map<String, Object?> value) =>
      Map<String, Object?>.from(jsonDecode(jsonEncode(value)) as Map);

  static LexiconValueSlot _read(Map<String, Object?> value, List<String> path) {
    Object? current = value;
    for (final key in path) {
      if (current is! Map || !current.containsKey(key)) {
        return LexiconValueSlot(false, null);
      }
      current = current[key];
    }
    return LexiconValueSlot(true, current);
  }

  static void _write(
    Map<String, Object?> value,
    List<String> path,
    LexiconValueSlot slot,
  ) {
    Map target = value;
    for (final key in path.take(path.length - 1)) {
      if (target[key] is! Map) {
        if (!slot.exists) return;
        target[key] = <String, Object?>{};
      }
      target = target[key] as Map;
    }
    if (slot.exists) {
      target[path.last] = slot.value;
    } else {
      target.remove(path.last);
    }
  }
}
