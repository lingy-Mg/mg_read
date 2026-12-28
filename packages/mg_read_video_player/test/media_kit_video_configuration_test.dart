/// Verifies public playback choices and invalid-combination safety before any
/// native player is constructed. Native rendering is covered by device tests.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read_video_player/mg_read_video_player.dart';
import 'package:mg_read_video_player/src/backend/media_kit_video_configuration.dart';

void main() {
  test(
    'a local producer can finish a slow range before the player times out',
    () {
      const wait = Duration(seconds: 75);
      final options = mediaKitLoopbackOptions(
        Uri.parse('http://127.0.0.1:38900/file.mkv'),
        wait,
      );
      expect(
        int.parse(options['network-timeout']!),
        greaterThan(wait.inSeconds),
      );
      expect(options['cache-on-disk'], 'no');
      expect(
        double.parse(options['cache-pause-wait']!),
        lessThan(double.parse(options['cache-secs']!)),
      );
    },
  );

  test(
    'ordinary media and unrelated local servers retain their buffering policy',
    () {
      const wait = Duration(seconds: 75);
      for (final uri in [
        'https://example.org/movie.mp4',
        'file:///movie.mkv',
        'http://192.168.0.4/stream',
        'http://127.0.0.1.example.org/video',
      ]) {
        expect(mediaKitLoopbackOptions(Uri.parse(uri), wait), isEmpty);
      }
      final local = Uri.parse('http://127.0.0.1:38900/file.mkv');
      expect(mediaKitLoopbackOptions(local, null), isEmpty);
      expect(mediaKitLoopbackOptions(local, Duration.zero), isEmpty);
    },
  );

  test('automatic keeps the verified Android device surface policy', () {
    final config = mediaKitVideoConfiguration(
      platform: TargetPlatform.android,
      preferAndroidSurface: true,
      decoderMode: VideoDecoderMode.automatic,
      androidOutputMode: VideoAndroidOutputMode.automatic,
    );
    expect(config.vo, 'mediacodec_embed');
    expect(config.hwdec, 'mediacodec');
  });

  test('explicit GPU overrides the device surface preference', () {
    final config = mediaKitVideoConfiguration(
      platform: TargetPlatform.android,
      preferAndroidSurface: true,
      decoderMode: VideoDecoderMode.automatic,
      androidOutputMode: VideoAndroidOutputMode.gpu,
    );
    expect(config.vo, 'gpu');
    expect(config.hwdec, isNull);
  });

  test('software decoding cannot accidentally use a hardware-only surface', () {
    final config = mediaKitVideoConfiguration(
      platform: TargetPlatform.android,
      preferAndroidSurface: true,
      decoderMode: VideoDecoderMode.software,
      androidOutputMode: VideoAndroidOutputMode.directSurface,
    );
    expect(config.vo, 'gpu');
    expect(config.hwdec, 'no');
  });

  test('Android hardware GPU output chooses the copy-capable codec', () {
    final config = mediaKitVideoConfiguration(
      platform: TargetPlatform.android,
      preferAndroidSurface: false,
      decoderMode: VideoDecoderMode.hardware,
      androidOutputMode: VideoAndroidOutputMode.gpu,
    );
    expect(config.vo, 'gpu');
    expect(config.hwdec, 'mediacodec-copy');
  });

  test(
    'desktop output ignores Android-only settings but honors software decoding',
    () {
      final config = mediaKitVideoConfiguration(
        platform: TargetPlatform.windows,
        preferAndroidSurface: true,
        decoderMode: VideoDecoderMode.software,
        androidOutputMode: VideoAndroidOutputMode.directSurface,
      );
      expect(config.vo, isNull);
      expect(config.hwdec, 'no');
    },
  );
}
