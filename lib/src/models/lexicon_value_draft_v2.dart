import 'dart:convert';

import 'lexicon_overlay_v2.dart';

enum LexiconValueKind {
  missing,
  text,
  number,
  boolean,
  list,
  object,
  nullValue,
}

/// A detached content-field draft. Missing is distinct from an explicit null.
class LexiconValueDraftV2 {
  LexiconValueDraftV2(
    this.slot, {
    this.objectOnly = false,
    this.reservedKeys = const {},
  });
  LexiconValueSlot slot;
  final bool objectOnly;
  final Set<String> reservedKeys;

  LexiconValueKind get kind {
    if (!slot.exists) return LexiconValueKind.missing;
    return switch (slot.value) {
      String() => LexiconValueKind.text,
      num() => LexiconValueKind.number,
      bool() => LexiconValueKind.boolean,
      List() => LexiconValueKind.list,
      Map() => LexiconValueKind.object,
      null => LexiconValueKind.nullValue,
      _ => throw const FormatException('Unsupported content value'),
    };
  }

  static Object? initial(LexiconValueKind kind) => switch (kind) {
    LexiconValueKind.text => '',
    LexiconValueKind.number => 0,
    LexiconValueKind.boolean => false,
    LexiconValueKind.list => <Object?>[],
    LexiconValueKind.object => <String, Object?>{},
    _ => null,
  };

  void changeKind(LexiconValueKind kind) {
    if (objectOnly &&
        kind != LexiconValueKind.object &&
        kind != LexiconValueKind.missing) {
      throw const FormatException('Object required');
    }
    slot = LexiconValueSlot(kind != LexiconValueKind.missing, initial(kind));
  }

  void scalar(String text) {
    if (kind == LexiconValueKind.text) {
      slot = LexiconValueSlot(true, text);
    } else if (kind == LexiconValueKind.number) {
      if (RegExp(r'^-?[0-9]+$').hasMatch(text.trim()) &&
          int.tryParse(text.trim()) == null) {
        throw const FormatException('Integer out of range');
      }
      final parsed = jsonDecode(text);
      if (parsed is! num || !parsed.isFinite) {
        throw const FormatException('Finite number required');
      }
      slot = LexiconValueSlot(true, parsed);
    } else {
      throw const FormatException('Not a text or numeric value');
    }
  }

  void addField(String key, LexiconValueKind kind) {
    if (kind == LexiconValueKind.missing) {
      throw const FormatException('Missing is not an item type');
    }
    final map = Map<String, Object?>.from(slot.value as Map);
    _checkKey(key);
    if (map.containsKey(key)) throw const FormatException('Duplicate key');
    map[key] = initial(kind);
    slot = LexiconValueSlot(true, map);
  }

  void renameField(String old, String key) {
    final map = Map<String, Object?>.from(slot.value as Map);
    _checkKey(key);
    if (!map.containsKey(old) || (old != key && map.containsKey(key))) {
      throw const FormatException('Missing or duplicate key');
    }
    slot = LexiconValueSlot(true, {
      for (final entry in map.entries)
        (entry.key == old ? key : entry.key): entry.value,
    });
  }

  void _checkKey(String key) {
    if (key.trim().isEmpty || reservedKeys.contains(key)) {
      throw const FormatException('Invalid content key');
    }
  }

  void addItem(LexiconValueKind kind) {
    if (kind == LexiconValueKind.missing) {
      throw const FormatException('Missing is not an item type');
    }
    slot = LexiconValueSlot(true, [...slot.value as List, initial(kind)]);
  }

  void child(Object key, LexiconValueSlot value) {
    if (kind == LexiconValueKind.object) {
      final map = Map<String, Object?>.from(slot.value as Map);
      if (!map.containsKey(key) || reservedKeys.contains(key)) {
        throw const FormatException('Invalid content key');
      }
      if (value.exists) {
        map[key as String] = value.value;
      } else {
        map.remove(key);
      }
      slot = LexiconValueSlot(true, map);
    } else {
      final list = List<Object?>.of(slot.value as List);
      final index = key as int;
      RangeError.checkValidIndex(index, list);
      if (value.exists) {
        list[index] = value.value;
      } else {
        list.removeAt(index);
      }
      slot = LexiconValueSlot(true, list);
    }
  }

  void move(int from, int to) {
    final list = List<Object?>.of(slot.value as List);
    RangeError.checkValidIndex(from, list);
    RangeError.checkValidIndex(to, list);
    list.insert(to, list.removeAt(from));
    slot = LexiconValueSlot(true, list);
  }

  LexiconValueSlot checked() {
    final value = slot.value;
    if (slot.exists && objectOnly && value is! Map) {
      throw const FormatException('Object required');
    }
    if (value is Map && value.keys.any(reservedKeys.contains)) {
      throw const FormatException('Reserved content key');
    }
    void depth(Object? node, int level) {
      if (level > 32) throw const FormatException('Content depth limit');
      if (node is Map) {
        for (final child in node.values) {
          depth(child, level + 1);
        }
      }
      if (node is List) {
        for (final child in node) {
          depth(child, level + 1);
        }
      }
    }

    depth(value, 0);
    return slot;
  }
}
