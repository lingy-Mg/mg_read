/// Per-session limits for hot torrent data backed by the on-disk cache.
///
/// Sample the actual cache volume and RAM headroom before opening a session.
/// These numbers are advisory. A later write can still run out of space.
library;

import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:mg_read/core/local_documents/local_document_disk_space.dart';

const _mib = 1024 * 1024;
// Match the worker's disk reserve. A seek can leave earlier pages on disk,
// so only half of the additional space is available to forward prefetch.
const _diskReserve = 128 * _mib;

@immutable
final class TorrentCacheBudget {
  const TorrentCacheBudget._(this.memoryBytes, this.readAheadBytes, this._maxReadAheadBytes, this.freeDiskBytes, this.lowMemory);

  const TorrentCacheBudget.conservative({int? freeDiskBytes}) : this._(8 * _mib, 4 * _mib, 4 * _mib, freeDiskBytes, true);

  /// Reserve RAM for the decoder, Flutter and the operating system. Android
  /// reports headroom above its process reclamation threshold. Windows also
  /// accounts for the remaining commit limit of this process.
  factory TorrentCacheBudget.fromSnapshot({
    required int totalBytes,
    required int availableBytes,
    bool lowMemory = false,
    bool is32Bit = false,
    int? freeDiskBytes,
  }) {
    final disk = freeDiskBytes != null && freeDiskBytes >= 0 ? freeDiskBytes : null;
    if (totalBytes <= 0 || availableBytes <= 0 || availableBytes > totalBytes) {
      return TorrentCacheBudget.conservative(freeDiskBytes: disk);
    }
    final limited = lowMemory || totalBytes <= 2048 * _mib || availableBytes <= 512 * _mib;
    final maximum = lowMemory
        ? 8
        : limited
        ? 16
        : (is32Bit ? 32 : 256);
    final headroom = min(totalBytes ~/ 32, availableBytes ~/ 16);
    // Round down in 8 MiB steps to keep small changes from churning the cache.
    final memory = (headroom ~/ (8 * _mib) * 8).clamp(8, maximum) * _mib;
    final spill = max(0, (disk ?? 0) - _diskReserve) ~/ 2;
    final initial = limited ? 24 * _mib : max(32 * _mib, memory ~/ 2);
    final ceiling =
        (limited
            ? 48
            : memory < 128 * _mib
            ? 96
            : 192) *
        _mib;
    return TorrentCacheBudget._(memory, min(initial, memory ~/ 2 + spill), min(ceiling, memory * 3 ~/ 4 + spill), disk, limited);
  }

  /// Resident hot cache. The forward window can also include disk-backed data.
  final int memoryBytes;
  final int readAheadBytes;
  final int _maxReadAheadBytes;
  final int? freeDiskBytes;
  final bool lowMemory;

  /// Prefetch about two minutes of playback at the current speed. The estimate
  /// sizes a window only. Actual byte offsets always come from the player.
  int targetBytes({required int fileBytes, required Duration duration, required double rate}) {
    if (fileBytes <= 0) return 0;
    if (duration.inMicroseconds <= 0 || rate <= 0 || !rate.isFinite) return min(fileBytes, readAheadBytes);
    final estimate = fileBytes * (const Duration(minutes: 2).inMicroseconds / duration.inMicroseconds) * rate;
    final minimum = min(24 * _mib, _maxReadAheadBytes);
    return min(fileBytes, estimate.clamp(minimum, _maxReadAheadBytes).ceil());
  }

  /// [cacheDirectory] must exist on the volume holding the torrent files.
  static Future<TorrentCacheBudget> detect(String cacheDirectory) async {
    final is32Bit = sizeOf<IntPtr>() == 4;
    if (defaultTargetPlatform == TargetPlatform.windows && Platform.isWindows) {
      final disk = await availableLocalDocumentBytes(Directory(cacheDirectory));
      try {
        return _windowsBudget(disk, is32Bit);
      } on Object {
        return TorrentCacheBudget.conservative(freeDiskBytes: disk);
      }
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        final values = await const MethodChannel(
          'mgread/device_profile',
        ).invokeMapMethod<String, Object?>('torrentCacheResources', {'cacheDirectory': cacheDirectory}).timeout(const Duration(seconds: 2));
        return TorrentCacheBudget.fromSnapshot(
          totalBytes: values?['totalBytes'] as int? ?? 0,
          availableBytes: values?['availableBytes'] as int? ?? 0,
          lowMemory: values?['lowMemory'] as bool? ?? true,
          is32Bit: is32Bit,
          freeDiskBytes: values?['freeDiskBytes'] as int?,
        );
      } on Object {
        // A missing host implementation must keep older devices usable.
      }
    }
    return const TorrentCacheBudget.conservative();
  }
}

TorrentCacheBudget _windowsBudget(int? disk, bool is32Bit) {
  final read = DynamicLibrary.open(
    'kernel32.dll',
  ).lookupFunction<Int32 Function(Pointer<_MemoryStatusEx>), int Function(Pointer<_MemoryStatusEx>)>('GlobalMemoryStatusEx');
  final status = calloc<_MemoryStatusEx>();
  try {
    status.ref.length = sizeOf<_MemoryStatusEx>();
    if (read(status) == 0) return TorrentCacheBudget.conservative(freeDiskBytes: disk);
    return TorrentCacheBudget.fromSnapshot(
      totalBytes: status.ref.totalPhysical,
      availableBytes: min(status.ref.availablePhysical, status.ref.availableCommit),
      is32Bit: is32Bit,
      freeDiskBytes: disk,
    );
  } finally {
    calloc.free(status);
  }
}

/// Full Win32 MEMORYSTATUSEX layout, including the trailing address-space fields.
final class _MemoryStatusEx extends Struct {
  @Uint32()
  external int length;
  @Uint32()
  external int load;
  @Uint64()
  external int totalPhysical;
  @Uint64()
  external int availablePhysical;
  @Uint64()
  external int totalCommit;
  @Uint64()
  external int availableCommit;
  @Array(3)
  external Array<Uint64> virtualSpace;
}
