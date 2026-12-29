/// Native Android smoke test. Use the dedicated btqa package and reverse
/// loopback port 38789 (fixture tracker + metadata) and the seed's TCP port.
/// The seeded video must have a seekable index and run for at least 30 s.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mg_read/features/media/application/source_video_cache.dart';
import 'package:mg_read/features/media/application/source_video_playback_platform_controller.dart';
import 'package:mg_read/features/media/application/source_video_player_launcher.dart';
import 'package:mg_read/features/media/application/torrent_video_playback.dart';
import 'package:mg_read/features/media/application/torrent_video_session.dart';
import 'package:mg_read/features/media/data/torrent_range_server.dart';
import 'package:mg_read_video_player/mg_read_video_player.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  testWidgets('BT prefetch resumes without opening the source and plays from Downloads', (tester) async {
    expect(const String.fromEnvironment('MGREAD_APPLICATION_ID_SUFFIX'), 'btqa');
    final root = await Directory.systemTemp.createTemp('bt-resume-integration-');
    SourceVideoCache openCache() =>
        SourceVideoCache(supportDirectory: () async => root, createTorrent: (_) => TorrentVideoSession.loopback());
    final original = TorrentVideoSession.loopback();
    final http = HttpClient();
    var cache = openCache();
    final direct = await readSourceVideoDirectSurfacePreference();
    Future<void> until(bool Function() done) async {
      final started = Stopwatch()..start();
      while (!done() && started.elapsed < const Duration(seconds: 75)) {
        await tester.pump(const Duration(milliseconds: 100));
        for (final entry in cache.entries) {
          expect(entry.status, isNot(SourceVideoCacheStatus.failed), reason: entry.error);
        }
      }
      expect(done(), isTrue);
    }

    try {
      final request = await http.getUrl(Uri.http('127.0.0.1:38789', '/test.torrent'));
      final response = await request.close();
      final bytes = await response.fold<List<int>>([], (data, chunk) => data..addAll(chunk));
      await original.openTorrent(Uint8List.fromList(bytes));
      await cacheTorrentVideo(cache, original, original.files.single);
      await original.close();
      await until(() => cache.entries.single.receivedBytes > 6 * 1024 * 1024);
      final before = cache.entries.single;
      expect(before.status, SourceVideoCacheStatus.downloading);
      cache.dispose();
      await original.stopped.timeout(const Duration(seconds: 10));
      cache = openCache();
      await cache.ready;
      expect(cache.entries.single.key, before.key);
      await until(() => cache.entries.single.receivedBytes > 0);
      final after = cache.entries.single.receivedBytes;
      expect(after, greaterThanOrEqualTo(before.receivedBytes));
      expect(
        await cache.watchTorrent(before.key, (session, file) async {
          final player = VideoPlayerController();
          try {
            await tester.pumpWidget(
              MaterialApp(
                home: VideoPlayerView(
                  contentId: session.id,
                  dataSource: TorrentVideoDataSource(session, cache: cache),
                  stateStore: _FreshStore(),
                  controller: player,
                  backendFactory: () => createMediaKitVideoPlaybackBackend(
                    preferAndroidSurface: direct,
                    loopbackReadTimeout: TorrentRangeServer.defaultReadTimeout,
                  ),
                ),
              ),
            );
            await until(() => player.snapshot.firstFrameReady && player.snapshot.position.inMilliseconds > 750);
            await player.seek(const Duration(seconds: 36));
            await until(() => player.snapshot.position.inSeconds > 36 && player.snapshot.playing);
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            player.dispose();
          }
        }),
        isTrue,
      );
      await until(() => cache.entries.single.status == SourceVideoCacheStatus.completed);
      final uri = await cache.findPlaybackUri(before.key);
      final checksum = await sha256.bind(File.fromUri(uri!).openRead()).first;
      const expected = String.fromEnvironment('BT_QA_SOURCE_SHA256');
      if (expected.isNotEmpty) expect(checksum.toString(), expected.toLowerCase());
      debugPrint(
        'BT_RESUME_OK before=${before.receivedBytes} restored=$after completed=${cache.entries.single.receivedBytes} sha256=$checksum',
      );
    } finally {
      http.close(force: true);
      await original.close();
      cache.dispose();
      await root.delete(recursive: true);
    }
  });
  for (final magnet in [true, false]) {
    testWidgets('BT native video starts and seeks using ${magnet ? 'magnet' : '.torrent'}', (tester) async {
      expect(const String.fromEnvironment('MGREAD_APPLICATION_ID_SUFFIX'), 'btqa');
      final direct = await readSourceVideoDirectSurfacePreference();
      final session = TorrentVideoSession.loopback();
      final controller = VideoPlayerController();
      final prefetch = TorrentPlaybackPrefetch(controller, session);
      final client = HttpClient();
      final root = await Directory.systemTemp.createTemp('bt-integration-');
      final cache = SourceVideoCache(supportDirectory: () async => root);
      addTearDown(() async {
        cache.dispose();
        await root.delete(recursive: true);
      });
      try {
        final resource = magnet ? 'magnet.txt' : 'test.torrent';
        final request = await client.getUrl(Uri.http('127.0.0.1:38789', '/$resource'));
        final response = await request.close();
        expect(response.statusCode, 200);
        final bytes = await response.fold<List<int>>([], (data, chunk) => data..addAll(chunk));
        // Include metadata discovery and decoding, exclude test resource setup.
        final startup = Stopwatch()..start();
        if (magnet) {
          await session.openMagnet(utf8.decode(bytes));
        } else {
          await session.openTorrent(Uint8List.fromList(bytes));
        }
        expect(session.files, hasLength(1));
        final catalogMs = startup.elapsedMilliseconds;
        await tester.pumpWidget(
          MaterialApp(
            home: VideoPlayerView(
              contentId: session.id,
              dataSource: TorrentVideoDataSource(session, cache: cache, autoDownload: true),
              stateStore: _FreshStore(),
              controller: controller,
              observer: prefetch,
              controlsAutoHideDelay: const Duration(minutes: 2),
              backendFactory: () => createMediaKitVideoPlaybackBackend(
                preferAndroidSurface: direct,
                loopbackReadTimeout: TorrentRangeServer.defaultReadTimeout,
              ),
            ),
          ),
        );
        Future<void> wait(bool Function(VideoPlayerSnapshot) ready) async {
          final clock = Stopwatch()..start();
          var report = 3;
          while (!ready(controller.snapshot) && clock.elapsed < const Duration(seconds: 40)) {
            await tester.pump(const Duration(milliseconds: 100));
            expect(controller.snapshot.failure, isNull);
            if (clock.elapsed.inSeconds >= report) {
              final state = controller.snapshot;
              debugPrint(
                'BT_WAIT pos=${state.position} first=${state.firstFrameReady} playing=${state.playing} buffer=${state.buffering} '
                'verified=${session.stats.value.downloadedBytes} lifecycle=${WidgetsBinding.instance.lifecycleState}',
              );
              report += 10;
            }
          }
          expect(ready(controller.snapshot), isTrue, reason: 'Playback stalled at ${controller.snapshot.position}');
        }

        await wait((s) => s.firstFrameReady && s.duration.inSeconds > 25 && s.status == VideoPlayerStatus.ready);
        final frameMs = startup.elapsedMilliseconds;
        await tester.pump(const Duration(milliseconds: 500));
        debugPrint(
          'BT_OPEN playing=${controller.snapshot.playing} position=${controller.snapshot.position} duration=${controller.snapshot.duration}',
        );
        await wait((s) => s.playing && s.position.inMilliseconds > 1000);
        final duration = controller.snapshot.duration;
        final first = session.stats.value.downloadedBytes;
        expect(first, greaterThan(0));
        expect(first, lessThan(session.files.single.size));
        final slider = find.byKey(const Key('video-player-slider'));
        final rect = tester.getRect(slider);
        final jump = Stopwatch()..start();
        await tester.dragFrom(rect.centerLeft + Offset(rect.width * .12, 0), Offset(rect.width * .6, 0));
        await wait((s) => s.position > duration * .55 && s.playing);
        final seeked = controller.snapshot.position;
        // A slider can report the target position before decoding resumes.
        await wait((s) => !s.buffering && s.playing && s.position > seeked + const Duration(milliseconds: 100));
        final seekAdvanceMs = jump.elapsedMilliseconds;
        await wait((s) => s.position > seeked + const Duration(milliseconds: 750));
        expect(cache.entries.single.status, SourceVideoCacheStatus.downloading);
        debugPrint(
          'BT_NATIVE_OK $resource catalogMs=$catalogMs firstFrameMs=$frameMs seekAdvanceMs=$seekAdvanceMs '
          'firstBytes=$first size=${session.files.single.size} seek=$seeked duration=$duration',
        );
      } finally {
        client.close(force: true);
        await tester.pumpWidget(const SizedBox.shrink());
        prefetch.dispose();
        controller.dispose();
        await session.close();
      }
      final elapsed = Stopwatch()..start();
      while (cache.entries.single.status == SourceVideoCacheStatus.downloading && elapsed.elapsed < const Duration(seconds: 90)) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      final entry = cache.entries.single;
      expect(entry.status, SourceVideoCacheStatus.completed, reason: entry.error);
      expect(entry.receivedBytes, session.files.single.size);
      await session.close();

      // Reload only the published manifest. The closed BT worker cannot serve
      // a stream, so a decoded frame must come from the offline video.
      final reopened = SourceVideoCache(supportDirectory: () async => root);
      final offline = VideoPlayerController();
      try {
        final uri = await reopened.findPlaybackUri(entry.key);
        expect(uri?.scheme, 'file');
        final digest = await sha256.bind(File.fromUri(uri!).openRead()).first;
        const expected = String.fromEnvironment('BT_QA_SOURCE_SHA256');
        if (expected.isNotEmpty) expect(digest.toString(), expected.toLowerCase());
        await tester.pumpWidget(
          MaterialApp(
            home: VideoPlayerView(
              contentId: session.id,
              dataSource: TorrentVideoDataSource(session, cache: reopened),
              stateStore: _FreshStore(),
              controller: offline,
              backendFactory: () => createMediaKitVideoPlaybackBackend(preferAndroidSurface: direct),
            ),
          ),
        );
        elapsed.reset();
        while ((!offline.snapshot.firstFrameReady || offline.snapshot.position.inMilliseconds < 750) &&
            elapsed.elapsed < const Duration(seconds: 25)) {
          await tester.pump(const Duration(milliseconds: 100));
          expect(offline.snapshot.failure, isNull);
        }
        expect(offline.snapshot.firstFrameReady, isTrue);
        expect(offline.snapshot.position.inMilliseconds, greaterThanOrEqualTo(750));
        debugPrint('BT_OFFLINE_OK magnet=$magnet bytes=${entry.receivedBytes} sha256=$digest');
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        offline.dispose();
        reopened.dispose();
      }
    });
  }
}

class _FreshStore implements VideoPlaybackStateStore {
  @override
  Future<VideoPlaybackProgress?> load(String contentId) async => null;
  @override
  Future<void> save(VideoPlaybackProgress progress) async {}
}
