/// Native Android smoke test. Use the dedicated btqa package and reverse
/// loopback port 38789 (fixture tracker + metadata) and the seed's TCP port.
/// The seeded video must have a seekable index and run for at least 30 s.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mg_read/features/media/application/source_video_player_launcher.dart';
import 'package:mg_read/features/media/application/torrent_video_playback.dart';
import 'package:mg_read/features/media/application/torrent_video_session.dart';
import 'package:mg_read/features/media/data/torrent_range_server.dart';
import 'package:mg_read_video_player/mg_read_video_player.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final magnet in [true, false]) {
    testWidgets('BT native video starts and seeks using ${magnet ? 'magnet' : '.torrent'}', (tester) async {
      expect(const String.fromEnvironment('MGREAD_APPLICATION_ID_SUFFIX'), 'btqa');
      final session = TorrentVideoSession.loopback();
      final controller = VideoPlayerController();
      final prefetch = TorrentPlaybackPrefetch(controller, session);
      final client = HttpClient();
      try {
        final resource = magnet ? 'magnet.txt' : 'test.torrent';
        final request = await client.getUrl(Uri.http('127.0.0.1:38789', '/$resource'));
        final response = await request.close();
        expect(response.statusCode, 200);
        final bytes = await response.fold<List<int>>([], (data, chunk) => data..addAll(chunk));
        if (magnet) {
          await session.openMagnet(utf8.decode(bytes));
        } else {
          await session.openTorrent(Uint8List.fromList(bytes));
        }
        expect(session.files, hasLength(1));
        await tester.pumpWidget(
          MaterialApp(
            home: VideoPlayerView(
              contentId: session.id,
              dataSource: TorrentVideoDataSource(session),
              stateStore: _FreshStore(),
              controller: controller,
              observer: prefetch,
              controlsAutoHideDelay: const Duration(minutes: 2),
              backendFactory: () => createMediaKitVideoPlaybackBackend(loopbackReadTimeout: TorrentRangeServer.defaultReadTimeout),
            ),
          ),
        );
        Future<void> wait(bool Function(VideoPlayerSnapshot) ready) async {
          final clock = Stopwatch()..start();
          while (!ready(controller.snapshot) && clock.elapsed < const Duration(seconds: 40)) {
            await tester.pump(const Duration(milliseconds: 100));
            expect(controller.snapshot.failure, isNull);
          }
          expect(ready(controller.snapshot), isTrue, reason: 'Playback stalled at ${controller.snapshot.position}');
        }

        await wait((s) => s.firstFrameReady && s.position.inMilliseconds > 1000 && s.duration.inSeconds > 25);
        final duration = controller.snapshot.duration;
        final first = session.stats.value.downloadedBytes;
        expect(first, greaterThan(0));
        expect(first, lessThan(session.files.single.size));
        final slider = find.byKey(const Key('video-player-slider'));
        final rect = tester.getRect(slider);
        await tester.dragFrom(rect.centerLeft + Offset(rect.width * .12, 0), Offset(rect.width * .6, 0));
        await wait((s) => s.position > duration * .55 && s.playing);
        final seeked = controller.snapshot.position;
        await wait((s) => s.position > seeked + const Duration(milliseconds: 750));
        debugPrint('BT_NATIVE_OK $resource firstBytes=$first size=${session.files.single.size} seek=$seeked duration=$duration');
      } finally {
        client.close(force: true);
        await tester.pumpWidget(const SizedBox.shrink());
        prefetch.dispose();
        controller.dispose();
        await session.close();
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
