part of 'lexicon_application_wal_history_v2.dart';

const _walHeaderBytes = 32;
const _walFrameHeaderBytes = 24;
const _walBytesLimit = 64 * 1024 * 1024;

typedef _WalCommitIndex = ({List<int> boundaries, int committedFrames});

/// One offset per committed transaction. The zero boundary is the baseline.
_WalCommitIndex _walCommitIndex(File file, int baselineBytes) {
  final handle = file.openSync();
  try {
    final length = handle.lengthSync();
    if (length > _walBytesLimit) throw StateError('WAL capture size limit');
    if (length == 0) return (boundaries: [0], committedFrames: 0);
    final header = ByteData.sublistView(handle.readSync(_walHeaderBytes));
    if (header.lengthInBytes != _walHeaderBytes) {
      throw StateError('Incomplete WAL header');
    }
    final magic = header.getUint32(0);
    final pageSize = header.getUint32(8);
    if ((magic != 0x377f0682 && magic != 0x377f0683) ||
        header.getUint32(4) != 3007000 ||
        pageSize < 512 ||
        pageSize > 65536 ||
        (pageSize & (pageSize - 1)) != 0 ||
        baselineBytes % pageSize != 0) {
      throw StateError('Unsupported WAL format or page size');
    }
    final checksum = _WalChecksum(
      magic == 0x377f0682 ? Endian.little : Endian.big,
    )..add(header, 0, 24);
    if (!checksum.matches(header, 24)) {
      throw StateError('WAL header checksum mismatch');
    }
    final frameSize = _walFrameHeaderBytes + pageSize;
    final maxPages = (baselineBytes + length) ~/ pageSize;
    final bytes = Uint8List(frameSize);
    final frame = ByteData.sublistView(bytes);
    final boundaries = [0];
    var committedFrames = 0;
    for (
      var end = _walHeaderBytes + frameSize;
      end <= length;
      end += frameSize
    ) {
      if (handle.readIntoSync(bytes) != frameSize ||
          frame.getUint32(8) != header.getUint32(16) ||
          frame.getUint32(12) != header.getUint32(20)) {
        break;
      }
      checksum.add(frame, 0, 8);
      checksum.add(frame, _walFrameHeaderBytes, frameSize);
      if (!checksum.matches(frame, 16)) break;
      final page = frame.getUint32(0);
      final pagesAtCommit = frame.getUint32(4);
      // A rolled-back transaction can have spilled high-numbered pages even
      // when the WAL on disk contains only a fraction of that allocation.
      if (page == 0 || pagesAtCommit > maxPages) {
        throw StateError('WAL page number exceeds captured database bounds');
      }
      if (pagesAtCommit != 0) {
        boundaries.add(end);
        committedFrames = (end - _walHeaderBytes) ~/ frameSize;
      }
    }
    // SQLite can leave rolled-back spill frames, stale frames after a reset,
    // or a partial last frame. Only complete commits are exportable, and the
    // capture caller verifies the last one against SQLite's live snapshot.
    return (boundaries: boundaries, committedFrames: committedFrames);
  } finally {
    handle.closeSync();
  }
}

class _WalChecksum {
  _WalChecksum(this.order);
  final Endian order;
  int _first = 0, _second = 0;

  void add(ByteData data, int start, int end) {
    for (var offset = start; offset < end; offset += 8) {
      _first = (_first + data.getUint32(offset, order) + _second) & 0xffffffff;
      _second =
          (_second + data.getUint32(offset + 4, order) + _first) & 0xffffffff;
    }
  }

  bool matches(ByteData data, int offset) =>
      _first == data.getUint32(offset) && _second == data.getUint32(offset + 4);
}
