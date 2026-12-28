/// Covers torrent RAM limits, Android pressure signals and the host disk probe.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/features/media/application/torrent_cache_budget.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const mib = 1024 * 1024;
  const channel = MethodChannel('mgread/device_profile');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('a low-memory TV keeps a small hot window even when it is idle', () {
    final budget = TorrentCacheBudget.fromSnapshot(totalBytes: 2 * 1024 * mib, availableBytes: 1200 * mib);
    expect(budget.lowMemory, isTrue);
    expect(budget.memoryBytes, 16 * mib);
    expect(budget.readAheadBytes, 8 * mib);
  });

  test('RAM headroom adjusts the hot window independently of total memory', () {
    for (final (free, expected) in [(64, 8), (512, 16), (1024, 64), (2048, 128), (6144, 256)]) {
      final budget = TorrentCacheBudget.fromSnapshot(totalBytes: 16384 * mib, availableBytes: free * mib);
      expect(budget.memoryBytes, expected * mib);
      expect(budget.readAheadBytes, lessThanOrEqualTo(budget.memoryBytes ~/ 2));
      expect(budget.readAheadBytes, lessThanOrEqualTo(128 * mib));
    }
    final limited = TorrentCacheBudget.fromSnapshot(totalBytes: 8192 * mib, availableBytes: 4096 * mib, is32Bit: true);
    expect(limited.memoryBytes, 32 * mib);
  });

  test('a low-memory TV uses disk headroom for a larger forward window', () {
    for (final low in [true, false]) {
      final budget = TorrentCacheBudget.fromSnapshot(
        totalBytes: 2048 * mib,
        availableBytes: 768 * mib,
        lowMemory: low,
        freeDiskBytes: 2048 * mib,
      );
      expect(budget.memoryBytes, (low ? 8 : 16) * mib);
      expect(budget.readAheadBytes, 24 * mib);
      expect(budget.targetBytes(fileBytes: 320 * mib, duration: const Duration(hours: 1), rate: 1), 24 * mib);
      expect(budget.targetBytes(fileBytes: 3200 * mib, duration: const Duration(hours: 1), rate: 1), 48 * mib);
    }
  });

  test('once duration is known the forward target tracks two minutes at the playback rate', () {
    final budget = TorrentCacheBudget.fromSnapshot(totalBytes: 16384 * mib, availableBytes: 8192 * mib, freeDiskBytes: 4096 * mib);
    expect(budget.memoryBytes, 256 * mib);
    expect(budget.readAheadBytes, 128 * mib);
    for (final (speed, targetMiB) in [(0.5, 30), (1.0, 60), (2.0, 120), (4.0, 192)]) {
      final bytes = budget.targetBytes(fileBytes: 1800 * mib, duration: const Duration(hours: 1), rate: speed);
      expect(bytes, targetMiB * mib);
    }
    final medium = TorrentCacheBudget.fromSnapshot(totalBytes: 4096 * mib, availableBytes: 1024 * mib, freeDiskBytes: 512 * mib);
    expect(medium.targetBytes(fileBytes: 1800 * mib, duration: const Duration(hours: 1), rate: 3), 96 * mib);
  });

  test('unknown storage and low space do not speculate beyond RAM or consume the disk reserve', () {
    for (final disk in [null, -1, 0, 128 * mib, 136 * mib]) {
      final budget = TorrentCacheBudget.fromSnapshot(totalBytes: 1024 * mib, availableBytes: 128 * mib, freeDiskBytes: disk);
      final bytes = budget.targetBytes(fileBytes: 4096 * mib, duration: const Duration(minutes: 60), rate: 2);
      expect(budget.memoryBytes, 8 * mib);
      expect(budget.readAheadBytes, disk == 136 * mib ? 8 * mib : 4 * mib);
      expect(bytes, disk == 136 * mib ? 10 * mib : 6 * mib);
    }
    const pressure = TorrentCacheBudget.conservative(freeDiskBytes: 4096 * mib);
    expect(pressure.targetBytes(fileBytes: 8192 * mib, duration: const Duration(minutes: 90), rate: 2), 4 * mib);
  });

  test('missing media metadata falls back to startup and short files bound every result', () {
    final budget = TorrentCacheBudget.fromSnapshot(totalBytes: 8192 * mib, availableBytes: 4096 * mib, freeDiskBytes: 1024 * mib);
    for (final rate in [0.0, -1.0, double.nan, double.infinity]) {
      expect(budget.targetBytes(fileBytes: 500 * mib, duration: const Duration(hours: 1), rate: rate), budget.readAheadBytes);
    }
    expect(budget.targetBytes(fileBytes: 500 * mib, duration: Duration.zero, rate: 1), budget.readAheadBytes);
    expect(budget.targetBytes(fileBytes: 1234, duration: Duration.zero, rate: 1), 1234);
    expect(budget.targetBytes(fileBytes: 1234, duration: const Duration(seconds: 1), rate: 2), 1234);
    expect(budget.targetBytes(fileBytes: 0, duration: const Duration(seconds: 1), rate: 2), 0);
    expect(budget.targetBytes(fileBytes: 1 << 50, duration: const Duration(microseconds: 1), rate: double.maxFinite), 192 * mib);
  });

  test('low RAM and invalid readings preserve a real zero disk balance', () {
    for (final (total, free, low) in [(8192, 4096, true), (0, 0, false), (8192, -1, false), (8192, 9000, false)]) {
      final budget = TorrentCacheBudget.fromSnapshot(totalBytes: total * mib, availableBytes: free * mib, lowMemory: low, freeDiskBytes: 0);
      expect(budget.lowMemory, isTrue);
      expect(budget.freeDiskBytes, 0);
      expect(budget.memoryBytes, 8 * mib);
    }
  });

  test('Android resamples pressure and keeps 64-bit storage readings', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    var underPressure = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'torrentCacheResources');
      expect(call.arguments, {'cacheDirectory': '/cache/video'});
      return {'totalBytes': 8192 * mib, 'availableBytes': 4096 * mib, 'lowMemory': underPressure, 'freeDiskBytes': 500000 * mib};
    });
    final ample = await TorrentCacheBudget.detect('/cache/video');
    expect(ample.lowMemory, isFalse);
    expect(ample.freeDiskBytes, 500000 * mib);
    underPressure = true;
    final scarce = await TorrentCacheBudget.detect('/cache/video');
    expect(scarce.memoryBytes, lessThan(ample.memoryBytes));
    expect(scarce.lowMemory, isTrue);
    expect(scarce.freeDiskBytes, ample.freeDiskBytes);
  });

  test('Android falls back to a conservative budget without a native method', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final budget = await TorrentCacheBudget.detect('/cache/video');
    expect(budget.lowMemory, isTrue);
    expect(budget.memoryBytes, 8 * mib);
    expect(budget.freeDiskBytes, isNull);
  });

  test('Windows checks the actual cache volume', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final budget = await TorrentCacheBudget.detect(Directory.systemTemp.path);
    expect(budget.freeDiskBytes, isNonNegative);
    expect(budget.memoryBytes, inInclusiveRange(8 * mib, 256 * mib));
  }, skip: !Platform.isWindows);
}
