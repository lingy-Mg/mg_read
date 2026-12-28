/// Maps public playback choices to MediaKit without exposing native parameters.
/// Android direct surfaces require MediaCodec hardware decoding. Software wins
/// over a conflicting stored surface preference; other platforms ignore Android
/// output policy and retain their own video output defaults.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../api/playback_options.dart';

/// The local producer owns prefetch and storage. A long seek can wait for
/// an entire verified block before HTTP sends any bytes. If the client gives
/// up first, FFmpeg can silently resume reading the old position instead.
Map<String, String> mediaKitLoopbackOptions(
  Uri resource,
  Duration? readTimeout,
) {
  if (readTimeout == null ||
      readTimeout <= Duration.zero ||
      resource.scheme != 'http' ||
      InternetAddress.tryParse(resource.host)?.isLoopback != true) {
    return const {};
  }
  return {
    'network-timeout': '${readTimeout.inSeconds + 5}',
    'cache-on-disk': 'no',
    'cache-secs': '3',
    'cache-pause-wait': '0.5',
    'demuxer-max-bytes': '4MiB',
    'demuxer-max-back-bytes': '2MiB',
  };
}

/// Resolves a valid native decoder/output combination for one playback session.
VideoControllerConfiguration mediaKitVideoConfiguration({
  required TargetPlatform platform,
  required bool preferAndroidSurface,
  required VideoDecoderMode decoderMode,
  required VideoAndroidOutputMode androidOutputMode,
}) {
  final android = platform == TargetPlatform.android;
  final direct =
      android &&
      decoderMode != VideoDecoderMode.software &&
      switch (androidOutputMode) {
        VideoAndroidOutputMode.automatic => preferAndroidSurface,
        VideoAndroidOutputMode.gpu => false,
        VideoAndroidOutputMode.directSurface => true,
      };
  return VideoControllerConfiguration(
    vo: android ? (direct ? 'mediacodec_embed' : 'gpu') : null,
    hwdec: direct
        ? 'mediacodec'
        : switch (decoderMode) {
            VideoDecoderMode.automatic => null,
            VideoDecoderMode.hardware => android ? 'mediacodec-copy' : 'auto',
            VideoDecoderMode.software => 'no',
          },
  );
}
