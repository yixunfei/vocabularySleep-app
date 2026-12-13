import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

const _chunkBytes = 128 * 1024;

/// Hashes exactly the manifest's declared length, with bounded reads.
Future<Digest> lexiconPayloadSha256(File file, int expectedBytes) async {
  final chunks = _payloadChunks(file, expectedBytes);
  final native = await _WindowsSha256.instance?.digest(chunks);
  return native ?? await sha256.bind(chunks).first;
}

Stream<List<int>> _payloadChunks(File file, int expectedBytes) async* {
  final input = await file.open();
  try {
    if (await input.length() != expectedBytes) {
      throw const FormatException('Content payload integrity');
    }
    var remaining = expectedBytes;
    while (remaining > 0) {
      final chunk = await input.read(math.min(remaining, _chunkBytes));
      if (chunk.isEmpty) {
        throw const FormatException('Content payload integrity');
      }
      remaining -= chunk.length;
      yield chunk;
    }
    if (await input.length() != expectedBytes) {
      throw const FormatException('Content payload integrity');
    }
  } finally {
    await input.close();
  }
}

typedef _CreateHashNative =
    Int32 Function(
      Pointer<Void>,
      Pointer<Pointer<Void>>,
      Pointer<Uint8>,
      Uint32,
      Pointer<Uint8>,
      Uint32,
      Uint32,
    );
typedef _CreateHash =
    int Function(
      Pointer<Void>,
      Pointer<Pointer<Void>>,
      Pointer<Uint8>,
      int,
      Pointer<Uint8>,
      int,
      int,
    );
typedef _HashBufferNative =
    Int32 Function(Pointer<Void>, Pointer<Uint8>, Uint32, Uint32);
typedef _HashBuffer = int Function(Pointer<Void>, Pointer<Uint8>, int, int);

class _WindowsSha256 {
  _WindowsSha256(DynamicLibrary library)
    : _create = library.lookupFunction<_CreateHashNative, _CreateHash>(
        'BCryptCreateHash',
      ),
      _update = library.lookupFunction<_HashBufferNative, _HashBuffer>(
        'BCryptHashData',
      ),
      _finish = library.lookupFunction<_HashBufferNative, _HashBuffer>(
        'BCryptFinishHash',
      ),
      _destroy = library
          .lookupFunction<
            Int32 Function(Pointer<Void>),
            int Function(Pointer<Void>)
          >('BCryptDestroyHash');

  static final instance = _load();

  // BCRYPT_SHA256_ALG_HANDLE in the Windows SDK.
  static final _algorithm = Pointer<Void>.fromAddress(0x41);
  static const _digestBytes = 32;
  final _CreateHash _create;
  final _HashBuffer _update;
  final _HashBuffer _finish;
  final int Function(Pointer<Void>) _destroy;

  static _WindowsSha256? _load() {
    if (!Platform.isWindows) return null;
    final root = Platform.environment['SystemRoot'];
    if (root == null || !p.isAbsolute(root)) return null;
    try {
      return _WindowsSha256(
        DynamicLibrary.open(p.join(root, 'System32', 'bcrypt.dll')),
      );
    } on ArgumentError {
      return null;
    }
  }

  Future<Digest?> digest(Stream<List<int>> chunks) async {
    final arena = Arena();
    final handle = arena<Pointer<Void>>();
    Pointer<Void>? hash;
    try {
      if (_create(_algorithm, handle, nullptr, 0, nullptr, 0, 0) != 0) {
        return null;
      }
      hash = handle.value;
      final buffer = arena<Uint8>(_chunkBytes);
      final bytes = buffer.asTypedList(_chunkBytes);
      await for (final chunk in chunks) {
        bytes.setRange(0, chunk.length, chunk);
        if (_update(hash, buffer, chunk.length, 0) != 0) {
          throw StateError('Windows SHA-256 update failed');
        }
      }
      if (_finish(hash, buffer, _digestBytes, 0) != 0) {
        throw StateError('Windows SHA-256 finalization failed');
      }
      return Digest(bytes.sublist(0, _digestBytes));
    } finally {
      if (hash != null) _destroy(hash);
      arena.releaseAll();
    }
  }
}
